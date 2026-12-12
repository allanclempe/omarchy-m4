#!/bin/bash
# Read-only network.wifi-first-join & Apple N1 (apple_centauri_t6050) readiness
# audit for Omarchy on Apple Silicon Macs (M5 Pro J714s / T6050 and M1-M5 Macs;
# OMS-93, JOURNEY-M5 M5.23).
#
# Never runs sudo, never unloads or loads modules, never touches network state,
# and never reads or prints Wi-Fi SSIDs, BSSIDs, MAC addresses, or IP addresses.
#
# Checks:
#   1. Board / SoC identity from device-tree
#   2. Wi-Fi interface & driver (apple_centauri_t6050, apple_centauri, brcmfmac)
#   3. Kernel module initstate, holders (btcentauri_t6050), and sibling BT PCI fn2
#   4. Root-port device-tree warm-reset properties (apple,function-warm-reset +
#      apple,warm-reset-writes, matching centauri_t6050_warm_reset_described)
#   5. Kernel #3955 warm-reset-on-reload support in apple_centauri_t6050 module
#      ("N1 not in its ROM", plain or .zst/.xz/.gz)
#   6. Associated band (>= 5 GHz for wifi-first-join, frequency MHz only) and
#      iwd BandModifier6GHz=0.0 status (omacom/omarchy-mac-pkgs#101)
#   7. Installed omarchy-m-test changes.py + sibling network.py AST readiness
#
# Usage:
#   bash tools/j714s-wifi-check.sh \
#     [--dt-dir DIR] [--sys-dir DIR] [--module-file PATH] \
#     [--iwd-etc-file PATH] [--iwd-run-file PATH] [--iwd-usr-file PATH] \
#     [--iw-link-file PATH] [--changes-py PATH] \
#     [--require-reload-ready] [--require-patched-test]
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
iwd_etc_file=${IWD_ETC_FILE:-/etc/iwd/main.conf}
iwd_etc_explicit=0
iwd_run_file=${IWD_RUN_FILE:-/run/omarchy-mac/iwd/main.conf}
iwd_run_explicit=0
iwd_usr_file=${IWD_USR_FILE:-/usr/lib/omarchy-mac/iwd/main.conf}
iwd_usr_explicit=0
iw_link_file=${IW_LINK_FILE:-}
iw_link_explicit=0
changes_py=${CHANGES_PY:-}
changes_explicit=0
require_reload_ready=0
require_patched_test=0

modinfo_cmd=${MODINFO_CMD:-modinfo}
iw_cmd=${IW_CMD:-iw}

usage() {
  cat >&2 <<'EOF'
usage: j714s-wifi-check.sh [--dt-dir DIR] [--sys-dir DIR]
         [--module-file PATH] [--iwd-etc-file PATH] [--iwd-run-file PATH]
         [--iwd-usr-file PATH] [--iw-link-file PATH] [--changes-py PATH]
         [--require-reload-ready] [--require-patched-test]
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
    --iwd-etc-file)
      (($# >= 2)) || usage
      iwd_etc_file=$2
      iwd_etc_explicit=1
      shift
      ;;
    --iwd-run-file)
      (($# >= 2)) || usage
      iwd_run_file=$2
      iwd_run_explicit=1
      shift
      ;;
    --iwd-usr-file)
      (($# >= 2)) || usage
      iwd_usr_file=$2
      iwd_usr_explicit=1
      shift
      ;;
    --iw-link-file)
      (($# >= 2)) || usage
      iw_link_file=$2
      iw_link_explicit=1
      shift
      ;;
    --changes-py)
      (($# >= 2)) || usage
      changes_py=$2
      changes_explicit=1
      shift
      ;;
    --require-reload-ready)
      require_reload_ready=1
      ;;
    --require-patched-test)
      require_patched_test=1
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

if ((dt_explicit)) && [[ ! -d $dt_dir ]]; then
  echo "error: --dt-dir is not a readable directory: $dt_dir" >&2
  exit 2
fi
if ((sys_explicit)) && [[ ! -d $sys_dir ]]; then
  echo "error: --sys-dir is not a readable directory: $sys_dir" >&2
  exit 2
fi
if ((module_explicit)) && [[ ! -r $module_file ]]; then
  echo "error: --module-file is not readable: $module_file" >&2
  exit 2
fi
if ((iwd_etc_explicit)) && [[ ! -r $iwd_etc_file ]]; then
  echo "error: --iwd-etc-file is not readable: $iwd_etc_file" >&2
  exit 2
fi
if ((iwd_run_explicit)) && [[ ! -r $iwd_run_file ]]; then
  echo "error: --iwd-run-file is not readable: $iwd_run_file" >&2
  exit 2
fi
if ((iwd_usr_explicit)) && [[ ! -r $iwd_usr_file ]]; then
  echo "error: --iwd-usr-file is not readable: $iwd_usr_file" >&2
  exit 2
fi
if ((iw_link_explicit)) && [[ ! -r $iw_link_file ]]; then
  echo "error: --iw-link-file is not readable: $iw_link_file" >&2
  exit 2
fi
if ((changes_explicit)) && [[ ! -r $changes_py ]]; then
  echo "error: --changes-py is not readable: $changes_py" >&2
  exit 2
fi

passes=0
warns=0
fails=0

report() {
  local name=$1 status=$2 detail=$3
  printf '%-22s %s (%s)\n' "${name}:" "$status" "$detail"
  case $status in
    PASS) passes=$((passes + 1)) ;;
    WARN) warns=$((warns + 1)) ;;
    FAIL) fails=$((fails + 1)) ;;
  esac
}

# 1. Board / SoC identity
board="unknown"
soc="unknown"
if [[ -r "$dt_dir/compatible" ]]; then
  compat=$(tr '\0' '\n' <"$dt_dir/compatible")
  board=$(awk 'NR==1 { print; exit }' <<<"$compat")
  soc=$(awk 'NR==2 { print; exit }' <<<"$compat")
  report "dt_board" "PASS" "board=${board:-unknown} soc=${soc:-unknown}"
else
  report "dt_board" "WARN" "device-tree compatible not readable at $dt_dir/compatible"
fi

# 2. Wi-Fi interface & driver discovery
wifi_iface=""
wifi_driver=""
wifi_pci_id=""
wifi_operstate="unknown"
net_dir="$sys_dir/class/net"
if [[ -d $net_dir ]]; then
  while IFS= read -r name; do
    [[ -n $name ]] || continue
    [[ -d "$net_dir/$name/wireless" ]] || continue
    drv=""
    pci_id=""
    if [[ -r "$net_dir/$name/device/uevent" ]]; then
      drv=$(awk -F= '$1 == "DRIVER" { print $2; exit }' "$net_dir/$name/device/uevent")
      pci_id=$(awk -F= '$1 == "PCI_ID" { print $2; exit }' "$net_dir/$name/device/uevent")
    fi
    op="unknown"
    if [[ -r "$net_dir/$name/operstate" ]]; then
      op=$(tr -d ' \t\r\n' <"$net_dir/$name/operstate")
    fi
    if [[ $drv == "apple_centauri_t6050" || $drv == "brcmfmac" ]]; then
      wifi_iface=$name
      wifi_driver=$drv
      wifi_pci_id=$pci_id
      wifi_operstate=$op
      break
    fi
    if [[ -z $wifi_iface ]]; then
      wifi_iface=$name
      wifi_driver=$drv
      wifi_pci_id=$pci_id
      wifi_operstate=$op
    fi
  done < <(find "$net_dir" -mindepth 1 -maxdepth 1 -printf '%f\n' 2>/dev/null | LC_ALL=C sort)
fi

if [[ -z $wifi_iface ]]; then
  report "wifi_driver" "FAIL" "no wireless interface found under $net_dir"
elif [[ $wifi_driver == "apple_centauri_t6050" || $wifi_driver == "brcmfmac" ]]; then
  report "wifi_driver" "PASS" "iface=$wifi_iface driver=$wifi_driver pci_id=${wifi_pci_id:-none} operstate=$wifi_operstate"
elif [[ $wifi_driver == "apple_centauri" ]]; then
  report "wifi_driver" "WARN" "iface=$wifi_iface driver=apple_centauri pci_id=${wifi_pci_id:-none} operstate=$wifi_operstate (non-T6050 N1: no warm-reset reload path yet)"
else
  report "wifi_driver" "WARN" "iface=$wifi_iface driver=${wifi_driver:-unknown} pci_id=${wifi_pci_id:-none} operstate=$wifi_operstate (unsupported by wifi-first-join)"
fi

# 3. Module state & holders
if [[ -z $wifi_driver ]]; then
  report "module_state" "WARN" "skipped: no Wi-Fi driver identified"
else
  mod_dir="$sys_dir/module/$wifi_driver"
  initstate="builtin_or_absent"
  if [[ -r "$mod_dir/initstate" ]]; then
    initstate=$(tr -d ' \t\r\n' <"$mod_dir/initstate")
  fi
  holders_list=""
  extra_holders=""
  if [[ -d "$mod_dir/holders" ]]; then
    while IFS= read -r h; do
      [[ -n $h ]] || continue
      holders_list="${holders_list:+$holders_list,}$h"
      if [[ $wifi_driver == "apple_centauri_t6050" && $h != "btcentauri_t6050" ]]; then
        extra_holders="${extra_holders:+$extra_holders,}$h"
      elif [[ $wifi_driver == "brcmfmac" && $h != "brcmfmac_wcc" ]]; then
        extra_holders="${extra_holders:+$extra_holders,}$h"
      fi
    done < <(find "$mod_dir/holders" -mindepth 1 -maxdepth 1 -printf '%f\n' 2>/dev/null | LC_ALL=C sort)
  fi
  bt_note=""
  if [[ $wifi_driver == "apple_centauri_t6050" ]]; then
    bt_state="absent"
    if [[ -r "$sys_dir/module/btcentauri_t6050/initstate" ]]; then
      bt_state=$(tr -d ' \t\r\n' <"$sys_dir/module/btcentauri_t6050/initstate")
    fi
    bt_note=" btcentauri_t6050=$bt_state"
  fi
  if [[ $initstate != "live" ]]; then
    if ((require_reload_ready)); then
      report "module_state" "FAIL" "driver=$wifi_driver initstate=$initstate (not loadable/unloadable as a module)$bt_note"
    else
      report "module_state" "WARN" "driver=$wifi_driver initstate=$initstate (not loadable/unloadable as a module)$bt_note"
    fi
  elif [[ -n $extra_holders ]]; then
    report "module_state" "FAIL" "driver=$wifi_driver initstate=live unexpected_holders=$extra_holders holders=${holders_list:-none}$bt_note"
  else
    report "module_state" "PASS" "driver=$wifi_driver initstate=live holders=${holders_list:-none}$bt_note"
  fi
fi

# 4. Root-port DT warm-reset properties (T6050 N1)
if [[ $wifi_driver == "apple_centauri_t6050" ]]; then
  of_node="$net_dir/$wifi_iface/device/../of_node"
  has_fwr=0
  has_wrw=0
  [[ -e "$of_node/apple,function-warm-reset" ]] && has_fwr=1
  [[ -e "$of_node/apple,warm-reset-writes" ]] && has_wrw=1
  if ((has_fwr && has_wrw)); then
    report "dt_warm_reset" "PASS" "apple,function-warm-reset=present apple,warm-reset-writes=present"
  else
    missing_props=""
    ((has_fwr)) || missing_props="apple,function-warm-reset"
    ((has_wrw)) || missing_props="${missing_props:+$missing_props,}apple,warm-reset-writes"
    if ((require_reload_ready)); then
      report "dt_warm_reset" "FAIL" "missing root-port DT properties: $missing_props (reload would strand N1 until reboot)"
    else
      report "dt_warm_reset" "WARN" "missing root-port DT properties: $missing_props (reload would strand N1 until reboot)"
    fi
  fi
elif [[ $wifi_driver == "brcmfmac" ]]; then
  report "dt_warm_reset" "PASS" "not required for brcmfmac"
else
  report "dt_warm_reset" "WARN" "not applicable for driver=${wifi_driver:-none}"
fi

# 5. Kernel #3955 warm-reset-on-reload support
check_centauri_module_binary() {
  local path=$1 tool=""
  [[ -n $path && -r $path ]] || { echo "missing"; return 0; }
  case "$path" in
    *.zst) tool=zstd ;;
    *.xz) tool=xz ;;
    *.gz) tool=gzip ;;
  esac
  if [[ -n $tool ]] && ! command -v "$tool" >/dev/null 2>&1; then
    echo "nodecompressor:$tool"
    return 0
  fi
  # Drain stdin (grep -aF >/dev/null, never -q) so SIGPIPE never trips pipefail on large modules.
  if [[ -n $tool ]]; then
    local -a ps=()
    local decomp_rc=0 grep_rc=0
    set +e
    "$tool" -dc -- "$path" 2>/dev/null | grep -aF "N1 not in its ROM" >/dev/null
    ps=("${PIPESTATUS[@]}")
    set -e
    decomp_rc=${ps[0]:-1}
    grep_rc=${ps[1]:-1}
    if ((decomp_rc != 0)); then
      echo "decompress_error:$tool"
    elif ((grep_rc == 0)); then
      echo "supported"
    else
      echo "unsupported"
    fi
  else
    if grep -aF "N1 not in its ROM" -- "$path" >/dev/null 2>&1; then
      echo "supported"
    else
      echo "unsupported"
    fi
  fi
}

if [[ $wifi_driver == "apple_centauri_t6050" ]]; then
  resolved_mod=$module_file
  if [[ -z $resolved_mod ]]; then
    if command -v "$modinfo_cmd" >/dev/null 2>&1; then
      resolved_mod=$("$modinfo_cmd" -F filename apple_centauri_t6050 2>/dev/null || true)
    fi
  fi
  verdict=$(check_centauri_module_binary "$resolved_mod")
  if [[ $verdict == "supported" ]]; then
    report "kernel_reload_support" "PASS" "aurora-silicon/linux#3955 warm-reset-on-reload present in ${resolved_mod}"
  elif [[ $verdict == "missing" ]]; then
    if ((require_reload_ready)); then
      report "kernel_reload_support" "FAIL" "apple_centauri_t6050 module file unreadable or missing (${resolved_mod:-none})"
    else
      report "kernel_reload_support" "WARN" "apple_centauri_t6050 module file unreadable or missing (${resolved_mod:-none})"
    fi
  elif [[ $verdict == nodecompressor:* ]]; then
    tool=${verdict#nodecompressor:}
    if ((require_reload_ready)); then
      report "kernel_reload_support" "FAIL" "cannot inspect compressed apple_centauri_t6050 module ${resolved_mod} (missing $tool)"
    else
      report "kernel_reload_support" "WARN" "cannot inspect compressed apple_centauri_t6050 module ${resolved_mod} (missing $tool)"
    fi
  elif [[ $verdict == decompress_error:* ]]; then
    tool=${verdict#decompress_error:}
    if ((require_reload_ready)); then
      report "kernel_reload_support" "FAIL" "failed to decompress apple_centauri_t6050 module ${resolved_mod} with $tool"
    else
      report "kernel_reload_support" "WARN" "failed to decompress apple_centauri_t6050 module ${resolved_mod} with $tool"
    fi
  else
    if ((require_reload_ready)); then
      report "kernel_reload_support" "FAIL" "apple_centauri_t6050 lacks aurora-silicon/linux#3955 warm-reset-on-reload (unloading would strand Wi-Fi+BT until reboot)"
    else
      report "kernel_reload_support" "WARN" "apple_centauri_t6050 lacks aurora-silicon/linux#3955 warm-reset-on-reload (unloading would strand Wi-Fi+BT until reboot)"
    fi
  fi
elif [[ $wifi_driver == "apple_centauri" ]]; then
  if ((require_reload_ready)); then
    report "kernel_reload_support" "FAIL" "apple_centauri has no warm-reset-on-reload path yet (upstream #4624 open, stage!=0 returns -EBUSY)"
  else
    report "kernel_reload_support" "WARN" "apple_centauri has no warm-reset-on-reload path yet (upstream #4624 open, stage!=0 returns -EBUSY)"
  fi
elif [[ $wifi_driver == "brcmfmac" ]]; then
  report "kernel_reload_support" "PASS" "brcmfmac supports direct module reload"
else
  report "kernel_reload_support" "WARN" "skipped: unsupported Wi-Fi driver (${wifi_driver:-none})"
fi

# 6. Associated band (MHz only; never reads/prints SSID or BSSID) & iwd 6 GHz config
freq_mhz=""
if [[ -n $iw_link_file ]]; then
  if [[ -r $iw_link_file ]]; then
    freq_mhz=$(awk '$1 == "freq:" { print int($2); exit }' "$iw_link_file")
  fi
elif [[ -n $wifi_iface ]] && command -v "$iw_cmd" >/dev/null 2>&1; then
  freq_mhz=$("$iw_cmd" dev "$wifi_iface" link 2>/dev/null | awk '$1 == "freq:" { print int($2); exit }' || true)
fi

effective_iwd=""
for cand in "$iwd_etc_file" "$iwd_run_file" "$iwd_usr_file"; do
  if [[ -n $cand && -r $cand ]]; then
    effective_iwd=$cand
    break
  fi
done
iwd_6ghz_blocked=0
if [[ -n $effective_iwd ]] && grep -Eq '^[[:space:]]*BandModifier6GHz[[:space:]]*=[[:space:]]*0(\.0+)?([[:space:]]|$|#)' "$effective_iwd"; then
  iwd_6ghz_blocked=1
fi

band_label="unassociated"
if [[ $freq_mhz =~ ^[0-9]+$ ]]; then
  if ((freq_mhz < 3000)); then
    band_label="2.4GHz(${freq_mhz}MHz)"
  elif ((freq_mhz < 5925)); then
    band_label="5GHz(${freq_mhz}MHz)"
  else
    band_label="6GHz(${freq_mhz}MHz)"
  fi
fi

iwd_detail="iwd_conf=${effective_iwd:-none} 6ghz_blocked=$iwd_6ghz_blocked"
if [[ $band_label == "unassociated" ]]; then
  report "wifi_band_and_iwd" "WARN" "band=$band_label $iwd_detail (join a 5 GHz or 6 GHz network for wifi-first-join)"
elif ((freq_mhz < 5000)); then
  report "wifi_band_and_iwd" "WARN" "band=$band_label $iwd_detail (wifi-first-join requires >= 5000 MHz)"
elif ((iwd_6ghz_blocked)) && [[ $wifi_driver == "apple_centauri_t6050" || $wifi_driver == "apple_centauri" ]]; then
  report "wifi_band_and_iwd" "WARN" "band=$band_label $iwd_detail (6 GHz blocked by Broadcom default; tracked in omacom/omarchy-mac-pkgs#101)"
else
  report "wifi_band_and_iwd" "PASS" "band=$band_label $iwd_detail"
fi

# 7. Installed omarchy-m-test changes.py + sibling network.py AST readiness
find_changes_py() {
  if [[ -n $changes_py ]]; then
    [[ -r $changes_py ]] && printf '%s\n' "$changes_py"
    return 0
  fi
  local best="" best_mtime=-1 cand mtime
  shopt -s nullglob
  local -a candidates=(
    "${HOME:-/root}/.local/share/omarchy-m-test/omarchy_m_test/changes.py"
    /home/*/.local/share/omarchy-m-test/omarchy_m_test/changes.py
    /home/*/.local/share/lab/engine/*/omarchy-m-test/omarchy_m_test/changes.py
    /root/.local/share/lab/engine/*/omarchy-m-test/omarchy_m_test/changes.py
  )
  for cand in "${candidates[@]}"; do
    [[ -r $cand ]] || continue
    mtime=$(stat -c %Y "$cand" 2>/dev/null || echo 0)
    if ((mtime > best_mtime)); then
      best_mtime=$mtime
      best=$cand
    fi
  done
  shopt -u nullglob
  [[ -n $best ]] && printf '%s\n' "$best"
}

detected_changes_py=$(find_changes_py || true)
if [[ -z $detected_changes_py ]]; then
  if ((require_patched_test)); then
    report "omarchy_m_test" "FAIL" "omarchy-m-test changes.py not found"
  else
    report "omarchy_m_test" "WARN" "omarchy-m-test changes.py not installed"
  fi
else
  ast_out=$(python3 - "$detected_changes_py" <<'PY'
import ast
import os
import sys

changes_path = sys.argv[1]
network_path = os.path.join(os.path.dirname(changes_path), "network.py")

def load_ast(path):
    with open(path, "r", encoding="utf-8") as handle:
        src = handle.read()
    return src, ast.parse(src, filename=path)

try:
    changes_src, changes_tree = load_ast(changes_path)
except Exception as exc:
    print(f"FAIL|unreadable changes.py: {exc}")
    sys.exit(0)

strings = {
    node.value
    for node in ast.walk(changes_tree)
    if isinstance(node, ast.Constant) and isinstance(node.value, str)
}
joined = "\n".join(strings)

missing = []
if "apple_centauri_t6050" not in strings:
    missing.append("apple_centauri_t6050")
if "btcentauri_t6050" not in strings:
    missing.append("btcentauri_t6050")
if "apple,function-warm-reset" not in strings or "apple,warm-reset-writes" not in strings:
    missing.append("dt_warm_reset_check")
if "N1 not in its ROM" not in joined:
    missing.append("linux_3955_probe")
if "apple_centauri" not in strings:
    missing.append("apple_centauri_skip")

# Check sibling network.py uses link.driver rather than hardcoded changes.WIFI_DRIVER
if os.path.isfile(network_path):
    try:
        _, net_tree = load_ast(network_path)
        first_join_fn = next(
            (n for n in ast.walk(net_tree) if isinstance(n, ast.FunctionDef) and n.name == "first_join"),
            None,
        )
        if first_join_fn is None:
            missing.append("network_first_join_missing")
        else:
            uses_link_driver = any(
                isinstance(n, ast.Attribute)
                and isinstance(n.value, ast.Name)
                and n.value.id == "link"
                and n.attr == "driver"
                for n in ast.walk(first_join_fn)
            )
            hardcodes_wifi_driver = any(
                isinstance(n, ast.Attribute)
                and isinstance(n.value, ast.Name)
                and n.value.id == "changes"
                and n.attr == "WIFI_DRIVER"
                for n in ast.walk(first_join_fn)
            )
            if not uses_link_driver or hardcodes_wifi_driver:
                missing.append("network_link_driver")
    except Exception as exc:
        missing.append(f"network_parse_error:{exc}")
else:
    missing.append("sibling_network_py_missing")

if missing:
    print(f"UNPATCHED|{','.join(missing)}")
else:
    print("PATCHED|apple_centauri_t6050+btcentauri_t6050+dt_warm_reset+linux_3955+network_link_driver")
PY
  )
  ast_state=${ast_out%%|*}
  ast_detail=${ast_out#*|}
  if [[ $ast_state == "PATCHED" ]]; then
    report "omarchy_m_test" "PASS" "$detected_changes_py ($ast_detail)"
  elif [[ $ast_state == "FAIL" ]]; then
    report "omarchy_m_test" "FAIL" "$detected_changes_py ($ast_detail)"
  elif ((require_patched_test)); then
    report "omarchy_m_test" "FAIL" "$detected_changes_py missing: $ast_detail"
  else
    report "omarchy_m_test" "WARN" "$detected_changes_py unpatched (missing: $ast_detail)"
  fi
fi

if ((fails > 0)); then
  printf 'result: FAIL (%d fail, %d warn, %d pass)\n' "$fails" "$warns" "$passes"
  exit 1
fi
printf 'result: PASS (%d fail, %d warn, %d pass)\n' "$fails" "$warns" "$passes"
exit 0
