#!/bin/bash
# Read-only hardware.drivers & T6050 unclaimed Devicetree node audit for
# Omarchy on Apple Silicon Macs (M5 Pro J714s / T6050 and M4 Max J616c / T6041;
# OMS-91, JOURNEY-M5 M5.21).
#
# Never runs sudo, never loads modules, and never writes to disk or sysfs.
#
# Checks:
#   1. Board / SoC identity from device-tree compatible
#   2. Deferred probes (/sys/kernel/debug/devices_deferred, when readable)
#   3. ATC debug-port handoff (/firmware/atc*-handoff, apple,atc-handoff)
#   4. CPU cluster power gate (apple,*-cluster-pwrgate, CONFIG_APPLE_CLUSTER_PWRGATE)
#   5. Root DT cache hierarchy (compatible="cache" vs cpu*/cache/index*)
#   6. Apple N1 Centauri Alpha (pci106b,1902): bound directly, or PCI fn1 owned
#      by apple_centauri_t6050 on sibling fn0 (with MSI IRQs & wlan* check)
#   7. Touch ID Mesa sensor (apple,mesa-fingerprint + apple,sep status; notes
#      omacom/omarchy-maclab#90 overlap and T6050 disabled-SEP nuance)
#   8. Unexpected unclaimed DT nodes (full inventory scan across DT + /sys/devices)
#   9. Installed omarchy-m-test inventory.py T6041/T6050 classification readiness
#
# Usage:
#   bash tools/j714s-drivers-check.sh \
#     [--dt-dir DIR] [--sys-dir DIR] [--deferred-file PATH] \
#     [--config-file PATH] [--kallsyms-file PATH] [--interrupts-file PATH] \
#     [--touchid-on-file PATH] [--modinfo-file PATH] [--inventory-py PATH] \
#     [--require-patched-inventory]
#
# Exit codes:
#   0  all checks passed (warnings allowed)
#   1  one or more checks failed
#   2  usage error or unreadable explicit input file
set -euo pipefail

dt_dir=${DT_DIR:-/sys/firmware/devicetree/base}
sys_dir=${SYS_DIR:-/sys}
deferred_file=${DEFERRED_FILE:-/sys/kernel/debug/devices_deferred}
deferred_explicit=0
[[ -n ${DEFERRED_FILE:-} ]] && deferred_explicit=1
config_file=${CONFIG_FILE:-/proc/config.gz}
config_explicit=0
[[ -n ${CONFIG_FILE:-} ]] && config_explicit=1
kallsyms_file=${KALLSYMS_FILE:-/proc/kallsyms}
kallsyms_explicit=0
[[ -n ${KALLSYMS_FILE:-} ]] && kallsyms_explicit=1
interrupts_file=${INTERRUPTS_FILE:-/proc/interrupts}
interrupts_explicit=0
[[ -n ${INTERRUPTS_FILE:-} ]] && interrupts_explicit=1
touchid_on_file=${TOUCHID_ON_FILE:-/etc/omarchy-mac/touchid-on}
modinfo_file=${MODINFO_FILE:-}
modinfo_explicit=0
[[ -n $modinfo_file ]] && modinfo_explicit=1
inventory_py=${INVENTORY_PY:-}
inventory_explicit=0
[[ -n $inventory_py ]] && inventory_explicit=1
require_patched_inventory=0

modinfo_cmd=${MODINFO_CMD:-modinfo}

usage() {
  cat >&2 <<'EOF'
usage: j714s-drivers-check.sh [--dt-dir DIR] [--sys-dir DIR] [--deferred-file PATH]
         [--config-file PATH] [--kallsyms-file PATH] [--interrupts-file PATH]
         [--touchid-on-file PATH] [--modinfo-file PATH] [--inventory-py PATH]
         [--require-patched-inventory]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --dt-dir)
      (($# >= 2)) || usage
      dt_dir=$2
      shift
      ;;
    --sys-dir)
      (($# >= 2)) || usage
      sys_dir=$2
      shift
      ;;
    --deferred-file)
      (($# >= 2)) || usage
      deferred_file=$2
      deferred_explicit=1
      shift
      ;;
    --config-file)
      (($# >= 2)) || usage
      config_file=$2
      config_explicit=1
      shift
      ;;
    --kallsyms-file)
      (($# >= 2)) || usage
      kallsyms_file=$2
      kallsyms_explicit=1
      shift
      ;;
    --interrupts-file)
      (($# >= 2)) || usage
      interrupts_file=$2
      interrupts_explicit=1
      shift
      ;;
    --touchid-on-file)
      (($# >= 2)) || usage
      touchid_on_file=$2
      shift
      ;;
    --modinfo-file)
      (($# >= 2)) || usage
      modinfo_file=$2
      modinfo_explicit=1
      shift
      ;;
    --inventory-py)
      (($# >= 2)) || usage
      inventory_py=$2
      inventory_explicit=1
      shift
      ;;
    --require-patched-inventory) require_patched_inventory=1 ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
  shift
done

dt_dir=${dt_dir%/}
sys_dir=${sys_dir%/}

check_explicit_readable() {
  local label=$1 flag=$2 path=$3
  if ((flag)); then
    if [[ ! -f $path || ! -r $path ]]; then
      echo "j714s-drivers-check: $label file unreadable ($path)" >&2
      exit 2
    fi
  fi
}

check_explicit_readable "deferred-file" "$deferred_explicit" "$deferred_file"
check_explicit_readable "config-file" "$config_explicit" "$config_file"
check_explicit_readable "kallsyms-file" "$kallsyms_explicit" "$kallsyms_file"
check_explicit_readable "interrupts-file" "$interrupts_explicit" "$interrupts_file"
check_explicit_readable "modinfo-file" "$modinfo_explicit" "$modinfo_file"
check_explicit_readable "inventory-py" "$inventory_explicit" "$inventory_py"

find_inventory_py() {
  local -a home_eng=() home_std=() sys_eng=() sys_std=() found=()
  local cand group
  shopt -s nullglob
  if [[ -n ${HOME:-} ]]; then
    home_eng=("$HOME/.local/share/lab/engine/"*/omarchy-m-test/omarchy_m_test/inventory.py)
    home_std=("$HOME/.local/share/omarchy-m-test/omarchy_m_test/inventory.py")
  fi
  sys_eng=(/home/*/.local/share/lab/engine/*/omarchy-m-test/omarchy_m_test/inventory.py)
  sys_std=(/home/*/.local/share/omarchy-m-test/omarchy_m_test/inventory.py)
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

if [[ -z $inventory_py ]]; then
  inventory_py=$(find_inventory_py || true)
fi

modinfo_text=""
if ((modinfo_explicit)); then
  modinfo_text=$(cat "$modinfo_file")
elif command -v "$modinfo_cmd" >/dev/null 2>&1; then
  modinfo_text=$("$modinfo_cmd" -F parmtype apple-sep 2>/dev/null || true)
fi

python3 - "$dt_dir" "$sys_dir" "$deferred_file" "$config_file" "$kallsyms_file" \
  "$interrupts_file" "$touchid_on_file" "$modinfo_text" "$inventory_py" "$require_patched_inventory" <<'PY'
import gzip
import os
import re
import struct
import sys

(
    dt_dir,
    sys_dir,
    deferred_file,
    config_file,
    kallsyms_file,
    interrupts_file,
    touchid_on_file,
    modinfo_text,
    inventory_py,
    require_patched_raw,
) = sys.argv[1:11]
require_patched = require_patched_raw == "1"

fails = 0
warns = 0


def emit(level: str, name: str, detail: str) -> None:
    global fails, warns
    if level == "FAIL":
        fails += 1
    elif level == "WARN":
        warns += 1
    print(f"{level:<5} {name}: {detail}")


def read_strings(path: str) -> list[str]:
    try:
        raw = open(path, "rb").read()
    except OSError:
        return []
    return [s.decode("utf-8", "replace") for s in raw.split(b"\x00") if s]


def read_status(node_dir: str) -> str:
    vals = read_strings(os.path.join(node_dir, "status"))
    val = (vals[0] if vals else "okay").strip().lower()
    if val in ("okay", "ok"):
        return "okay"
    if val in ("disabled", "reserved"):
        return val
    return "fail" if val.startswith("fail") else "other"


def read_kernel_config(path: str) -> dict[str, str] | None:
    if not os.path.isfile(path) or not os.access(path, os.R_OK):
        return None
    try:
        raw = open(path, "rb").read()
        if raw[:2] == b"\x1f\x8b":
            text = gzip.decompress(raw).decode("utf-8", "replace")
        else:
            text = raw.decode("utf-8", "replace")
    except OSError:
        return None
    opts: dict[str, str] = {}
    for line in text.splitlines():
        if line.startswith("CONFIG_") and "=" in line:
            k, v = line.split("=", 1)
            opts[k] = v.strip()
        elif line.startswith("# CONFIG_") and line.endswith(" is not set"):
            opts[line[2:-len(" is not set")]] = "n"
    return opts


# Walk DT once
dt_nodes: dict[str, tuple[list[str], str, list[str]]] = {}
phandle_to_path: dict[int, str] = {}

if os.path.isdir(dt_dir):
    for root, dirs, files in os.walk(dt_dir):
        rel = root[len(dt_dir):] or "/"
        if "phandle" in files:
            try:
                data = open(os.path.join(root, "phandle"), "rb").read()
                if len(data) == 4:
                    phandle_to_path[struct.unpack(">I", data)[0]] = rel
            except OSError:
                pass
        if "compatible" in files:
            compats = read_strings(os.path.join(root, "compatible"))
            if compats:
                dt_nodes[rel] = (compats, read_status(root), files)

# Walk /sys/devices uevents once
dev_to_node: dict[str, str] = {}
dev_to_driver: dict[str, str] = {}
node_to_devs: dict[str, list[str]] = {}
devices_root = os.path.join(sys_dir, "devices")
if os.path.isdir(devices_root):
    for root, dirs, files in os.walk(devices_root):
        if "uevent" not in files:
            continue
        try:
            text = open(os.path.join(root, "uevent"), "r", encoding="utf-8", errors="replace").read()
        except OSError:
            continue
        of_full = ""
        drv = ""
        for line in text.splitlines():
            if line.startswith("OF_FULLNAME="):
                of_full = line.split("=", 1)[1].strip()
            elif line.startswith("DRIVER="):
                drv = line.split("=", 1)[1].strip()
        if drv:
            dev_to_driver[root] = drv
        if of_full:
            dev_to_node[root] = of_full
            node_to_devs.setdefault(of_full, []).append(root)

# --- 1. Board identity ---
root_compats = dt_nodes.get("/", ([], "okay", []))[0]
if not root_compats:
    emit("FAIL", "board_identity", f"device tree compatible unreadable ({dt_dir}/compatible)")
else:
    emit("PASS", "board_identity", f"compatible={', '.join(root_compats)}")

# --- 2. Deferred probes ---
deferrals_read = False
deferred_devs: dict[str, str] = {}
if os.path.isfile(deferred_file) and os.access(deferred_file, os.R_OK):
    try:
        deferrals_read = True
        for line in open(deferred_file, "r", encoding="utf-8", errors="replace"):
            line = line.rstrip("\n")
            if not line.strip():
                continue
            dev, _, reason = line.partition("\t")
            if dev.strip():
                deferred_devs[dev.strip()] = reason.strip()
    except OSError:
        deferrals_read = False

if not deferrals_read:
    emit("WARN", "devices_deferred", f"unreadable ({deferred_file}; needs root/debugfs)")
elif not deferred_devs:
    emit("PASS", "devices_deferred", "0 deferred devices")
else:
    sample = ", ".join(sorted(deferred_devs)[:5])
    emit("FAIL", "devices_deferred", f"{len(deferred_devs)} deferred ({sample})")

# --- 3. ATC debug-port handoff (apple,atc-handoff) ---
handoff_paths = sorted(p for p, (c, st, _) in dt_nodes.items() if "apple,atc-handoff" in c and st == "okay")
if not handoff_paths:
    emit("PASS", "atc_handoff", "absent on this board")
else:
    details = []
    for hp in handoff_paths:
        full_hp = dt_dir + hp
        dev_count = 0
        disabled_count = 0
        okay_count = 0
        try:
            raw = open(os.path.join(full_hp, "apple,devices"), "rb").read()
            phs = struct.unpack(f">{len(raw) // 4}I", raw[: (len(raw) // 4) * 4])
            dev_count = len(phs)
            for ph in phs:
                target = phandle_to_path.get(ph)
                if target:
                    st = read_status(dt_dir + target)
                    if st == "disabled":
                        disabled_count += 1
                    elif st == "okay":
                        okay_count += 1
        except OSError:
            pass
        details.append(f"{hp}(devices={dev_count} disabled={disabled_count} okay={okay_count})")
    emit("PASS", "atc_handoff", f"bootloader descriptor unbound by design: {'; '.join(details)}")

# --- 4. Cluster power gate (apple,cluster-pwrgate) ---
kconfig = read_kernel_config(config_file)
pwrgate_paths = sorted(
    p for p, (c, st, _) in dt_nodes.items()
    if st == "okay" and ("apple,cluster-pwrgate" in c or any(re.fullmatch(r"apple,t[0-9]{4}-cluster-pwrgate", x) for x in c))
)
if not pwrgate_paths:
    emit("PASS", "cluster_pwrgate", "absent on this board")
else:
    cfg_val = kconfig.get("CONFIG_APPLE_CLUSTER_PWRGATE", "n") if kconfig is not None else "unknown"
    kallsyms_state = "unreadable"
    if os.path.isfile(kallsyms_file) and os.access(kallsyms_file, os.R_OK):
        try:
            ks_text = open(kallsyms_file, "r", encoding="utf-8", errors="replace").read()
            kallsyms_state = "present" if "apple_cluster_pwrgate_init" in ks_text else "absent"
        except OSError:
            kallsyms_state = "unreadable"
    if cfg_val == "y" and kallsyms_state != "absent":
        emit(
            "PASS",
            "cluster_pwrgate",
            f"early_initcall unbound by design (nodes={len(pwrgate_paths)} CONFIG_APPLE_CLUSTER_PWRGATE=y kallsyms={kallsyms_state})",
        )
    elif cfg_val == "unknown" and kallsyms_state == "present":
        emit(
            "PASS",
            "cluster_pwrgate",
            f"early_initcall unbound by design (nodes={len(pwrgate_paths)} CONFIG_APPLE_CLUSTER_PWRGATE=unknown kallsyms=present)",
        )
    else:
        emit(
            "FAIL",
            "cluster_pwrgate",
            f"cluster-pwrgate DT node present (nodes={len(pwrgate_paths)}) but driver missing/disabled "
            f"(CONFIG_APPLE_CLUSTER_PWRGATE={cfg_val} kallsyms={kallsyms_state})",
        )

# --- 5. Root DT cache nodes (compatible="cache") ---
cache_paths = sorted(
    p for p, (c, st, _) in dt_nodes.items()
    if st == "okay" and "cache" in c and not p.startswith("/cpus/")
)
if not cache_paths:
    emit("PASS", "dt_cache_nodes", "no root DT cache nodes")
else:
    cpu_dir = os.path.join(sys_dir, "devices", "system", "cpu")
    l2_l3_seen = set()
    if os.path.isdir(cpu_dir):
        for entry in os.listdir(cpu_dir):
            if not re.fullmatch(r"cpu[0-9]+", entry):
                continue
            cdir = os.path.join(cpu_dir, entry, "cache")
            if not os.path.isdir(cdir):
                continue
            for idx in os.listdir(cdir):
                if not idx.startswith("index"):
                    continue
                try:
                    lvl = open(os.path.join(cdir, idx, "level")).read().strip()
                    if lvl in ("2", "3"):
                        l2_l3_seen.add(f"L{lvl}")
                except OSError:
                    pass
    if l2_l3_seen:
        emit(
            "PASS",
            "dt_cache_nodes",
            f"{len(cache_paths)} DT cache descriptors consumed by cacheinfo ({','.join(sorted(l2_l3_seen))})",
        )
    else:
        emit(
            "WARN",
            "dt_cache_nodes",
            f"{len(cache_paths)} DT cache descriptors found, but no L2/L3 cacheinfo entries under {cpu_dir}",
        )

# --- 6. Apple N1 Centauri Alpha (pci106b,1902) ---
PCI_FN1 = re.compile(r"^(.*/([0-9a-fA-F]{4,8}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}))\.1$")
alpha_paths = sorted(p for p, (c, st, _) in dt_nodes.items() if st == "okay" and "pci106b,1902" in c)
if not alpha_paths:
    emit("PASS", "centauri_alpha", "absent on this board")
else:
    irq_text = ""
    if os.path.isfile(interrupts_file) and os.access(interrupts_file, os.R_OK):
        try:
            irq_text = open(interrupts_file, "r", encoding="utf-8", errors="replace").read()
        except OSError:
            irq_text = ""

    net_dir = os.path.join(sys_dir, "class", "net")
    net_by_dev: dict[str, list[str]] = {}
    if os.path.isdir(net_dir):
        for iface in sorted(os.listdir(net_dir)):
            dev_link = os.path.join(net_dir, iface, "device")
            if os.path.exists(dev_link):
                net_by_dev.setdefault(os.path.realpath(dev_link), []).append(iface)

    alpha_ok = True
    alpha_notes = []
    for ap in alpha_paths:
        devs = node_to_devs.get(ap, [])
        if not devs:
            alpha_notes.append(f"{ap}(no_sysfs_device)")
            continue
        for d in devs:
            drv = dev_to_driver.get(d, "")
            dev_name = os.path.basename(d)
            if drv:
                alpha_notes.append(f"{dev_name}(bound={drv})")
                continue
            if dev_name in deferred_devs:
                alpha_ok = False
                alpha_notes.append(f"{dev_name}(deferred={deferred_devs[dev_name] or 'probe_deferred'})")
                continue
            m = PCI_FN1.match(d)
            if m and dev_to_driver.get(f"{m.group(1)}.0") == "apple_centauri_t6050":
                fn0 = f"{m.group(1)}.0"
                fn1_addr = f"{m.group(2)}.1"
                msi_count = sum(
                    1 for line in irq_text.splitlines()
                    if f"PCI-MSI-{fn1_addr}" in line and "centauri_t6050" in line
                )
                wlans = net_by_dev.get(os.path.realpath(fn0), [])
                wlan_str = ",".join(wlans) if wlans else "none"
                alpha_notes.append(
                    f"{dev_name}(owned_by_sibling_fn0=apple_centauri_t6050 msi_irqs={msi_count} net={wlan_str})"
                )
            else:
                fn0_drv = dev_to_driver.get(f"{m.group(1)}.0", "unbound") if m else "n/a"
                alpha_ok = False
                alpha_notes.append(f"{dev_name}(unbound sibling_fn0_driver={fn0_drv})")
    if alpha_ok:
        emit("PASS", "centauri_alpha", "; ".join(alpha_notes))
    else:
        emit("FAIL", "centauri_alpha", "; ".join(alpha_notes))

# --- 7. Touch ID Mesa sensor (apple,mesa-fingerprint; out of scope, #90 overlap) ---
mesa_paths = sorted(p for p, (c, st, _) in dt_nodes.items() if st == "okay" and "apple,mesa-fingerprint" in c)
sep_statuses = sorted(
    f"{p}={st}" for p, (c, st, _) in dt_nodes.items()
    if "apple,sep" in c or any(re.fullmatch(r"apple,t[0-9]{4}-sep", x) for x in c)
)
if not mesa_paths:
    emit("PASS", "mesa_fingerprint", "absent on this board")
else:
    mesa_bound = any(
        dev_to_driver.get(d)
        for mp in mesa_paths
        for d in node_to_devs.get(mp, [])
    )
    if mesa_bound:
        emit("PASS", "mesa_fingerprint", "bound")
    else:
        sep_mod_loaded = os.path.exists(os.path.join(sys_dir, "module", "apple_sep"))
        touchid_enabled = os.path.exists(touchid_on_file)
        has_spi_param = "sensor_spi_mode:uint" in modinfo_text.splitlines()
        sep_summary = ",".join(sep_statuses) if sep_statuses else "none"
        sep_disabled_only = bool(sep_statuses) and all(s.endswith("=disabled") for s in sep_statuses)
        nuance = " note=maclab_90_needs_disabled_sep_support" if sep_disabled_only else ""
        emit(
            "WARN",
            "mesa_fingerprint",
            f"out_of_scope_oms91 unbound (tracked by omacom/omarchy-maclab#90; sep={sep_summary} "
            f"touchid_on={'yes' if touchid_enabled else 'no'} apple_sep_loaded={'yes' if sep_mod_loaded else 'no'} "
            f"sensor_spi_mode={'yes' if has_spi_param else 'no'}{nuance})",
        )

# --- 8. Unexpected unclaimed DT nodes (full inventory scan) ---
SKIPPED_SUBTREES = ("/cpus", "/chosen", "/reserved-memory")
CONTAINERS = frozenset({"simple-bus", "simple-mfd", "simple-pm-bus", "syscon"})
UNBOUND_BY_DESIGN = frozenset({
    "apple,atc-handoff",
    "apple,cluster-cpufreq",
    "apple,cluster-pwrgate",
    "arm,armv8-timer",
    "cache",
    "operating-points-v2-apple-dram",
    "u-boot,sysinfo-smbios",
})
UNBOUND_BY_DESIGN_PATTERN = re.compile(r"apple,t[0-9]{4}-(cluster-cpufreq|cluster-pwrgate|display-power)")
AUTO_MANAGED_PMGR = frozenset({"apple,t8103-pmgr-pwrstate", "apple,pmgr-pwrstate"})

unexpected: dict[str, int] = {}
total_nodes = 0
bound_count = 0
by_design_count = 0
for path, (compats, st, files) in dt_nodes.items():
    if path == "/" or any(path == s or path.startswith(s + "/") for s in SKIPPED_SUBTREES):
        continue
    total_nodes += 1
    if st != "okay":
        continue
    devs = node_to_devs.get(path, [])
    if not devs:
        continue
    if any(d in dev_to_driver for d in devs):
        bound_count += 1
        continue
    if CONTAINERS.intersection(compats):
        continue
    if "apple,mesa-fingerprint" in compats:
        continue
    is_deferred = any(os.path.basename(d) in deferred_devs for d in devs)
    if not is_deferred and kconfig is not None and "apple,sep" in compats and kconfig.get("CONFIG_APPLE_SEP") == "m":
        continue
    if UNBOUND_BY_DESIGN.intersection(compats) or any(UNBOUND_BY_DESIGN_PATTERN.fullmatch(c) for c in compats):
        by_design_count += 1
        continue
    if not is_deferred and "pci106b,1902" in compats:
        if all((m := PCI_FN1.match(d)) is not None and dev_to_driver.get(f"{m.group(1)}.0") == "apple_centauri_t6050" for d in devs):
            by_design_count += 1
            continue
    if not is_deferred and deferrals_read and AUTO_MANAGED_PMGR.intersection(compats):
        if "apple,auto-managed" in files and "apple,always-on" not in files:
            by_design_count += 1
            continue
    unexpected[compats[0]] = unexpected.get(compats[0], 0) + 1

if not unexpected:
    emit(
        "PASS",
        "other_unclaimed",
        f"0 unexpected unclaimed DT nodes (total={total_nodes} bound={bound_count} by_design={by_design_count})",
    )
else:
    listing = ", ".join(f"{k}({v})" for k, v in sorted(unexpected.items()))
    emit("FAIL", "other_unclaimed", f"{sum(unexpected.values())} unexpected unclaimed: {listing}")

# --- 9. Installed omarchy-m-test inventory.py readiness ---
gap_level = "FAIL" if require_patched else "WARN"
if not inventory_py or not os.path.isfile(inventory_py) or not os.access(inventory_py, os.R_OK):
    emit(gap_level, "omarchy_m_test_inventory", "not_installed")
else:
    inv_text = open(inventory_py, "r", encoding="utf-8", errors="replace").read()
    has_atc = '"apple,atc-handoff"' in inv_text or "'apple,atc-handoff'" in inv_text
    has_74 = (
        ('"apple,cluster-pwrgate"' in inv_text or "'apple,cluster-pwrgate'" in inv_text)
        and ('"cache"' in inv_text or "'cache'" in inv_text)
    )
    has_centauri = "apple_centauri_t6050" in inv_text and "pci106b,1902" in inv_text
    missing = []
    if not has_74:
        missing.append("cluster_pwrgate_cache(#74)")
    if not has_atc:
        missing.append("apple_atc_handoff")
    if not has_centauri:
        missing.append("pci106b_1902_sibling_t6050")
    if not missing:
        emit("PASS", "omarchy_m_test_inventory", f"patched ({inventory_py})")
    else:
        emit(
            gap_level,
            "omarchy_m_test_inventory",
            f"unpatched ({inventory_py}; missing={','.join(missing)})",
        )

if fails == 0:
    print(f"result: PASS ({fails} fail, {warns} warn)")
    sys.exit(0)
else:
    print(f"result: FAIL ({fails} fail, {warns} warn)")
    sys.exit(1)
PY
