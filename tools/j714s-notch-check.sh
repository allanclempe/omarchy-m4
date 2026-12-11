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
#   3. Stale modprobe.d show_notch=1 options across kmod's search path
#      (/lib, /usr/lib, /usr/local/lib, /run, /etc; omacom/omarchy-mac-pkgs#283)
#   4. Bootloader /chosen/{aurora,asahi},show-notch (exact kernel string rules)
#   5. Live DRM eDP connector discovery across all cards (two-card M5 card2-eDP-1,
#      M5 Max eDP-2, notch sysfs 'shown'/'hidden', preferred mode)
#   6. Omarchy display-cutouts.json & optional Hyprland eDP geometry alignment
#   7. Kernel boot log (Detected display with notch / unknown parameter warning)
#   8. Installed omarchy-m-test scripts.py + sibling checks.py readiness
#
# Usage:
#   bash tools/j714s-notch-check.sh \
#     [--dt-dir DIR] [--sys-dir DIR] \
#     [--etc-modprobe-dir DIR] [--run-modprobe-dir DIR] \
#     [--local-modprobe-dir DIR] [--usr-modprobe-dir DIR] \
#     [--lib-modprobe-dir DIR] [--cutouts-file PATH] [--modinfo-file PATH] \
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
etc_modprobe_dir=${ETC_MODPROBE_DIR:-}
etc_modprobe_explicit=0
run_modprobe_dir=${RUN_MODPROBE_DIR:-}
run_modprobe_explicit=0
local_modprobe_dir=${LOCAL_MODPROBE_DIR:-}
local_modprobe_explicit=0
usr_modprobe_dir=${USR_MODPROBE_DIR:-}
usr_modprobe_explicit=0
lib_modprobe_dir=${LIB_MODPROBE_DIR:-}
lib_modprobe_explicit=0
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
         [--etc-modprobe-dir DIR] [--run-modprobe-dir DIR]
         [--local-modprobe-dir DIR] [--usr-modprobe-dir DIR]
         [--lib-modprobe-dir DIR] [--cutouts-file PATH] [--modinfo-file PATH]
         [--dmesg-file PATH] [--hypr-monitors-file PATH] [--scripts-py PATH]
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
    --run-modprobe-dir)
      (($# >= 2)) || usage
      run_modprobe_dir=$2
      run_modprobe_explicit=1
      shift
      ;;
    --local-modprobe-dir)
      (($# >= 2)) || usage
      local_modprobe_dir=$2
      local_modprobe_explicit=1
      shift
      ;;
    --usr-modprobe-dir)
      (($# >= 2)) || usage
      usr_modprobe_dir=$2
      usr_modprobe_explicit=1
      shift
      ;;
    --lib-modprobe-dir)
      (($# >= 2)) || usage
      lib_modprobe_dir=$2
      lib_modprobe_explicit=1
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
check_explicit_dir "run-modprobe-dir" "$run_modprobe_explicit" "$run_modprobe_dir"
check_explicit_dir "local-modprobe-dir" "$local_modprobe_explicit" "$local_modprobe_dir"
check_explicit_dir "usr-modprobe-dir" "$usr_modprobe_explicit" "$usr_modprobe_dir"
check_explicit_dir "lib-modprobe-dir" "$lib_modprobe_explicit" "$lib_modprobe_dir"
check_explicit_readable "cutouts-file" "$cutouts_explicit" "$cutouts_file"
check_explicit_readable "modinfo-file" "$modinfo_explicit" "$modinfo_file"
check_explicit_readable "dmesg-file" "$dmesg_explicit" "$dmesg_file"
check_explicit_readable "hypr-monitors-file" "$hypr_monitors_explicit" "$hypr_monitors_file"
check_explicit_readable "scripts-py" "$scripts_explicit" "$scripts_py"

# Populate default kmod search dirs only when no modprobe dir was overridden
# (keeps hermetic fixtures isolated from the host's /run or /usr/local/lib).
any_modprobe_override=0
if (( etc_modprobe_explicit || run_modprobe_explicit || local_modprobe_explicit || usr_modprobe_explicit || lib_modprobe_explicit )) || \
   [[ -n $etc_modprobe_dir || -n $run_modprobe_dir || -n $local_modprobe_dir || -n $usr_modprobe_dir || -n $lib_modprobe_dir ]]; then
  any_modprobe_override=1
fi
if (( ! any_modprobe_override )); then
  lib_modprobe_dir=/lib/modprobe.d
  usr_modprobe_dir=/usr/lib/modprobe.d
  local_modprobe_dir=/usr/local/lib/modprobe.d
  run_modprobe_dir=/run/modprobe.d
  etc_modprobe_dir=/etc/modprobe.d
fi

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

python3 - \
  "$dt_dir" "$sys_dir" \
  "$lib_modprobe_dir" "$usr_modprobe_dir" "$local_modprobe_dir" "$run_modprobe_dir" "$etc_modprobe_dir" \
  "$cutouts_file" \
  "$modinfo_file" "$modinfo_cmd" \
  "$dmesg_file" "$journalctl_cmd" "$dmesg_cmd" \
  "$hypr_monitors_file" "$hyprctl_cmd" \
  "$scripts_py" "$require_patched_test" <<'PY'
import ast
import json
import os
import re
import shutil
import struct
import subprocess
import sys

(
    dt_dir_raw,
    sys_dir_raw,
    lib_modprobe_raw,
    usr_modprobe_raw,
    local_modprobe_raw,
    run_modprobe_raw,
    etc_modprobe_raw,
    cutouts_file,
    modinfo_file,
    modinfo_cmd,
    dmesg_file,
    journalctl_cmd,
    dmesg_cmd,
    hypr_monitors_file,
    hyprctl_cmd,
    scripts_py,
    require_patched_raw,
) = sys.argv[1:18]

dt_dir = os.path.normpath(dt_dir_raw)
sys_dir = os.path.normpath(sys_dir_raw)
require_patched = require_patched_raw == "1"

# Synced to omacom/omarchy-maclab@37c284576dc7 catalogue/catalogue.json (59 boards).
KNOWN_NOTCH_BOARDS = {
    "j314c", "j314s", "j316c", "j316s",
    "j413", "j414c", "j414s", "j415", "j416c", "j416s",
    "j504", "j514c", "j514m", "j514s", "j516c", "j516m", "j516s",
    "j604", "j613", "j614c", "j614s", "j615", "j616c", "j616s",
    "j704", "j713", "j714c", "j714s", "j715", "j716c", "j716s",
    "j813", "j815",
}
KNOWN_NO_NOTCH_BOARDS = {
    "j180d", "j274", "j293", "j313", "j375c", "j375d",
    "j433", "j434", "j456", "j457", "j473", "j474s", "j475c", "j475d", "j493",
    "j575c", "j575d", "j623", "j624", "j700", "j773g", "j773s", "j775c", "j775d",
    "j873g", "j873s",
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


def run_cmd(argv: list[str], timeout: int = 15) -> str | None:
    if not argv or not argv[0] or shutil.which(argv[0]) is None:
        return None
    try:
        proc = subprocess.run(
            argv,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=timeout,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if proc.returncode != 0:
        return None
    return proc.stdout.decode("utf-8", "replace")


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


# --- Pre-scan DRM eDP connectors (used both for unlisted-desktop fallback and drm_edp_connector) ---
drm_dir = os.path.join(sys_dir, "class", "drm")
edp_names: list[str] = []
if os.path.isdir(drm_dir):
    try:
        edp_names = sorted(name for name in os.listdir(drm_dir) if "-eDP-" in name)
    except OSError:
        edp_names = []

edp_entries: list[tuple[str, str, str, str | None, str | None]] = []
for name in edp_names:
    cdir = os.path.join(drm_dir, name)
    st = (read_text(os.path.join(cdir, "status")) or "").strip() or "unknown"
    en = (read_text(os.path.join(cdir, "enabled")) or "").strip() or "unknown"
    nt = read_text(os.path.join(cdir, "notch"))
    nt_val = nt.strip() if nt is not None and nt.strip() else None
    modes_raw = (read_text(os.path.join(cdir, "modes")) or "").split()
    first_mode = modes_raw[0] if modes_raw and MODE_RE.match(modes_raw[0]) else None
    edp_entries.append((name, st, en, nt_val, first_mode))

connected_edp = [entry for entry in edp_entries if entry[1] == "connected"]
edp_candidates = connected_edp if connected_edp else edp_entries
selected_edp = (
    next((e for e in edp_candidates if e[3] is not None), None)
    or next((e for e in edp_candidates if e[4] is not None), None)
    or (edp_candidates[0] if edp_candidates else None)
)
edp_connector, edp_status, edp_enabled, edp_notch, edp_mode = (
    selected_edp if selected_edp is not None else (None, None, None, None, None)
)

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
elif (dcp_notch_height is None or dcp_notch_height == 0) and not edp_names:
    has_notch = False
else:
    has_notch = None

if not compat:
    emit("FAIL", "board_identity", f"unreadable compatible under {dt_dir}")
else:
    nh_desc = f"{dcp_notch_height}px ({dcp_node_rel})" if dcp_notch_height is not None else "absent"
    notch_desc = "yes" if has_notch is True else "no" if has_notch is False else "unknown"
    emit("PASS", "board_identity", f"board={board} soc={soc} has_notch={notch_desc} dt_notch_height={nh_desc}")

# --- 2. appledrm notch interface (legacy show_notch param vs Linux 7.3+) ---
if modinfo_file:
    modinfo_text = read_text(modinfo_file)
else:
    modinfo_text = run_cmd([modinfo_cmd, "-F", "parm", "appledrm"])

param_path = os.path.join(sys_dir, "module", "appledrm", "parameters", "show_notch")
param_val = read_text(param_path)
modinfo_has_show_notch = None
if modinfo_text is not None:
    modinfo_has_show_notch = any(
        line.split(":", 1)[0].strip() == "show_notch"
        for line in modinfo_text.splitlines()
        if line.strip()
    )

legacy_param_mode = param_val is not None
legacy_param_shown = legacy_param_mode and param_val.strip() == "Y"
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

# --- 3. modprobe.d show_notch option check (full kmod precedence, /dev/null masking) ---
# When two entries resolve to the same real directory (e.g. /lib -> /usr/lib on Arch),
# keep the later (canonical / higher-precedence) path so output shows /usr/lib/modprobe.d.
modprobe_dirs_by_real: dict[str, str] = {}
modprobe_real_order: list[str] = []
for raw_dir in (lib_modprobe_raw, usr_modprobe_raw, local_modprobe_raw, run_modprobe_raw, etc_modprobe_raw):
    if not raw_dir:
        continue
    norm = os.path.normpath(raw_dir)
    if not os.path.isdir(norm):
        continue
    real = os.path.realpath(norm)
    if real not in modprobe_dirs_by_real:
        modprobe_real_order.append(real)
    modprobe_dirs_by_real[real] = norm
modprobe_dirs_ordered = [modprobe_dirs_by_real[r] for r in modprobe_real_order]

effective_files: dict[str, str] = {}
for base_dir in modprobe_dirs_ordered:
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

# --- 4. Bootloader /chosen/{aurora,asahi},show-notch ---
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
    elif legacy_param_shown:
        emit(
            "WARN",
            "chosen_show_notch",
            f"{chosen_prop}={chosen_val!r} at boot, overridden by legacy appledrm show_notch=Y",
        )
    else:
        emit(
            "FAIL",
            "chosen_show_notch",
            f"{chosen_prop}={chosen_val!r} hides notch at boot and runtime connector notch is {edp_notch or 'absent'}",
        )
else:
    detail = f"aurora={aurora_state} asahi={asahi_state}"
    if edp_notch == "shown" or legacy_param_shown:
        emit("WARN", "chosen_show_notch", f"no valid /chosen show-notch string ({detail}); runtime/param active")
    elif edp_mode in NOTCH_PANEL_MODES:
        emit("WARN", "chosen_show_notch", f"no valid /chosen show-notch string ({detail}); panel mode is {edp_mode}")
    else:
        emit("FAIL", "chosen_show_notch", f"no valid /chosen show-notch string ({detail}) and notch not shown")

# --- 5. Live DRM eDP connector verdict ---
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

if hypr_monitors_file:
    hypr_json = read_text(hypr_monitors_file)
elif os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"):
    hypr_json = run_cmd([hyprctl_cmd, "monitors", "-j"])
else:
    hypr_json = None

hypr_edp = None
if hypr_json:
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

# --- 7. Kernel boot log (read directly in Python to avoid MAX_ARG_STRLEN E2BIG) ---
if dmesg_file:
    dmesg_text = read_text(dmesg_file)
else:
    dmesg_text = run_cmd([journalctl_cmd, "-b", "-k", "--no-pager"], timeout=20)
    if not dmesg_text:
        dmesg_text = run_cmd([dmesg_cmd], timeout=20)

if dmesg_text is None:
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


# --- 8. Installed omarchy-m-test scripts.py + sibling checks.py readiness ---
def _node_has_str_constant(tree: ast.AST, predicate) -> bool:
    for node in ast.walk(tree):
        if isinstance(node, ast.Constant) and isinstance(node.value, str) and predicate(node.value):
            return True
    return False


def _node_has_bytes_constant(tree: ast.AST, needle: bytes) -> bool:
    for node in ast.walk(tree):
        if isinstance(node, ast.Constant) and isinstance(node.value, bytes) and needle in node.value:
            return True
    return False


def _fn_uses_bare_any_on_name(fn: ast.FunctionDef) -> bool:
    """Detect #68's `any(value)` bug on raw bytes (not GeneratorExp like `any(s == 'FAIL' for ...)`)."""
    for node in ast.walk(fn):
        if (
            isinstance(node, ast.Call)
            and isinstance(node.func, ast.Name)
            and node.func.id == "any"
            and len(node.args) == 1
            and isinstance(node.args[0], ast.Name)
        ):
            return True
    return False


def _inspect_sibling_checks_py(scripts_path: str) -> tuple[bool, str]:
    """When checks.py sits beside scripts.py, verify display_check forwards the board's 'notch' fact."""
    if os.path.basename(scripts_path) != "scripts.py":
        return True, "standalone"
    checks_path = os.path.join(os.path.dirname(scripts_path), "checks.py")
    if not os.path.isfile(checks_path):
        return True, "no_sibling_checks_py"
    src = read_text(checks_path)
    if src is None:
        return False, "checks_py_unreadable"
    try:
        tree = ast.parse(src, filename=checks_path)
    except SyntaxError as exc:
        return False, f"checks_py_syntax_error:{exc}"
    for node in ast.walk(tree):
        if isinstance(node, ast.FunctionDef) and node.name == "display_check":
            passes_notch = _node_has_str_constant(node, lambda s: s == "notch") or any(
                isinstance(n, ast.Attribute) and n.attr == "hardware_fact"
                for n in ast.walk(node)
            )
            if passes_notch:
                return True, "checks_py_passes_notch"
            return False, "checks_py_missing_notch_fact"
    return False, "checks_py_missing_display_check"


def inspect_scripts_py(path: str) -> tuple[bool, str]:
    """Name-independent AST check for Linux 7.3+ runtime notch + /chosen string parsing + sibling checks.py."""
    src = read_text(path)
    if src is None:
        return False, "unreadable"
    try:
        tree = ast.parse(src, filename=path)
    except SyntaxError as exc:
        return False, f"syntax_error:{exc}"

    funcs = [node for node in ast.walk(tree) if isinstance(node, ast.FunctionDef)]
    display_fn = next((f for f in funcs if f.name == "display_check"), None)
    accepts_notch_arg = (
        display_fn is not None
        and (len(display_fn.args.args) + len(display_fn.args.kwonlyargs)) >= 3
    )
    has_show_notch_fallback = _node_has_str_constant(tree, lambda s: "show_notch" in s)
    has_connector_notch = _node_has_str_constant(tree, lambda s: s == "/notch" or s.endswith("/notch"))
    has_aurora_chosen = _node_has_str_constant(tree, lambda s: "aurora,show-notch" in s)
    has_nul_parse = _node_has_bytes_constant(tree, b"\x00")
    chosen_uses_bare_any = any(
        _fn_uses_bare_any_on_name(fn)
        for fn in funcs
        if _node_has_str_constant(fn, lambda s: "show-notch" in s)
        or any(
            isinstance(n, ast.Name) and "CHOSEN" in n.id.upper()
            for n in ast.walk(fn)
        )
    )

    if not (accepts_notch_arg or has_show_notch_fallback):
        return False, "unpatched_show_notch_only"

    if not (accepts_notch_arg and has_connector_notch and has_aurora_chosen and has_nul_parse and not chosen_uses_bare_any):
        return (
            False,
            f"partial_pr68_missing_runtime_or_string_parse("
            f"display_arg={accepts_notch_arg} connector_notch={has_connector_notch} "
            f"aurora_chosen={has_aurora_chosen} nul_parse={has_nul_parse} bare_any={chosen_uses_bare_any})",
        )

    checks_ok, checks_note = _inspect_sibling_checks_py(path)
    if not checks_ok:
        return False, checks_note
    return True, f"patched_runtime_and_chosen({checks_note})"


if not scripts_py:
    level = "FAIL" if require_patched else "WARN"
    emit(level, "omarchy_m_test_scripts", "omarchy-m-test scripts.py not found")
else:
    ok, state_note = inspect_scripts_py(scripts_py)
    if ok:
        emit("PASS", "omarchy_m_test_scripts", f"{scripts_py} ({state_note})")
    else:
        level = "FAIL" if require_patched else "WARN"
        emit(level, "omarchy_m_test_scripts", f"{scripts_py} ({state_note})")

overall = "FAIL" if fails else "PASS"
print(f"result: {overall} ({fails} fail, {warns} warn)")
sys.exit(1 if fails else 0)
PY
