#!/bin/bash
# Read-only check for stale modprobe.d module parameters, kernel
# "unknown parameter '...' ignored" warnings, and Apple Silicon notch state
# (OMS-62, JOURNEY 9.111).
#
# Inspects:
#   - modprobe.d directories (/etc/modprobe.d before /usr/lib/modprobe.d,
#     honoring modprobe.d(5) basename precedence and /dev/null masks)
#   - Installed/built-in module parameter lists via modinfo (-F parm and
#     -F parmtype) plus /sys/module/<mod>/parameters (or --parm-map for tests)
#   - Kernel log (journalctl -k -b <boot> or --dmesg/--log) for
#     "<module>: unknown parameter '<param>' ignored" lines (prints only the
#     module and parameter names, never hostnames, IPs, SSIDs, or raw log lines)
#   - Apple display notch state (/sys/module/appledrm/parameters/show_notch,
#     /sys/class/drm/card*-eDP-*/notch, /proc/device-tree/chosen/asahi,show-notch)
#
# Usage:
#   bash tools/modprobe-params-check.sh \
#     [--modprobe-dir PATH]... [--parm-map PATH] \
#     [--dmesg PATH | --log PATH | --journal-file PATH] [--boot SPEC] \
#     [--journalctl-cmd CMD] [--modinfo-cmd CMD] \
#     [--sys-module-dir PATH] [--sys-drm-dir PATH] [--dt-chosen-dir PATH] \
#     [--strict-missing-mod] [--require-notch-shown]
#
# Exit codes:
#   0  all configured options for present modules are valid, zero kernel
#      unknown-parameter warnings, and optional --require-* checks pass
#   1  one or more stale modprobe options, kernel unknown-parameter warnings,
#      or failed --require-* / --strict-missing-mod checks
#   2  usage error or explicit input file/directory unreadable
set -euo pipefail

modprobe_dirs=()
modprobe_dirs_explicit=0

parm_map_file=${PARM_MAP_FILE:-}
parm_map_explicit=0
[[ -n $parm_map_file ]] && parm_map_explicit=1

log_file=${DMESG_FILE:-${LOG_FILE:-${JOURNAL_FILE:-}}}
log_explicit=0
[[ -n $log_file ]] && log_explicit=1

journal_boot=${JOURNAL_BOOT:-0}
journalctl_cmd=${JOURNALCTL_CMD:-journalctl}
journalctl_explicit=0
[[ -n ${JOURNALCTL_CMD:-} ]] && journalctl_explicit=1

modinfo_cmd=${MODINFO_CMD:-modinfo}
modinfo_explicit=0
[[ -n ${MODINFO_CMD:-} ]] && modinfo_explicit=1

sys_module_dir=${SYS_MODULE_DIR:-/sys/module}
sys_module_explicit=0
[[ -n ${SYS_MODULE_DIR:-} ]] && sys_module_explicit=1

sys_drm_dir=${SYS_DRM_DIR:-/sys/class/drm}
sys_drm_explicit=0
[[ -n ${SYS_DRM_DIR:-} ]] && sys_drm_explicit=1

dt_chosen_dir=${DT_CHOSEN_DIR:-/proc/device-tree/chosen}
dt_chosen_explicit=0
[[ -n ${DT_CHOSEN_DIR:-} ]] && dt_chosen_explicit=1

strict_missing_mod=0
require_notch_shown=0

usage() {
  cat >&2 <<'EOF'
usage: modprobe-params-check.sh [--modprobe-dir PATH]... [--parm-map PATH]
         [--dmesg PATH | --log PATH | --journal-file PATH] [--boot SPEC]
         [--journalctl-cmd CMD] [--modinfo-cmd CMD]
         [--sys-module-dir PATH] [--sys-drm-dir PATH] [--dt-chosen-dir PATH]
         [--strict-missing-mod] [--require-notch-shown]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --modprobe-dir)
      (($# >= 2)) || usage
      modprobe_dirs+=("$2")
      modprobe_dirs_explicit=1
      shift
      ;;
    --parm-map)
      (($# >= 2)) || usage
      parm_map_file=$2
      parm_map_explicit=1
      shift
      ;;
    --dmesg|--log|--journal-file)
      (($# >= 2)) || usage
      log_file=$2
      log_explicit=1
      shift
      ;;
    --boot)
      (($# >= 2)) || usage
      journal_boot=$2
      shift
      ;;
    --journalctl-cmd)
      (($# >= 2)) || usage
      journalctl_cmd=$2
      journalctl_explicit=1
      shift
      ;;
    --modinfo-cmd)
      (($# >= 2)) || usage
      modinfo_cmd=$2
      modinfo_explicit=1
      shift
      ;;
    --sys-module-dir)
      (($# >= 2)) || usage
      sys_module_dir=$2
      sys_module_explicit=1
      shift
      ;;
    --sys-drm-dir)
      (($# >= 2)) || usage
      sys_drm_dir=$2
      sys_drm_explicit=1
      shift
      ;;
    --dt-chosen-dir)
      (($# >= 2)) || usage
      dt_chosen_dir=$2
      dt_chosen_explicit=1
      shift
      ;;
    --strict-missing-mod)
      strict_missing_mod=1
      ;;
    --require-notch-shown)
      require_notch_shown=1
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

if (( ! modprobe_dirs_explicit )); then
  modprobe_dirs=(/etc/modprobe.d /usr/lib/modprobe.d)
fi

if (( modprobe_dirs_explicit )); then
  for d in "${modprobe_dirs[@]}"; do
    if [[ ! -d $d || ! -r $d ]]; then
      echo "modprobe-params-check: unreadable modprobe.d directory: $d" >&2
      exit 2
    fi
  done
fi

if (( parm_map_explicit )) && [[ ! -r $parm_map_file ]]; then
  echo "modprobe-params-check: unreadable parm map: $parm_map_file" >&2
  exit 2
fi

if (( log_explicit )) && [[ ! -r $log_file ]]; then
  echo "modprobe-params-check: unreadable kernel log file: $log_file" >&2
  exit 2
fi

if (( sys_module_explicit )) && [[ ! -d $sys_module_dir ]]; then
  echo "modprobe-params-check: unreadable sys module directory: $sys_module_dir" >&2
  exit 2
fi

if (( sys_drm_explicit )) && [[ ! -d $sys_drm_dir ]]; then
  echo "modprobe-params-check: unreadable sys drm directory: $sys_drm_dir" >&2
  exit 2
fi

if (( dt_chosen_explicit )) && [[ ! -d $dt_chosen_dir ]]; then
  echo "modprobe-params-check: unreadable device-tree chosen directory: $dt_chosen_dir" >&2
  exit 2
fi

if (( journalctl_explicit )) && ! command -v "$journalctl_cmd" >/dev/null 2>&1; then
  echo "modprobe-params-check: journalctl command not found: $journalctl_cmd" >&2
  exit 2
fi

if (( modinfo_explicit )) && ! command -v "$modinfo_cmd" >/dev/null 2>&1; then
  echo "modprobe-params-check: modinfo command not found: $modinfo_cmd" >&2
  exit 2
fi

issues=0
stale_option_count=0
valid_option_count=0
missing_mod_count=0
masked_file_count=0
files_checked=0

declare -A seen_basenames=()
declare -A mod_status_cache=()
declare -A mod_parms_cache=()
declare -A parm_map_known=()
declare -A parm_map_values=()

norm_mod() {
  local m=$1
  printf '%s' "${m//-/_}"
}

# Load optional --parm-map file:
#   module:param
#   module:param1,param2
#   module:
if (( parm_map_explicit )); then
  while IFS= read -r raw_line || [[ -n $raw_line ]]; do
    line=${raw_line%%$'\r'}
    [[ $line =~ ^[[:space:]]*(#|$) ]] && continue
    if [[ $line != *:* ]]; then
      echo "modprobe-params-check: malformed parm-map line (expected module:params)" >&2
      exit 2
    fi
    raw_m=${line%%:*}
    raw_p=${line#*:}
    raw_m=${raw_m//[[:space:]]/}
    [[ -n $raw_m ]] || { echo "modprobe-params-check: empty module name in parm-map" >&2; exit 2; }
    nm=$(norm_mod "$raw_m")
    parm_map_known["$nm"]=1
    IFS=',' read -r -a parts <<<"$raw_p"
    for p in "${parts[@]}"; do
      p=${p//[[:space:]]/}
      [[ -n $p ]] || continue
      parm_map_values["$nm"]="${parm_map_values[$nm]:-} $p "
    done
  done <"$parm_map_file"
fi

lookup_module_parms() {
  local raw_mod=$1
  local nm
  nm=$(norm_mod "$raw_mod")
  if [[ -n ${mod_status_cache[$nm]:-} ]]; then
    return 0
  fi

  if (( parm_map_explicit )); then
    if [[ -n ${parm_map_known[$nm]:-} ]]; then
      mod_status_cache["$nm"]="present"
      mod_parms_cache["$nm"]="${parm_map_values[$nm]:- }"
    else
      mod_status_cache["$nm"]="missing"
      mod_parms_cache["$nm"]=" "
    fi
    return 0
  fi

  local present=0
  local collected=" "
  local out line p

  if command -v "$modinfo_cmd" >/dev/null 2>&1; then
    if out=$("$modinfo_cmd" -F parm "$nm" 2>/dev/null); then
      present=1
      while IFS= read -r line; do
        [[ -n $line ]] || continue
        p=${line%%:*}
        [[ -n $p ]] && collected+="$p "
      done <<<"$out"
    fi
    if out=$("$modinfo_cmd" -F parmtype "$nm" 2>/dev/null); then
      present=1
      while IFS= read -r line; do
        [[ -n $line ]] || continue
        p=${line%%:*}
        [[ -n $p ]] && collected+="$p "
      done <<<"$out"
    fi
  fi

  if [[ -d $sys_module_dir/$nm ]]; then
    present=1
    if [[ -d $sys_module_dir/$nm/parameters ]]; then
      local ppath pname
      for ppath in "$sys_module_dir/$nm/parameters"/*; do
        [[ -e $ppath ]] || continue
        pname=${ppath##*/}
        collected+="$pname "
      done
    fi
  fi

  if (( present )); then
    mod_status_cache["$nm"]="present"
    mod_parms_cache["$nm"]="$collected"
  else
    mod_status_cache["$nm"]="missing"
    mod_parms_cache["$nm"]=" "
  fi
}

# Parse options lines from one .conf file, handling backslash continuations
# and quoted values (e.g. foo="bar baz"), outputting:
#   <module>\t<param>
parse_options_from_conf() {
  local file=$1
  awk '
    {
      sub(/\r$/, "")
      if (cont) {
        line = line " " $0
      } else {
        line = $0
      }
      if (line ~ /\\$/) {
        sub(/\\$/, "", line)
        cont = 1
        next
      }
      cont = 0
      sub(/^[ \t]+/, "", line)
      if (line == "" || substr(line, 1, 1) == "#") next
      if (line !~ /^options[ \t]+/) next
      sub(/^options[ \t]+/, "", line)
      if (!match(line, /^[^ \t]+/)) next
      mod = substr(line, RSTART, RLENGTH)
      rest = substr(line, RSTART + RLENGTH)
      while (1) {
        sub(/^[ \t]+/, "", rest)
        if (rest == "") break
        tok = ""
        in_quote = ""
        i = 1
        n = length(rest)
        while (i <= n) {
          c = substr(rest, i, 1)
          if (in_quote != "") {
            if (c == in_quote) {
              in_quote = ""
            } else {
              tok = tok c
            }
          } else {
            if (c == "\"" || c == "\x27") {
              in_quote = c
            } else if (c == " " || c == "\t") {
              break
            } else {
              tok = tok c
            }
          }
          i++
        }
        rest = substr(rest, i + 1)
        if (tok == "") continue
        eq = index(tok, "=")
        param = (eq > 0) ? substr(tok, 1, eq - 1) : tok
        if (param != "") {
          printf "%s\t%s\n", mod, param
        }
      }
    }
  ' "$file"
}

echo "=== modprobe.d parameter audit ==="
for dir in "${modprobe_dirs[@]}"; do
  [[ -d $dir ]] || continue
  shopt -s nullglob
  conf_files=("$dir"/*.conf)
  shopt -u nullglob
  for conf in "${conf_files[@]}"; do
    base=${conf##*/}
    if [[ -n ${seen_basenames[$base]:-} ]]; then
      continue
    fi
    seen_basenames["$base"]="$conf"

    if [[ -L $conf ]]; then
      target=$(readlink -f "$conf" 2>/dev/null || readlink "$conf" 2>/dev/null || true)
      if [[ $target == "/dev/null" ]]; then
        masked_file_count=$((masked_file_count + 1))
        echo "masked: $conf -> /dev/null"
        continue
      fi
    fi
    [[ -r $conf && -f $conf ]] || continue
    files_checked=$((files_checked + 1))

    while IFS=$'\t' read -r mod param; do
      [[ -n $mod && -n $param ]] || continue
      nm=$(norm_mod "$mod")
      lookup_module_parms "$nm"
      if [[ ${mod_status_cache[$nm]} == "missing" ]]; then
        missing_mod_count=$((missing_mod_count + 1))
        if (( strict_missing_mod )); then
          echo "FAIL missing_module: $conf: options $mod $param (module not installed)"
          issues=$((issues + 1))
        else
          echo "skip missing_module: $conf: options $mod $param (module not installed)"
        fi
        continue
      fi
      if [[ ${mod_parms_cache[$nm]} == *" $param "* ]]; then
        valid_option_count=$((valid_option_count + 1))
        echo "ok: $conf: options $mod $param"
      else
        stale_option_count=$((stale_option_count + 1))
        issues=$((issues + 1))
        echo "FAIL stale_param: $conf: options $mod $param (not declared by $nm)"
      fi
    done < <(parse_options_from_conf "$conf")
  done
done

echo "modprobe_summary: files_checked=$files_checked masked=$masked_file_count valid=$valid_option_count stale=$stale_option_count missing_mod=$missing_mod_count"

echo "=== kernel log unknown parameter audit ==="
kernel_unknown_total=0
kernel_log_status="ok"

parse_kernel_unknown_params() {
  awk '
    match($0, /([A-Za-z0-9_.-]+): unknown parameter '\''([^'\'']+)'\'' ignored/, m) {
      key = m[1] "\t" m[2]
      if (!(key in counts)) {
        order[++n] = key
      }
      counts[key]++
      total++
    }
    END {
      for (i = 1; i <= n; i++) {
        k = order[i]
        printf "%s\t%d\n", k, counts[k]
      }
      printf "__TOTAL__\t%d\n", total + 0
    }
  '
}

klog_out=""
if (( log_explicit )); then
  klog_out=$(parse_kernel_unknown_params <"$log_file")
elif command -v "$journalctl_cmd" >/dev/null 2>&1; then
  if ! klog_out=$("$journalctl_cmd" -k -b "$journal_boot" --no-pager -o cat 2>/dev/null | parse_kernel_unknown_params); then
    kernel_log_status="unavailable"
  fi
else
  kernel_log_status="unavailable"
fi

if [[ $kernel_log_status == "ok" ]]; then
  while IFS=$'\t' read -r col1 col2 col3; do
    if [[ $col1 == "__TOTAL__" ]]; then
      kernel_unknown_total=${col2:-0}
    elif [[ -n $col1 && -n $col2 ]]; then
      echo "FAIL kernel_unknown_param: module=$col1 param=$col2 count=${col3:-1}"
      issues=$((issues + 1))
    fi
  done <<<"$klog_out"
fi
echo "kernel_log_summary: status=$kernel_log_status unknown_param_events=$kernel_unknown_total"

echo "=== apple display notch state ==="
notch_mode="none"
notch_state="unknown"
notch_source="none"

if [[ -r $sys_module_dir/appledrm/parameters/show_notch ]]; then
  notch_mode="legacy"
  notch_source="$sys_module_dir/appledrm/parameters/show_notch"
  val=$(tr -d '\r\n ' <"$sys_module_dir/appledrm/parameters/show_notch" 2>/dev/null || true)
  case $val in
    Y|y|1) notch_state="shown" ;;
    N|n|0) notch_state="hidden" ;;
    *) notch_state="unknown" ;;
  esac
elif [[ -d $sys_module_dir/appledrm/parameters ]]; then
  shopt -s nullglob
  edp_dirs=("$sys_drm_dir"/card*-eDP-*)
  shopt -u nullglob
  found_runtime=0
  for cdir in "${edp_dirs[@]}"; do
    cname=${cdir##*/}
    [[ $cname =~ ^card[0-9]+-eDP-[0-9]+$ ]] || continue
    if [[ -r $cdir/notch ]]; then
      found_runtime=1
      notch_mode="runtime"
      notch_source="$cdir/notch"
      val=$(tr -d '\r\n ' <"$cdir/notch" 2>/dev/null || true)
      if [[ $val == "shown" ]]; then
        notch_state="shown"
        break
      elif [[ $val == "hidden" ]]; then
        notch_state="hidden"
      fi
    fi
  done
  if (( ! found_runtime )) && [[ -r $dt_chosen_dir/asahi,show-notch ]]; then
    boot_val=$(tr -d '\0\r\n ' <"$dt_chosen_dir/asahi,show-notch" 2>/dev/null || true)
    connected_edp=0
    for cdir in "${edp_dirs[@]}"; do
      cname=${cdir##*/}
      [[ $cname =~ ^card[0-9]+-eDP-[0-9]+$ ]] || continue
      if [[ -r $cdir/status ]] && [[ $(tr -d '\r\n ' <"$cdir/status" 2>/dev/null || true) == "connected" ]]; then
        connected_edp=1
        break
      fi
    done
    if (( connected_edp )); then
      notch_mode="boot-policy"
      notch_source="$dt_chosen_dir/asahi,show-notch"
      if [[ $boot_val == "1" ]]; then
        notch_state="shown"
      else
        notch_state="hidden"
      fi
    fi
  fi
fi

echo "notch_summary: mode=$notch_mode state=$notch_state source=$notch_source"
if (( require_notch_shown )) && [[ $notch_state != "shown" ]]; then
  echo "FAIL notch_not_shown: mode=$notch_mode state=$notch_state"
  issues=$((issues + 1))
fi

if (( issues == 0 )); then
  echo "result: PASS (0 issues)"
  exit 0
else
  echo "result: FAIL ($issues issues)"
  exit 1
fi
