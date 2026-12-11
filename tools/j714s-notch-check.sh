#!/bin/bash
# Read-only display.notch-strip audit for Omarchy on Apple Silicon Macs
# (M5 Pro J714s / T6050 and M1-M5 notched/non-notched Macs; OMS-92,
# JOURNEY-M5 M5.22).
#
# Never runs sudo, never loads modules, and never writes to disk or sysfs.
#
# Checks:
#   1. Board / SoC identity and DCP apple,notch-height from device-tree
#   2. appledrm notch interface (legacy show_notch param vs Linux 7.3+ runtime)
#   3. Stale modprobe.d show_notch=1 options (omacom/omarchy-mac-pkgs#283)
#   4. Bootloader /chosen/{aurora,asahi},show-notch (exact kernel string rules)
#   5. Live DRM eDP connector discovery across all cards (two-card M5 card2-eDP-1,
#      M5 Max eDP-2, notch sysfs 'shown'/'hidden', preferred mode)
#   6. Omarchy display-cutouts.json & optional Hyprland eDP geometry alignment
#   7. Kernel boot log (Detected display with notch / unknown parameter warning)
#   8. Installed omarchy-m-test scripts.py display.notch-strip readiness
#
# Usage:
#   bash tools/j714s-notch-check.sh \
#     [--dt-dir DIR] [--sys-dir DIR] [--etc-modprobe-dir DIR] \
#     [--usr-modprobe-dir DIR] [--cutouts-file PATH] [--modinfo-file PATH] \
#     [--dmesg-file PATH] [--hypr-monitors-file PATH] [--scripts-py PATH] \
#     [--require-patched-test]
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
etc_modprobe_dir=${ETC_MODPROBE_DIR:-/etc/modprobe.d}
etc_modprobe_explicit=0
usr_modprobe_dir=${USR_MODPROBE_DIR:-/usr/lib/modprobe.d}
usr_modprobe_explicit=0
cutouts_file=${CUTOUTS_FILE:-/usr/share/omarchy-platform/display-cutouts.json}
cutouts_explicit=0
modinfo_file=${MODINFO_FILE:-}
modinfo_explicit=0
dmesg_file=${DMESG_FILE:-}
dmesg_explicit=0
hypr_monitors_file=${HYPR_MONITORS_FILE:-}
hypr_monitors_explicit=0
scripts_py=${SCRIPTS_PY:-}
scripts_explicit=0
require_patched_test=0

modinfo_cmd=${MODINFO_CMD:-modinfo}
journalctl_cmd=${JOURNALCTL_CMD:-journalctl}
dmesg_cmd=${DMESG_CMD:-dmesg}
hyprctl_cmd=${HYPRCTL_CMD:-hyprctl}

usage() {
  cat >&2 <<'EOF'
usage: j714s-notch-check.sh [--dt-dir DIR] [--sys-dir DIR]
         [--etc-modprobe-dir DIR] [--usr-modprobe-dir DIR]
         [--cutouts-file PATH] [--modinfo-file PATH] [--dmesg-file PATH]
         [--hypr-monitors-file PATH] [--scripts-py PATH]
         [--require-patched-test]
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
    --etc-modprobe-dir)
      (($# >= 2)) || usage
      etc_modprobe_dir=$2
      etc_modprobe_explicit=1
      shift
      ;;
    --usr-modprobe-dir)
      (($# >= 2)) || usage
      usr_modprobe_dir=$2
      usr_modprobe_explicit=1
      shift
      ;;
    --cutouts-file)
      (($# >= 2)) || usage
      cutouts_file=$2
      cutouts_explicit=1
      shift
      ;;
    --modinfo-file)
      (($# >= 2)) || usage
      modinfo_file=$2
      modinfo_explicit=1
      shift
      ;;
    --dmesg-file)
      (($# >= 2)) || usage
      dmesg_file=$2
      dmesg_explicit=1
      shift
      ;;
    --hypr-monitors-file)
      (($# >= 2)) || usage
      hypr_monitors_file=$2
      hypr_monitors_explicit=1
      shift
      ;;
    --scripts-py)
      (($# >= 2)) || usage
      scripts_py=$2
      scripts_explicit=1
      shift
      ;;
    --require-patched-test) require_patched_test=1 ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
  shift
done

check_explicit_dir() {
  local label=$1 flag=$2 path=$3
  if ((flag)); then
    if [[ ! -d $path || ! -r $path ]]; then
      echo "j714s-notch-check: $label directory unreadable ($path)" >&2
      exit 2
    fi
  fi
}

check_explicit_readable() {
  local label=$1 flag=$2 path=$3
  if ((flag)); then
    if [[ ! -f $path || ! -r $path ]]; then
      echo "j714s-notch-check: $label file unreadable ($path)" >&2
      exit 2
    fi
  fi
}

check_explicit_dir "dt-dir" "$dt_explicit" "$dt_dir"
check_explicit_dir "sys-dir" "$sys_explicit" "$sys_dir"
check_explicit_dir "etc-modprobe-dir" "$etc_modprobe_explicit" "$etc_modprobe_dir"
check_explicit_dir "usr-modprobe-dir" "$usr_modprobe_explicit" "$usr_modprobe_dir"
check_explicit_readable "cutouts-file" "$cutouts_explicit" "$cutouts_file"
check_explicit_readable "modinfo-file" "$modinfo_explicit" "$modinfo_file"
check_explicit_readable "dmesg-file" "$dmesg_explicit" "$dmesg_file"
check_explicit_readable "hypr-monitors-file" "$hypr_monitors_explicit" "$hypr_monitors_file"
check_explicit_readable "scripts-py" "$scripts_explicit" "$scripts_py"

find_scripts_py() {
  local -a home_eng=() home_std=() sys_eng=() sys_std=() found=()
  local cand group
  shopt -s nullglob
  if [[ -n ${HOME:-} ]]; then
    home_eng=("$HOME/.local/share/lab/engine/"*/omarchy-m-test/omarchy_m_test/scripts.py)
    home_std=("$HOME/.local/share/omarchy-m-test/omarchy_m_test/scripts.py")
  fi
  sys_eng=(/home/*/.local/share/lab/engine/*/omarchy-m-test/omarchy_m_test/scripts.py)
  sys_std=(/home/*/.local/share/omarchy-m-test/omarchy_m_test/scripts.py)
  shopt -u nullglob

  # Prefer the newest lab/engine/<hash> copy (which `lab test` runs), then standalone.
  for group in home_eng home_std sys_eng sys_std; do
    found=()
    local -n arr="$group"
    for cand in "${arr[@]}"; do
      if [[ -f $cand && -r $cand ]]; then
        found+=("$cand")
      fi
    done
    if (( ${#found[@]} > 0 )); then
      python3 -c '
import os, sys
paths = sys.argv[1:]
paths.sort(key=lambda p: (os.path.getmtime(p), p), reverse=True)
print(paths[0])
' "${found[@]}"
      return 0
    fi
  done
  return 1
}

if [[ -z $scripts_py ]]; then
  scripts_py=$(find_scripts_py || true)
fi

modinfo_text=""
modinfo_available=0
if [[ -n $modinfo_file ]]; then
  if [[ -f $modinfo_file && -r $modinfo_file ]]; then
    modinfo_text=$(cat "$modinfo_file")
    modinfo_available=1
  fi
elif command -v "$modinfo_cmd" >/dev/null 2>&1; then
  if modinfo_out=$("$modinfo_cmd" -F parm appledrm 2>/dev/null); then
    modinfo_text=$modinfo_out
    modinfo_available=1
  fi
fi

dmesg_text=""
dmesg_available=0
if [[ -n $dmesg_file ]]; then
  if [[ -f $dmesg_file && -r $dmesg_file ]]; then
    dmesg_text=$(cat "$dmesg_file")
    dmesg_available=1
  fi
else
  if command -v "$journalctl_cmd" >/dev/null 2>&1; then
    if j_out=$("$journalctl_cmd" -b -k --no-pager 2>/dev/null); then
      if [[ -n $j_out ]]; then
        dmesg_text=$j_out
        dmesg_available=1
      fi
    fi
  fi
  if (( ! dmesg_available )) && command -v "$dmesg_cmd" >/dev/null 2>&1; then
    if d_out=$("$dmesg_cmd" 2>/dev/null); then
      if [[ -n $d_out ]]; then
        dmesg_text=$d_out
        dmesg_available=1
      fi
    fi
  fi
fi

hypr_json=""
hypr_available=0
if [[ -n $hypr_monitors_file ]]; then
  if [[ -f $hypr_monitors_file && -r $hypr_monitors_file ]]; then
    hypr_json=$(cat "$hypr_monitors_file")
    hypr_available=1
  fi
elif [[ -n ${HYPRLAND_INSTANCE_SIGNATURE:-} ]] && command -v "$hyprctl_cmd" >/dev/null 2>&1; then
  if h_out=$("$hyprctl_cmd" monitors -j 2>/dev/null); then
    if [[ -n $h_out ]]; then
      hypr_json=$h_out
      hypr_available=1
    fi
  fi
fi

python3 - "$dt_dir" "$sys_dir" "$etc_modprobe_dir" "$usr_modprobe_dir" "$cutouts_file" \
  "$modinfo_available" "$modinfo_text" "$dmesg_available" "$dmesg_text" \
  "$hypr_available" "$hypr_json" "$scripts_py" "$require_patched_test" <<'PY'
import ast
import json
import os
import re
import struct
import sys

(
    dt_dir_raw,
    sys_dir_raw,
    etc_modprobe_raw,
    usr_modprobe_raw,
    cutouts_file,
    modinfo_avail_raw,
    modinfo_text,
    dmesg_avail_raw,
    dmesg_text,
    hypr_avail_raw,
    hypr_json,
    scripts_py,
    require_patched_raw,
) = sys.argv[1:14]

dt_dir = os.path.normpath(dt_dir_raw)
sys_dir = os.path.normpath(sys_dir_raw)
etc_modprobe_dir = os.path.normpath(etc_modprobe_raw)
usr_modprobe_dir = os.path.normpath(usr_modprobe_raw)
modinfo_available = modinfo_avail_raw == "1"
dmesg_available = dmesg_avail_raw == "1"
hypr_available = hypr_avail_raw == "1"
require_patched = require_patched_raw == "1"

KNOWN_NOTCH_BOARDS = {
    "j314s", "j314c", "j316s", "j316c",
    "j413", "j414s", "j414c", "j415", "j416s", "j416c",
    "j504", "j514s", "j514c", "j514m", "j516s", "j516c", "j516m",
    "j604", "j613", "j614s", "j614c", "j615", "j616s", "j616c",
    "j713", "j714s", "j714c", "j715", "j716s", "j716c",
    "j813", "j815", "k114s", "k114c", "k116s", "k116c",
}
KNOWN_NO_NOTCH_BOARDS = {
    "j274", "j293", "j313", "j375c", "j375d", "j433", "j434", "j456", "j457",
    "j473", "j474", "j475c", "j475d", "j493", "j180d", "j575c", "j575d",
    "j623", "j624", "j700", "j773g", "j773s", "j873g", "j873s",
}
NOTCH_PANEL_MODES = {"3024x1964", "3024x1986", "3456x2234", "3472x2266", "2560x1664", "2880x1864"}
MODE_RE = re.compile(r"^[0-9]+x[0-9]+$")

fails = 0
warns = 0


def emit(level: str, name: str, detail: str) -> None:
    global fails, warns
    if level == "FAIL":
        fails += 1
    elif level == "WARN":
        warns += 1
    print(f"{level:<5} {name}: {detail}")


def read_bytes(path: str) -> bytes | None:
    try:
        with open(path, "rb") as fh:
            return fh.read()
    except OSError:
        return None


def read_text(path: str) -> str | None:
    raw = read_bytes(path)
    if raw is None:
        return None
    return raw.decode("utf-8", "replace")


def read_dt_strings(path: str) -> list[str]:
    raw = read_bytes(path)
    if not raw:
        return []
    return [part.decode("utf-8", "replace") for part in raw.split(b"\x00") if part]


def read_dt_u32(path: str) -> int | None:
    raw = read_bytes(path)
    if raw is None or len(raw) != 4:
        return None
    return struct.unpack(">I", raw)[0]


def parse_chosen_string(raw: bytes | None) -> tuple[str | None, str]:
    """Match kernel aurora_chosen_read_string() / of_property_read_string() semantics."""
    if raw is None:
        return None, "absent"
    if not raw:
        return None, "empty"
    if b"\x00" not in raw:
        return None, f"unterminated({raw.hex()})"
    head = raw.split(b"\x00", 1)[0]
    if not head:
        return None, f"nul_leading({raw.hex()})"
    return head.decode("utf-8", "replace"), "valid"


# --- 1. Board identity & DCP apple,notch-height ---
compat = read_dt_strings(os.path.join(dt_dir, "compatible"))
board = "unknown"
soc = "unknown"
for c in compat:
    if c.startswith("apple,") and c != "apple,arm-platform":
        token = c.split(",", 1)[1]
        if re.fullmatch(r"t\d+[a-z]*", token):
            if soc == "unknown":
                soc = token
        elif board == "unknown":
            board = token

dcp_notch_height = None
dcp_node_rel = None
for parent_rel in ("soc", ""):
    parent = os.path.join(dt_dir, parent_rel) if parent_rel else dt_dir
    if not os.path.isdir(parent):
        continue
    try:
        entries = sorted(os.listdir(parent))
    except OSError:
        continue
    for entry in entries:
        if entry == "soc" or entry.startswith("soc@"):
            sub = os.path.join(parent, entry)
            if os.path.isdir(sub):
                try:
                    sub_entries = sorted(os.listdir(sub))
                except OSError:
                    sub_entries = []
                for se in sub_entries:
                    if se.startswith("dcp@"):
                        nh = read_dt_u32(os.path.join(sub, se, "apple,notch-height"))
                        if nh is not None:
                            dcp_notch_height = nh
                            dcp_node_rel = f"/{entry}/{se}"
                            break
            if dcp_notch_height is not None:
                break
        elif entry.startswith("dcp@"):
            nh = read_dt_u32(os.path.join(parent, entry, "apple,notch-height"))
            if nh is not None:
                dcp_notch_height = nh
                dcp_node_rel = f"/{parent_rel}/{entry}" if parent_rel else f"/{entry}"
                break
    if dcp_notch_height is not None:
        break

if board in KNOWN_NOTCH_BOARDS:
    has_notch = True
elif board in KNOWN_NO_NOTCH_BOARDS:
    has_notch = False
elif dcp_notch_height is not None and dcp_notch_height > 0:
    has_notch = True
else:
    has_notch = None

if not compat:
    emit("FAIL", "board_identity", f"unreadable compatible under {dt_dir}")
else:
    nh_desc = f"{dcp_notch_height}px ({dcp_node_rel})" if dcp_notch_height is not None else "absent"
    notch_desc = "yes" if has_notch is True else "no" if has_notch is False else "unknown"
    emit("PASS", "board_identity", f"board={board} soc={soc} has_notch={notch_desc} dt_notch_height={nh_desc}")

# --- 2. appledrm notch interface (legacy show_notch param vs Linux 7.3+) ---
param_path = os.path.join(sys_dir, "module", "appledrm", "parameters", "show_notch")
param_val = read_text(param_path)
modinfo_has_show_notch = None
if modinfo_available:
    modinfo_has_show_notch = any(
        line.split(":", 1)[0].strip() == "show_notch"
        for line in modinfo_text.splitlines()
        if line.strip()
    )

legacy_param_mode = param_val is not None
if legacy_param_mode:
    pv = param_val.strip()
    if has_notch is False:
        emit("PASS", "kernel_notch_iface", f"mode=legacy_module_param show_notch={pv} (non-notched Mac)")
    elif pv == "Y":
        emit("PASS", "kernel_notch_iface", "mode=legacy_module_param show_notch=Y")
    else:
        emit("FAIL", "kernel_notch_iface", f"mode=legacy_module_param show_notch={pv!r} (expected 'Y')")
else:
    mi_desc = "absent" if modinfo_has_show_notch is False else "present" if modinfo_has_show_notch is True else "unknown"
    emit("PASS", "kernel_notch_iface", f"mode=runtime_sysfs_and_chosen sysfs_show_notch=absent modinfo_show_notch={mi_desc}")

# --- 3. modprobe.d show_notch option check (with /etc masking /usr/lib) ---
effective_files: dict[str, str] = {}
for base_dir in (usr_modprobe_dir, etc_modprobe_dir):
    if not os.path.isdir(base_dir):
        continue
    try:
        names = sorted(os.listdir(base_dir))
    except OSError:
        continue
    for name in names:
        if not name.endswith(".conf"):
            continue
        full = os.path.join(base_dir, name)
        if os.path.islink(full) and os.readlink(full) == "/dev/null":
            effective_files.pop(name, None)
        elif os.path.isfile(full):
            effective_files[name] = full

show_notch_entries: list[tuple[str, str]] = []
for name in sorted(effective_files):
    path = effective_files[name]
    txt = read_text(path)
    if txt is None:
        continue
    # Join backslash-continued lines as kmod does.
    joined_lines: list[str] = []
    buf = ""
    for raw_line in txt.splitlines():
        if raw_line.endswith("\\"):
            buf += raw_line[:-1] + " "
        else:
            joined_lines.append(buf + raw_line)
            buf = ""
    if buf:
        joined_lines.append(buf)
    for line in joined_lines:
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        parts = stripped.split()
        if len(parts) >= 3 and parts[0] == "options" and parts[1].replace("-", "_") == "appledrm":
            for opt in parts[2:]:
                key = opt.split("=", 1)[0].replace("-", "_")
                if key == "show_notch":
                    show_notch_entries.append((path, opt))

if not legacy_param_mode:
    if show_notch_entries:
        desc = ", ".join(f"{p}:{o}" for p, o in show_notch_entries)
        emit(
            "WARN",
            "stale_modprobe",
            f"stale appledrm show_notch option active on 7.3+ kernel ({desc}); "
            "harmlessly ignored by kernel, retired by omacom/omarchy-mac-pkgs#283",
        )
    else:
        emit("PASS", "stale_modprobe", "no stale appledrm show_notch modprobe option active")
else:
    if any(opt.replace("-", "_") in ("show_notch=1", "show_notch=Y", "show_notch=y") for _, opt in show_notch_entries):
        emit("PASS", "stale_modprobe", f"legacy show_notch configured ({show_notch_entries[0][0]})")
    elif has_notch is False:
        emit("PASS", "stale_modprobe", "non-notched Mac; no show_notch modprobe option needed")
    else:
        emit("WARN", "stale_modprobe", "legacy kernel has show_notch parameter but no show_notch=1 option found in modprobe.d")

# --- 4. Live DRM eDP connector discovery & runtime notch sysfs ---
drm_dir = os.path.join(sys_dir, "class", "drm")
edp_names: list[str] = []
if os.path.isdir(drm_dir):
    try:
        edp_names = sorted(name for name in os.listdir(drm_dir) if "-eDP-" in name)
    except OSError:
        edp_names = []

if len(edp_names) > 1:
    def _edp_rank(name: str) -> tuple[int, str]:
        st = (read_text(os.path.join(drm_dir, name, "status")) or "").strip()
        return (0 if st == "connected" else 2 if st == "disconnected" else 1, name)
    edp_names.sort(key=_edp_rank)

edp_connector = None
edp_status = None
edp_enabled = None
edp_notch = None
edp_mode = None
for name in edp_names:
    cdir = os.path.join(drm_dir, name)
    st = (read_text(os.path.join(cdir, "status")) or "").strip() or "unknown"
    en = (read_text(os.path.join(cdir, "enabled")) or "").strip() or "unknown"
    nt = read_text(os.path.join(cdir, "notch"))
    nt_val = nt.strip() if nt is not None and nt.strip() else None
    modes_raw = (read_text(os.path.join(cdir, "modes")) or "").split()
    first_mode = modes_raw[0] if modes_raw and MODE_RE.match(modes_raw[0]) else None
    if edp_connector is None or (edp_notch is None and nt_val is not None):
        edp_connector = name
        edp_status = st
        edp_enabled = en
        edp_notch = nt_val
        edp_mode = first_mode
        if nt_val is not None:
            break

# --- 5. Bootloader /chosen/{aurora,asahi},show-notch ---
chosen_dir = os.path.join(dt_dir, "chosen")
aurora_raw = read_bytes(os.path.join(chosen_dir, "aurora,show-notch"))
asahi_raw = read_bytes(os.path.join(chosen_dir, "asahi,show-notch"))
aurora_val, aurora_state = parse_chosen_string(aurora_raw)
asahi_val, asahi_state = parse_chosen_string(asahi_raw)

chosen_prop = None
chosen_val = None
if aurora_val is not None:
    chosen_prop, chosen_val = "aurora,show-notch", aurora_val
elif asahi_val is not None:
    chosen_prop, chosen_val = "asahi,show-notch", asahi_val

if has_notch is False:
    emit("PASS", "chosen_show_notch", f"non-notched Mac (aurora={aurora_state} asahi={asahi_state})")
elif chosen_val == "1":
    emit("PASS", "chosen_show_notch", f"{chosen_prop}='1' (matches dcp_boot_show_notch)")
elif chosen_val is not None:
    if edp_notch == "shown":
        emit(
            "WARN",
            "chosen_show_notch",
            f"{chosen_prop}={chosen_val!r} at boot, overridden at runtime to notch=shown on {edp_connector}",
        )
    else:
        emit(
            "FAIL",
            "chosen_show_notch",
            f"{chosen_prop}={chosen_val!r} hides notch at boot and runtime connector notch is {edp_notch or 'absent'}",
        )
else:
    detail = f"aurora={aurora_state} asahi={asahi_state}"
    if edp_notch == "shown" or legacy_param_mode:
        emit("WARN", "chosen_show_notch", f"no valid /chosen show-notch string ({detail}); runtime/param active")
    elif edp_mode in NOTCH_PANEL_MODES:
        emit("WARN", "chosen_show_notch", f"no valid /chosen show-notch string ({detail}); panel mode is {edp_mode}")
    else:
        emit("FAIL", "chosen_show_notch", f"no valid /chosen show-notch string ({detail}) and notch not shown")

# Emit drm_edp_connector verdict
if has_notch is False:
    emit("PASS", "drm_edp_connector", f"non-notched Mac (connector={edp_connector or 'none'} mode={edp_mode or 'none'})")
elif edp_connector is None:
    emit("FAIL", "drm_edp_connector", f"no *-eDP-* connector found under {drm_dir}")
elif edp_notch == "shown":
    emit(
        "PASS",
        "drm_edp_connector",
        f"connector={edp_connector} status={edp_status} enabled={edp_enabled} notch=shown mode={edp_mode or 'unknown'}",
    )
elif edp_notch is not None:
    emit(
        "FAIL",
        "drm_edp_connector",
        f"connector={edp_connector} status={edp_status} enabled={edp_enabled} notch={edp_notch!r} mode={edp_mode or 'unknown'} (expected 'shown')",
    )
elif edp_mode in NOTCH_PANEL_MODES:
    emit(
        "PASS",
        "drm_edp_connector",
        f"connector={edp_connector} status={edp_status} enabled={edp_enabled} notch=absent mode={edp_mode} (full notched height)",
    )
else:
    emit(
        "FAIL",
        "drm_edp_connector",
        f"connector={edp_connector} status={edp_status} enabled={edp_enabled} notch=absent mode={edp_mode or 'unknown'} (not a notched full-height mode)",
    )

# --- 6. Omarchy display-cutouts.json & optional Hyprland alignment ---
cutout_modes: dict[str, int] = {}
cutouts_raw = read_text(cutouts_file)
if cutouts_raw is not None:
    try:
        cdata = json.loads(cutouts_raw)
        for panel in cdata.get("panels", []):
            if str(panel.get("connector", "")).startswith("eDP"):
                w = panel.get("width")
                h = panel.get("height")
                top = panel.get("top")
                if isinstance(w, int) and isinstance(h, int) and isinstance(top, int):
                    cutout_modes[f"{w}x{h}"] = top
    except (ValueError, TypeError, AttributeError):
        cutout_modes = {}

hypr_edp = None
if hypr_available:
    try:
        monitors = json.loads(hypr_json)
        if isinstance(monitors, list):
            for mon in monitors:
                if isinstance(mon, dict) and str(mon.get("name", "")).startswith("eDP-"):
                    hypr_edp = mon
                    break
    except (ValueError, TypeError):
        hypr_edp = None

if has_notch is False:
    emit("PASS", "cutouts_alignment", "non-notched Mac; no display-cutouts floor expected")
elif not cutout_modes:
    emit("WARN", "cutouts_alignment", f"display-cutouts.json missing or unreadable ({cutouts_file})")
else:
    active_mode = None
    hypr_note = "hyprctl=unavailable"
    if hypr_edp is not None:
        hw = hypr_edp.get("width")
        hh = hypr_edp.get("height")
        if isinstance(hw, int) and isinstance(hh, int):
            active_mode = f"{hw}x{hh}"
            res = hypr_edp.get("reserved")
            top_res = res[1] if isinstance(res, list) and len(res) >= 2 else None
            hypr_note = f"hypr={hypr_edp.get('name')} {active_mode} reserved_top={top_res}"
    check_mode = active_mode or edp_mode
    if check_mode in cutout_modes:
        emit(
            "PASS",
            "cutouts_alignment",
            f"mode={check_mode} matched display-cutouts.json (top={cutout_modes[check_mode]}px; {hypr_note})",
        )
    elif check_mode is None:
        emit("WARN", "cutouts_alignment", f"no active eDP mode to compare against {len(cutout_modes)} cutout entries")
    else:
        emit(
            "FAIL",
            "cutouts_alignment",
            f"mode={check_mode} not in display-cutouts.json ({sorted(cutout_modes)}; {hypr_note})",
        )

# --- 7. Kernel boot log ---
if not dmesg_available:
    emit("INFO", "kernel_log", "kernel boot log unavailable")
else:
    notch_matches = re.findall(
        r"Detected display with notch of (\d+) pixel \((shown|hidden)(?: for this boot)?\)",
        dmesg_text,
    )
    unknown_param = "unknown parameter 'show_notch' ignored" in dmesg_text
    if notch_matches:
        px, state = notch_matches[-1]
        if state == "shown" and not unknown_param:
            emit("PASS", "kernel_log", f"dcp detected {px}px notch (shown), zero unknown show_notch warnings")
        elif state == "shown" and unknown_param:
            emit(
                "WARN",
                "kernel_log",
                f"dcp detected {px}px notch (shown), but logged harmless appledrm unknown parameter 'show_notch' ignored",
            )
        elif edp_notch == "shown":
            emit(
                "WARN",
                "kernel_log",
                f"dcp booted with {px}px notch (hidden), switched to shown at runtime (unknown_param={unknown_param})",
            )
        else:
            emit("FAIL", "kernel_log", f"dcp detected {px}px notch ({state}) and runtime notch is not shown")
    elif has_notch is False:
        if unknown_param:
            emit("WARN", "kernel_log", "non-notched Mac logged appledrm unknown parameter 'show_notch' ignored")
        else:
            emit("PASS", "kernel_log", "non-notched Mac; no notch or unknown show_notch warnings")
    elif unknown_param:
        emit("WARN", "kernel_log", "logged appledrm unknown parameter 'show_notch' ignored; no dcp notch line seen in log")
    else:
        emit("INFO", "kernel_log", "no dcp notch message in kernel log")

# --- 8. Installed omarchy-m-test scripts.py readiness ---
def inspect_scripts_py(path: str) -> tuple[bool, bool, bool, str]:
    """Return (has_notch_strip, has_connector_notch, has_aurora_chosen_str, note)."""
    src = read_text(path)
    if src is None:
        return False, False, False, "unreadable"
    try:
        tree = ast.parse(src, filename=path)
    except SyntaxError as exc:
        return False, False, False, f"syntax_error:{exc}"

    funcs = {node.name: node for node in ast.walk(tree) if isinstance(node, ast.FunctionDef)}
    has_notch_strip = "_notch_strip" in funcs
    has_connector_notch = "_connector_notch" in funcs
    has_aurora_chosen = False

    if "_chosen_show_notch" in funcs:
        # Check for aurora,show-notch constant/reference AND NUL-string parsing (not any(value)).
        has_aurora_str = "aurora,show-notch" in src
        fn_src = ast.get_source_segment(src, funcs["_chosen_show_notch"]) or ""
        uses_nul = ("\\x00" in fn_src or 'b"\\0"' in fn_src or "split(" in fn_src)
        has_aurora_chosen = has_aurora_str and uses_nul

    if has_notch_strip and has_connector_notch and has_aurora_chosen:
        return True, True, True, "patched_runtime_and_chosen"
    if has_notch_strip:
        return True, has_connector_notch, has_aurora_chosen, "partial_pr68_missing_runtime_or_string_parse"
    return False, False, False, "unpatched_show_notch_only"


if not scripts_py:
    level = "FAIL" if require_patched else "WARN"
    emit(level, "omarchy_m_test_scripts", "omarchy-m-test scripts.py not found")
else:
    has_ns, has_cn, has_ac, state_note = inspect_scripts_py(scripts_py)
    if has_ns and has_cn and has_ac:
        emit("PASS", "omarchy_m_test_scripts", f"{scripts_py} ({state_note})")
    else:
        level = "FAIL" if require_patched else "WARN"
        emit(
            level,
            "omarchy_m_test_scripts",
            f"{scripts_py} ({state_note}; notch_strip={has_ns} connector_notch={has_cn} aurora_chosen_str={has_ac})",
        )

overall = "FAIL" if fails else "PASS"
print(f"result: {overall} ({fails} fail, {warns} warn)")
sys.exit(1 if fails else 0)
PY
