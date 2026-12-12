#!/bin/bash
# Read-only, privacy-safe USB-C and docking-station readiness audit for Omarchy
# on Apple Silicon Macs (M5 Pro J714s / T6050 and M1-M5 Macs; OMS-94,
# JOURNEY-M5 M5.24).
#
# Never runs sudo, never writes to disk/sysfs/debugfs, and never reads or prints
# USB/display serial numbers, product/manufacturer strings, EDID payloads, MAC
# addresses, IP addresses, hostnames, or Wi-Fi SSIDs.
#
# Checks:
#   1. Board / SoC identity, kernel release, and mem_sleep mode (s2idle vs deep)
#   2. Type-C / USB-PD port inventory (separating power-only MagSafe 3 from
#      USB-C ports, flagging disabled ATC0 / /firmware/atc0-handoff, checking
#      m1n1 aura#574 / route-writer readiness, and summarizing partner PD VID/PID
#      and alt modes: ff01 DisplayPort vs 8087 Thunderbolt / usb4)
#   3. USB4 / Thunderbolt stack (acio bindings, on-demand thunderbolt-apple-nhi
#      domains, DP-alt-only vs Thunderbolt/USB4 partner matching)
#   4. External DCP / DisplayPort connectors (DP-*/USB-* connected/enabled/mode,
#      unlit-display and DP-alt-without-HPD detection, MST single-stream note)
#   5. Kernel Type-C dock display & s2idle fix readiness in appledrm module
#      (dcp_typec_probe_dropped from aurora-silicon/linux#4516 post-v272-28
#      batch alongside #2835, #3908, #3360, #4343, #4264, #4568)
#   6. Dock USB Ethernet firmware (r8152 / 0bda:8153 vs rtl_nic/rtl8153b-2.fw*
#      from core/linux-firmware-realtek)
#   7. Privacy-safe kernel boot-log signature scan (counts only, never raw log
#      lines: route@2 skipped, DPTXController.cpp:4728 logic error, missing
#      rtl8153b-2.fw, allocated DPTX PHY without HPD, AFK DPTX match failures)
#
# Usage:
#   bash tools/j714s-usbc-dock-check.sh \
#     [--dt-dir DIR] [--sys-dir DIR] [--module-file PATH] [--fw-dir DIR] \
#     [--m1n1-file PATH] [--journal-file PATH] [--uname-r VER] \
#     [--require-all-ports] [--require-dock-fixes] \
#     [--require-realtek-fw] [--require-dock-display]
#
# Exit codes:
#   0  all checks passed (warnings allowed)
#   1  one or more checks failed
#   2  usage error or unreadable explicit input file/directory
set -euo pipefail

dt_dir=${DT_DIR:-/sys/firmware/devicetree/base}
dt_explicit=0
sys_dir=${SYS_DIR:-/sys}
sys_explicit=0
module_file=${MODULE_FILE:-}
module_explicit=0
fw_dir=${FW_DIR:-/usr/lib/firmware}
fw_explicit=0
m1n1_file=${M1N1_FILE:-/usr/lib/asahi-boot/m1n1.bin}
m1n1_explicit=0
journal_file=${JOURNAL_FILE:-}
journal_explicit=0
uname_r=${UNAME_R:-}
require_all_ports=0
require_dock_fixes=0
require_realtek_fw=0
require_dock_display=0

modinfo_cmd=${MODINFO_CMD:-modinfo}
journalctl_cmd=${JOURNALCTL_CMD:-journalctl}

usage() {
  cat >&2 <<'EOF'
usage: j714s-usbc-dock-check.sh [--dt-dir DIR] [--sys-dir DIR]
         [--module-file PATH] [--fw-dir DIR] [--m1n1-file PATH]
         [--journal-file PATH] [--uname-r VER]
         [--require-all-ports] [--require-dock-fixes]
         [--require-realtek-fw] [--require-dock-display]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --dt-dir)
      (($# >= 2)) || usage
      dt_dir=$2
      dt_explicit=1
      shift
      ;;
    --sys-dir)
      (($# >= 2)) || usage
      sys_dir=$2
      sys_explicit=1
      shift
      ;;
    --module-file)
      (($# >= 2)) || usage
      module_file=$2
      module_explicit=1
      shift
      ;;
    --fw-dir)
      (($# >= 2)) || usage
      fw_dir=$2
      fw_explicit=1
      shift
      ;;
    --m1n1-file)
      (($# >= 2)) || usage
      m1n1_file=$2
      m1n1_explicit=1
      shift
      ;;
    --journal-file)
      (($# >= 2)) || usage
      journal_file=$2
      journal_explicit=1
      shift
      ;;
    --uname-r)
      (($# >= 2)) || usage
      uname_r=$2
      shift
      ;;
    --require-all-ports)
      require_all_ports=1
      ;;
    --require-dock-fixes)
      require_dock_fixes=1
      ;;
    --require-realtek-fw)
      require_realtek_fw=1
      ;;
    --require-dock-display)
      require_dock_display=1
      ;;
    -h|--help)
      usage
      ;;
    *)
      usage
      ;;
  esac
  shift
done

if ((dt_explicit)) && [[ ! -d $dt_dir || ! -r $dt_dir ]]; then
  echo "error: unreadable --dt-dir: $dt_dir" >&2
  exit 2
fi
if ((sys_explicit)) && [[ ! -d $sys_dir || ! -r $sys_dir ]]; then
  echo "error: unreadable --sys-dir: $sys_dir" >&2
  exit 2
fi
if ((module_explicit)) && [[ ! -f $module_file || ! -r $module_file ]]; then
  echo "error: unreadable --module-file: $module_file" >&2
  exit 2
fi
if ((fw_explicit)) && [[ ! -d $fw_dir || ! -r $fw_dir ]]; then
  echo "error: unreadable --fw-dir: $fw_dir" >&2
  exit 2
fi
if ((m1n1_explicit)) && [[ ! -f $m1n1_file || ! -r $m1n1_file ]]; then
  echo "error: unreadable --m1n1-file: $m1n1_file" >&2
  exit 2
fi
if ((journal_explicit)) && [[ ! -f $journal_file || ! -r $journal_file ]]; then
  echo "error: unreadable --journal-file: $journal_file" >&2
  exit 2
fi

if [[ -z $uname_r ]]; then
  uname_r=$(uname -r)
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "error: python3 is required" >&2
  exit 2
fi

# Resolve appledrm module path if not explicitly provided.
resolved_module=$module_file
module_builtin=0
if [[ -z $resolved_module ]]; then
  if command -v "$modinfo_cmd" >/dev/null 2>&1; then
    mod_out=$("$modinfo_cmd" -k "$uname_r" -n appledrm 2>/dev/null || true)
    mod_out=${mod_out%%$'\n'*}
    if [[ $mod_out == "(builtin)" ]]; then
      module_builtin=1
    elif [[ -n $mod_out ]]; then
      resolved_module=$mod_out
    fi
  fi
fi

# Inspect appledrm module binary for dcp_typec_probe_dropped (#4516 post-v272-28 batch).
module_probe_status="missing"
module_probe_detail="appledrm module not found"
if ((module_builtin)); then
  module_probe_status="builtin"
  module_probe_detail="appledrm is built into vmlinux (binary module probe skipped)"
elif [[ -n $resolved_module ]]; then
  if [[ ! -r $resolved_module ]]; then
    module_probe_status="unreadable"
    module_probe_detail="cannot read $resolved_module"
  else
    case $resolved_module in
      *.zst)
        if command -v zstdcat >/dev/null 2>&1; then
          decomp_cmd=(zstdcat)
        elif command -v zstd >/dev/null 2>&1; then
          decomp_cmd=(zstd -dc)
        else
          decomp_cmd=()
        fi
        ;;
      *.xz)
        if command -v xzcat >/dev/null 2>&1; then
          decomp_cmd=(xzcat)
        elif command -v xz >/dev/null 2>&1; then
          decomp_cmd=(xz -dc)
        else
          decomp_cmd=()
        fi
        ;;
      *.gz)
        if command -v gzip >/dev/null 2>&1; then
          decomp_cmd=(gzip -dc)
        else
          decomp_cmd=()
        fi
        ;;
      *)
        decomp_cmd=(cat)
        ;;
    esac

    if ((${#decomp_cmd[@]} == 0)); then
      module_probe_status="no-decompressor"
      module_probe_detail="no decompressor available for ${resolved_module##*/}"
    else
      if decomp_rc=0; probe_out=$("${decomp_cmd[@]}" "$resolved_module" 2>/dev/null | python3 -c '
import sys
data = sys.stdin.buffer.read()
has_probe = b"dcp_typec_probe_dropped" in data
has_disconn = b"dcp_dptx_disconnect_oob" in data
print(f"{int(has_probe)} {int(has_disconn)} {len(data)}")
'); then
        :
      else
        decomp_rc=$?
        probe_out=""
      fi
      if ((decomp_rc != 0)) || [[ -z $probe_out ]]; then
        module_probe_status="corrupt"
        module_probe_detail="failed to decompress ${resolved_module##*/}"
      else
        read -r has_probe has_disconn mod_bytes <<<"$probe_out"
        if ((mod_bytes == 0)); then
          module_probe_status="corrupt"
          module_probe_detail="empty payload from ${resolved_module##*/}"
        elif ((has_probe)); then
          module_probe_status="present"
          module_probe_detail="dcp_typec_probe_dropped present in ${resolved_module##*/} (aurora-silicon/linux#4516 present in appledrm)"
        elif ((has_disconn)); then
          module_probe_status="absent"
          module_probe_detail="dcp_typec_probe_dropped absent in ${resolved_module##*/} (appledrm predates aurora-silicon/linux#4516; v272-28-era kernels also lack #2835/#3908/#3360/#4343/#4264/#4568)"
        else
          module_probe_status="absent"
          module_probe_detail="dcp_typec_probe_dropped absent in ${resolved_module##*/} (unrecognized or pre-v272 appledrm)"
        fi
      fi
    fi
  fi
fi

export DT_DIR_EFF=$dt_dir
export SYS_DIR_EFF=$sys_dir
export FW_DIR_EFF=$fw_dir
export M1N1_FILE_EFF=$m1n1_file
export JOURNAL_FILE_EFF=$journal_file
export JOURNALCTL_CMD_EFF=$journalctl_cmd
export UNAME_R_EFF=$uname_r
export MODULE_PROBE_STATUS=$module_probe_status
export MODULE_PROBE_DETAIL=$module_probe_detail
export REQUIRE_ALL_PORTS=$require_all_ports
export REQUIRE_DOCK_FIXES=$require_dock_fixes
export REQUIRE_REALTEK_FW=$require_realtek_fw
export REQUIRE_DOCK_DISPLAY=$require_dock_display

python3 - <<'PYEOF'
import glob
import os
import re
import shutil
import subprocess
import sys

dt_dir = os.environ["DT_DIR_EFF"]
sys_dir = os.environ["SYS_DIR_EFF"]
fw_dir = os.environ["FW_DIR_EFF"]
m1n1_file = os.environ["M1N1_FILE_EFF"]
journal_file = os.environ["JOURNAL_FILE_EFF"]
journalctl_cmd = os.environ["JOURNALCTL_CMD_EFF"]
uname_r = os.environ["UNAME_R_EFF"]
mod_status = os.environ["MODULE_PROBE_STATUS"]
mod_detail = os.environ["MODULE_PROBE_DETAIL"]
req_all_ports = os.environ["REQUIRE_ALL_PORTS"] == "1"
req_dock_fixes = os.environ["REQUIRE_DOCK_FIXES"] == "1"
req_realtek_fw = os.environ["REQUIRE_REALTEK_FW"] == "1"
req_dock_display = os.environ["REQUIRE_DOCK_DISPLAY"] == "1"

passes = 0
warns = 0
fails = 0


def emit(name: str, status: str, detail: str) -> None:
    global passes, warns, fails
    if status == "PASS":
        passes += 1
    elif status == "WARN":
        warns += 1
    else:
        fails += 1
    print(f"{name}: {status} - {detail}")


def read_text(path: str):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            return f.read().strip()
    except OSError:
        return None


def read_dt_strings(path: str):
    try:
        with open(path, "rb") as f:
            raw = f.read()
    except OSError:
        return []
    return [part.decode("utf-8", "replace") for part in raw.split(b"\x00") if part]


def dt_status(node_dir: str) -> str:
    vals = read_dt_strings(os.path.join(node_dir, "status"))
    return vals[0] if vals else "okay"


def parse_bracketed(text: str):
    if not text:
        return "", []
    tokens = text.split()
    active = ""
    plain = []
    for tok in tokens:
        if tok.startswith("[") and tok.endswith("]"):
            val = tok[1:-1]
            active = val
            plain.append(val)
        else:
            plain.append(tok)
    return active, plain


# 1. Board / SoC identity, kernel release, and mem_sleep mode
compat = read_dt_strings(os.path.join(dt_dir, "compatible"))
mem_sleep_raw = read_text(os.path.join(sys_dir, "power", "mem_sleep"))
mem_sleep_active, _ = parse_bracketed(mem_sleep_raw or "")
if compat:
    board = compat[0]
    soc = compat[1] if len(compat) > 1 else "unknown"
    sleep_note = f", mem_sleep={mem_sleep_active}" if mem_sleep_active else ""
    if any(c.startswith("apple,") for c in compat):
        emit("board", "PASS", f"{board} ({soc}), kernel {uname_r}{sleep_note}")
    else:
        emit("board", "WARN", f"non-Apple board {board} ({soc}), kernel {uname_r}{sleep_note}")
else:
    emit("board", "WARN", f"device-tree compatible unavailable under {dt_dir}, kernel {uname_r}")


# 2. Type-C / USB-PD port inventory (separating MagSafe 3 from USB-C ports)
dt_pd_nodes = []
for pat in (
    os.path.join(dt_dir, "soc*", "spmi@*", "usb-pd@*"),
    os.path.join(dt_dir, "soc*", "i2c@*", "usb-pd@*"),
):
    for node in sorted(glob.glob(pat)):
        if not os.path.isdir(node):
            continue
        rel = os.path.relpath(node, dt_dir)
        st = dt_status(node)
        conn_dir = os.path.join(node, "connector")
        has_conn = os.path.isdir(conn_dir)
        label_vals = read_dt_strings(os.path.join(conn_dir, "label")) if has_conn else []
        label = label_vals[0] if label_vals else ""
        no_liq = os.path.exists(os.path.join(node, "apple,no-liquid-detection"))
        is_magsafe = no_liq or not has_conn
        dt_pd_nodes.append({
            "path": "/" + rel,
            "abs": os.path.realpath(node),
            "status": st,
            "has_conn": has_conn,
            "label": label,
            "is_magsafe": is_magsafe,
        })

atc0_handoff_dir = os.path.join(dt_dir, "firmware", "atc0-handoff")
atc0_handoff_present = os.path.isdir(atc0_handoff_dir) and dt_status(atc0_handoff_dir) == "okay"
disabled_usbc_dt = [n for n in dt_pd_nodes if (not n["is_magsafe"]) and n["status"] != "okay"]
enabled_usbc_dt = [n for n in dt_pd_nodes if (not n["is_magsafe"]) and n["status"] == "okay"]

# If /firmware/atc0-handoff is okay, verify whether its apple,devices phandle
# targets (or DT usb-pd nodes) are actually disabled so an aura#278-enabled DTB
# with all targets okay is not falsely flagged.
atc0_handoff_disabling = False
if atc0_handoff_present:
    dev_prop = os.path.join(atc0_handoff_dir, "apple,devices")
    if os.path.isfile(dev_prop):
        try:
            raw_ph = open(dev_prop, "rb").read()
            phandles = {
                int.from_bytes(raw_ph[i:i + 4], "big")
                for i in range(0, len(raw_ph) - (len(raw_ph) % 4), 4)
            }
        except OSError:
            phandles = set()
        if phandles:
            ph_map = {}
            for root_p, _, files in os.walk(dt_dir):
                if "phandle" in files:
                    try:
                        raw_p = open(os.path.join(root_p, "phandle"), "rb").read()
                        if len(raw_p) == 4:
                            ph_map[int.from_bytes(raw_p, "big")] = root_p
                    except OSError:
                        pass
            for ph in phandles:
                target = ph_map.get(ph)
                if target and dt_status(target) != "okay":
                    atc0_handoff_disabling = True
                    break
        else:
            atc0_handoff_disabling = bool(disabled_usbc_dt)
    else:
        atc0_handoff_disabling = bool(disabled_usbc_dt)

# Check m1n1 bootloader binary for aura#574 and display route writer if readable
m1n1_notes = []
if m1n1_file and os.path.isfile(m1n1_file):
    try:
        with open(m1n1_file, "rb") as f:
            m1n1_bytes = f.read()
        has_574 = b"ATC0 kept for the debug link" in m1n1_bytes
        has_routes = b"%s/typec-routes/%s" in m1n1_bytes and b"port-type" in m1n1_bytes
        m1n1_notes.append(f"m1n1 aura#574={'yes' if has_574 else 'no'}")
        m1n1_notes.append(f"route-writer={'yes' if has_routes else 'no'}")
    except OSError:
        pass

# Inspect /sys/class/typec/port*
typec_root = os.path.join(sys_dir, "class", "typec")
sys_ports = []
if os.path.isdir(typec_root):
    raw_ports = []
    for entry in os.listdir(typec_root):
        m = re.fullmatch(r"port(\d+)", entry)
        if m:
            raw_ports.append((int(m.group(1)), entry))
    for num, entry in sorted(raw_ports):
        pdir = os.path.join(typec_root, entry)
        power_raw = read_text(os.path.join(pdir, "power_role")) or ""
        data_raw = read_text(os.path.join(pdir, "data_role")) or ""
        p_act, p_all = parse_bracketed(power_raw)
        d_act, d_all = parse_bracketed(data_raw)

        of_link = os.path.join(pdir, "device", "of_node")
        of_real = os.path.realpath(of_link) if os.path.exists(of_link) else ""
        label = ""
        is_magsafe = False
        if of_real and os.path.isdir(of_real):
            has_conn = os.path.isdir(os.path.join(of_real, "connector"))
            no_liq = os.path.exists(os.path.join(of_real, "apple,no-liquid-detection"))
            if has_conn:
                lvals = read_dt_strings(os.path.join(of_real, "connector", "label"))
                label = lvals[0] if lvals else ""
            if no_liq or not has_conn:
                is_magsafe = True
        elif p_all == ["sink"] and d_all == ["device"]:
            is_magsafe = True

        partner_dir = os.path.join(typec_root, f"port{num}-partner")
        partner = None
        if os.path.isdir(partner_dir):
            id_hdr = read_text(os.path.join(partner_dir, "identity", "id_header")) or ""
            id_prod = read_text(os.path.join(partner_dir, "identity", "product")) or ""
            vid = ""
            pid = ""
            try:
                if id_hdr:
                    vid = f"{int(id_hdr, 0) & 0xffff:04x}"
            except ValueError:
                pass
            try:
                if id_prod:
                    pid = f"{(int(id_prod, 0) >> 16) & 0xffff:04x}"
            except ValueError:
                pass
            usb_mode_raw = read_text(os.path.join(partner_dir, "usb_mode")) or ""
            usb_mode_act, _ = parse_bracketed(usb_mode_raw)
            svids = []
            for am in sorted(glob.glob(os.path.join(partner_dir, f"port{num}-partner.*"))):
                sv = read_text(os.path.join(am, "svid"))
                if sv:
                    svids.append(sv.lower())
            partner = {
                "vid": vid,
                "pid": pid,
                "usb_mode": usb_mode_act,
                "svids": svids,
                "is_dp_alt": "ff01" in svids,
                "is_tbt_usb4": ("8087" in svids) or (usb_mode_act == "usb4"),
            }
        sys_ports.append({
            "num": num,
            "name": entry,
            "label": label,
            "is_magsafe": is_magsafe,
            "power": p_act,
            "data": d_act,
            "partner": partner,
        })

sys_usbc_ports = [p for p in sys_ports if not p["is_magsafe"]]
sys_magsafe_ports = [p for p in sys_ports if p["is_magsafe"]]
dp_alt_partners = [p for p in sys_usbc_ports if p["partner"] and p["partner"]["is_dp_alt"]]
tbt_usb4_partners = [p for p in sys_usbc_ports if p["partner"] and p["partner"]["is_tbt_usb4"]]

port_parts = [f"{len(sys_usbc_ports)} enabled USB-C"]
if sys_magsafe_ports:
    ms_names = ",".join(p["name"] for p in sys_magsafe_ports)
    port_parts.append(f"{len(sys_magsafe_ports)} MagSafe 3 power-only ({ms_names})")
if disabled_usbc_dt:
    dis_labels = ",".join(n["label"] or os.path.basename(n["path"]) for n in disabled_usbc_dt)
    port_parts.append(f"{len(disabled_usbc_dt)} disabled USB-C in DT ({dis_labels})")
if atc0_handoff_disabling:
    port_parts.append("/firmware/atc0-handoff active")
if m1n1_notes:
    port_parts.append("; ".join(m1n1_notes))

for p in sys_usbc_ports:
    if p["partner"]:
        pr = p["partner"]
        vp = f"{pr['vid']}:{pr['pid']}" if pr["vid"] and pr["pid"] else "unknown-id"
        dock_tag = " [Dell WD19/WD19S DP-alt]" if vp == "413c:b070" else ""
        modes = []
        if pr["svids"]:
            modes.append("svid=" + ",".join(pr["svids"]))
        if pr["usb_mode"]:
            modes.append(f"usb_mode={pr['usb_mode']}")
        mode_s = " (" + ", ".join(modes) + ")" if modes else ""
        lbl = f" ({p['label']})" if p["label"] else ""
        port_parts.append(
            f"{p['name']}{lbl}: partner {vp}{dock_tag} data={p['data'] or '?'} power={p['power'] or '?'}{mode_s}"
        )

missing_probed_usbc = bool(enabled_usbc_dt) and len(sys_usbc_ports) < len(enabled_usbc_dt)
if not sys_usbc_ports:
    emit("typec_ports", "FAIL", "no enabled USB-C ports in /sys/class/typec; " + "; ".join(port_parts))
elif disabled_usbc_dt or atc0_handoff_disabling or missing_probed_usbc:
    st = "FAIL" if req_all_ports else "WARN"
    extras = []
    if disabled_usbc_dt or atc0_handoff_disabling:
        dis_desc = ",".join(n["label"] or os.path.basename(n["path"]) for n in disabled_usbc_dt)
        if atc0_handoff_disabling:
            target_desc = f"{dis_desc} / ATC0" if dis_desc else "ATC0"
            extras.append(f"disabled port(s) {target_desc}: power only, no USB/DisplayPort")
        else:
            extras.append(f"disabled USB-C port(s) {dis_desc}: no USB/DisplayPort")
    if missing_probed_usbc:
        extras.append(
            f"only {len(sys_usbc_ports)} of {len(enabled_usbc_dt)} enabled DT USB-C controller(s) registered in /sys/class/typec"
        )
    if sys_magsafe_ports and (disabled_usbc_dt or atc0_handoff_disabling):
        extras.append("note: MagSafe 3 power-only port is counted by omarchy-m-test ports.usb-c")
    emit("typec_ports", st, "; ".join(port_parts) + " (" + "; ".join(extras) + ")")
else:
    emit("typec_ports", "PASS", "; ".join(port_parts))


# 3. USB4 / Thunderbolt stack (acio + on-demand thunderbolt-apple-nhi)
acio_ok = 0
acio_dis = 0
for node in sorted(glob.glob(os.path.join(dt_dir, "soc*", "acio@*"))):
    if not os.path.isdir(node):
        continue
    if dt_status(node) == "okay":
        acio_ok += 1
    else:
        acio_dis += 1

acio_drv_dir = os.path.join(sys_dir, "bus", "platform", "drivers", "thunderbolt-apple-acio")
acio_bound = []
if os.path.isdir(acio_drv_dir):
    for entry in sorted(os.listdir(acio_drv_dir)):
        if ".acio" in entry:
            acio_bound.append(entry)

tb_dev_dir = os.path.join(sys_dir, "bus", "thunderbolt", "devices")
tb_has_bus = os.path.isdir(tb_dev_dir)
tb_domains = []
tb_linked = 0
if tb_has_bus:
    for entry in sorted(os.listdir(tb_dev_dir)):
        uev = read_text(os.path.join(tb_dev_dir, entry, "uevent")) or ""
        m = re.search(r"^DEVTYPE=(.+)$", uev, re.MULTILINE)
        devtype = m.group(1) if m else ""
        if devtype == "thunderbolt_domain":
            tb_domains.append(entry)
        elif devtype == "thunderbolt_device" and not re.fullmatch(r"\d+-0", entry):
            tb_linked += 1

if not tb_has_bus:
    if tbt_usb4_partners:
        names = ",".join(p["name"] for p in tbt_usb4_partners)
        emit("usb4_thunderbolt", "FAIL", f"Thunderbolt/USB4 partner attached on {names} but no /sys/bus/thunderbolt/devices bus in running kernel")
    else:
        emit("usb4_thunderbolt", "WARN", f"no /sys/bus/thunderbolt/devices bus registered (module not loaded or CONFIG_USB4 disabled; acio bound={len(acio_bound)}, DT okay={acio_ok}/disabled={acio_dis})")
elif tbt_usb4_partners and not tb_domains:
    names = ",".join(p["name"] for p in tbt_usb4_partners)
    emit(
        "usb4_thunderbolt",
        "FAIL",
        f"Thunderbolt/USB4 partner attached on {names} but 0 domains registered (acio bound={len(acio_bound)}, DT okay={acio_ok}/disabled={acio_dis})",
    )
elif tb_domains:
    st = "WARN" if (acio_ok > 0 and len(acio_bound) < acio_ok) else "PASS"
    unbound_note = f"; warning: only {len(acio_bound)} of {acio_ok} enabled DT acio controller(s) bound" if st == "WARN" else ""
    emit(
        "usb4_thunderbolt",
        st,
        f"{len(tb_domains)} Thunderbolt/USB4 domain(s), {tb_linked} linked device(s), acio bound={len(acio_bound)} (DT okay={acio_ok}/disabled={acio_dis}){unbound_note}",
    )
else:
    if dp_alt_partners:
        reason = "attached partner is DP Alt Mode only (no svid=8087 / usb4); on-demand thunderbolt-apple-nhi idle by design"
    else:
        reason = "no Thunderbolt/USB4 partner attached; on-demand thunderbolt-apple-nhi idle by design"
    if acio_ok > 0 and len(acio_bound) < acio_ok:
        emit(
            "usb4_thunderbolt",
            "WARN",
            f"0 domains ({reason}); only {len(acio_bound)} of {acio_ok} enabled DT acio controller(s) bound (DT okay={acio_ok}/disabled={acio_dis})",
        )
    else:
        emit(
            "usb4_thunderbolt",
            "PASS",
            f"0 domains ({reason}); acio bound={len(acio_bound)} (DT okay={acio_ok}/disabled={acio_dis})",
        )


# 4. External DCP / DisplayPort connectors & USB dock inventory (VID/PID only)
usb_dev_dir = os.path.join(sys_dir, "bus", "usb", "devices")
usb_ids = set()
usb_device_count = 0
if os.path.isdir(usb_dev_dir):
    for entry in sorted(os.listdir(usb_dev_dir)):
        if ":" in entry or entry.startswith("usb"):
            continue
        p = os.path.join(usb_dev_dir, entry)
        vid = read_text(os.path.join(p, "idVendor"))
        pid = read_text(os.path.join(p, "idProduct"))
        if vid and pid:
            usb_ids.add(f"{vid.lower()}:{pid.lower()}")
            usb_device_count += 1

has_dell_mst = "413c:b06f" in usb_ids
has_dell_ec = "413c:b06e" in usb_ids
realtek_attached = sorted(id_ for id_ in ("0bda:8153", "0bda:8156", "0bda:8152") if id_ in usb_ids)

drm_dir = os.path.join(sys_dir, "class", "drm")
usbc_conns = []
hdmi_conns = []
if os.path.isdir(drm_dir):
    for entry in sorted(os.listdir(drm_dir)):
        m = re.fullmatch(r"card\d+-(.+)", entry)
        if not m:
            continue
        cname = m.group(1)
        cpath = os.path.join(drm_dir, entry)
        st = read_text(os.path.join(cpath, "status"))
        if st is None:
            continue
        en = read_text(os.path.join(cpath, "enabled")) or ""
        modes_raw = read_text(os.path.join(cpath, "modes")) or ""
        pref = modes_raw.splitlines()[0] if modes_raw else ""
        item = {"full": entry, "name": cname, "status": st, "enabled": en, "mode": pref}
        if cname.startswith(("DP-", "USB-")):
            usbc_conns.append(item)
        elif cname.startswith("HDMI-"):
            hdmi_conns.append(item)

connected_usbc = [c for c in usbc_conns if c["status"] == "connected"]
lit_usbc = [c for c in connected_usbc if c["enabled"] == "enabled"]
unlit_usbc = [c for c in connected_usbc if c["enabled"] != "enabled"]
connected_hdmi = [c for c in hdmi_conns if c["status"] == "connected"]

disp_parts = [f"{len(usbc_conns)} USB-C DP connector(s)"]
for c in connected_usbc:
    mstr = f", {c['mode']} preferred" if c["mode"] else ""
    disp_parts.append(f"{c['full']}={c['status']}/{c['enabled']}{mstr}")
for c in connected_hdmi:
    mstr = f", {c['mode']} preferred" if c["mode"] else ""
    disp_parts.append(f"{c['full']}={c['status']}/{c['enabled']} (HDMI){mstr}")
if has_dell_mst:
    disp_parts.append("Dell MST hub 413c:b06f attached (Apple DCP DP-alt SST: 1 display per USB-C dock)")

if not usbc_conns:
    emit("external_displays", "FAIL", "no USB-C DP/USB DRM connectors exposed by appledrm")
elif unlit_usbc:
    st = "FAIL" if req_dock_display else "WARN"
    emit("external_displays", st, "connected USB-C display not enabled: " + "; ".join(disp_parts))
elif dp_alt_partners and not connected_usbc:
    st = "FAIL" if req_dock_display else "WARN"
    emit(
        "external_displays",
        st,
        "DP Alt Mode partner attached but 0 USB-C DRM displays connected (no HPD / dark-screen state): " + "; ".join(disp_parts),
    )
elif req_dock_display and not lit_usbc:
    emit("external_displays", "FAIL", "no active USB-C external display (--require-dock-display): " + "; ".join(disp_parts))
else:
    emit("external_displays", "PASS", "; ".join(disp_parts))


# 5. Kernel Type-C dock display & s2idle fix readiness (appledrm)
if mod_status == "present":
    emit("kernel_dock_fixes", "PASS", mod_detail)
elif mod_status == "builtin":
    st = "FAIL" if req_dock_fixes else "WARN"
    emit("kernel_dock_fixes", st, mod_detail)
elif mod_status in ("absent", "missing", "unreadable", "no-decompressor", "corrupt"):
    st = "FAIL" if req_dock_fixes else "WARN"
    extra = ""
    if mod_status == "absent" and mem_sleep_active == "s2idle":
        extra = "; mem_sleep=s2idle (ensure kernel also carries #4264 SSPS across s2idle in tipd)"
    emit("kernel_dock_fixes", st, mod_detail + extra)
else:
    emit("kernel_dock_fixes", "WARN", f"unknown module status: {mod_status}")


# 6. Dock USB Ethernet firmware (r8152 / core/linux-firmware-realtek)
rtl_candidates = (
    os.path.join(fw_dir, "rtl_nic", "rtl8153b-2.fw"),
    os.path.join(fw_dir, "rtl_nic", "rtl8153b-2.fw.zst"),
    os.path.join(fw_dir, "rtl_nic", "rtl8153b-2.fw.xz"),
    os.path.join(fw_dir, "rtl_nic", "rtl8153b-2.fw.gz"),
)
rtl_found = next((p for p in rtl_candidates if os.path.isfile(p)), "")
usb_note_parts = [f"{usb_device_count} USB device(s)"]
if has_dell_ec or has_dell_mst:
    dell_found = ",".join(x for x in ("413c:b06e" if has_dell_ec else "", "413c:b06f" if has_dell_mst else "") if x)
    usb_note_parts.append(f"Dell dock HIDs={dell_found}")
if realtek_attached:
    usb_note_parts.append(f"Realtek USB Ethernet attached={','.join(realtek_attached)}")

if rtl_found:
    emit("realtek_firmware", "PASS", f"{os.path.basename(rtl_found)} present; " + "; ".join(usb_note_parts))
else:
    st = "FAIL" if req_realtek_fw else "WARN"
    emit(
        "realtek_firmware",
        st,
        f"rtl_nic/rtl8153b-2.fw missing under {fw_dir} (install core/linux-firmware-realtek for r8152 dock Gigabit Ethernet); "
        + "; ".join(usb_note_parts),
    )


# 7. Privacy-safe kernel boot-log signature scan (counts only, never raw lines)
j_text = None
j_source = ""
if journal_file:
    j_text = read_text(journal_file)
    j_source = "file"
else:
    if shutil.which(journalctl_cmd):
        try:
            proc = subprocess.run(
                [journalctl_cmd, "-q", "-b", "-k", "--no-pager"],
                capture_output=True,
                text=True,
                errors="replace",
                timeout=15,
                check=False,
            )
            cleaned = (proc.stdout or "").strip()
            if proc.returncode == 0 and cleaned and cleaned != "-- No entries --":
                j_text = proc.stdout
                j_source = "journalctl"
        except (OSError, subprocess.TimeoutExpired):
            j_text = None

if j_text is None:
    emit("journal_health", "WARN", "kernel boot log unreadable (pass --journal-file PATH for offline check)")
else:
    c_route2_skip = len(re.findall(r"typec-routes/route@2: its DP PHY is disabled, route skipped", j_text))
    c_logic_err = len(re.findall(r"DPTXController\.cpp:4728: logic error: called with device == NULL", j_text))
    c_rtl_fail = len(re.findall(r"Direct firmware load for rtl_nic/rtl8153b-2\.fw failed", j_text))
    c_alloc_phy = len(re.findall(r"allocated Type-C DPTX PHY \d+", j_text))
    c_hpd_assert = len(re.findall(r"plug_gated: display HPD asserted", j_text))
    c_afk_nomatch = len(re.findall(r"unable to match service AppleDCPDPTXController", j_text))

    # Track allocated Type-C DPTX PHY -> plug_gated: display HPD asserted in line
    # order per apple-dcp instance so mid-boot dark attaches (alloc -> HPD -> alloc
    # with no second HPD, as in Boot -4 after s2idle) are caught alongside cold-boot
    # dark screens.
    pending_dcp = {}
    unanswered_alloc = 0
    saw_dcp_prefix = False
    for line in j_text.splitlines():
        m_alloc = re.search(r"apple-dcp\s+([0-9a-fA-F]+\.dcp):.*allocated Type-C DPTX PHY \d+", line)
        m_hpd = re.search(r"apple-dcp\s+([0-9a-fA-F]+\.dcp):.*plug_gated: display HPD asserted", line)
        if m_alloc:
            saw_dcp_prefix = True
            dev = m_alloc.group(1)
            if pending_dcp.get(dev):
                unanswered_alloc += 1
            pending_dcp[dev] = True
        elif m_hpd:
            saw_dcp_prefix = True
            dev = m_hpd.group(1)
            pending_dcp[dev] = False
    if saw_dcp_prefix:
        unanswered_alloc += sum(1 for v in pending_dcp.values() if v)
    elif c_alloc_phy > c_hpd_assert:
        unanswered_alloc = c_alloc_phy - c_hpd_assert

    j_parts = [
        f"source={j_source}",
        f"route@2-skipped={c_route2_skip}",
        f"dptx-null-logic-err={c_logic_err}",
        f"rtl8153b-fw-err={c_rtl_fail}",
        f"dptx-phy-alloc={c_alloc_phy}",
        f"hpd-asserted={c_hpd_assert}",
        f"unanswered-dptx-alloc={unanswered_alloc}",
        f"afk-dptx-nomatch={c_afk_nomatch}",
    ]
    if unanswered_alloc > 0:
        j_parts.append(f"{unanswered_alloc} DPTX PHY allocation(s) without subsequent HPD assertion (dark-screen signature)")
    if c_logic_err > 0 or c_rtl_fail > 0 or unanswered_alloc > 0 or c_afk_nomatch > 0:
        emit("journal_health", "WARN", ", ".join(j_parts))
    else:
        emit("journal_health", "PASS", ", ".join(j_parts))

summary_status = "FAIL" if fails > 0 else "PASS"
print(f"SUMMARY: {summary_status} ({fails} fail, {warns} warn, {passes} pass)")
sys.exit(1 if fails > 0 else 0)
PYEOF
