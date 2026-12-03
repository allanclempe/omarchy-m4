#!/bin/bash
# Read-only diagnostic check for GPU benchmark AC power readiness and
# omarchy-m-test / lab test AC preflight, desktop detection, and schema sync
# (OMS-64, JOURNEY 9.115).
#
# Never runs sudo, never modifies installed files or packages, and never reads
# battery/device serial numbers, manufacturers, or model names.
#
# Usage:
#   bash tools/gpu-bench-ac-check.sh \
#     [--power-supply-dir PATH] [--dt-model PATH] [--pkg-dir PATH ...] \
#     [--power-only] [--require-cli-fix]
#
# Exit codes:
#   0  all required checks pass
#   1  one or more required checks failed
#   2  usage error
set -euo pipefail

power_supply_dir=${GPU_BENCH_POWER_SUPPLY_DIR:-/sys/class/power_supply}
dt_model_path=${GPU_BENCH_DT_MODEL:-/proc/device-tree/model}
power_only=0
require_cli_fix=0
declare -a pkg_dirs=()

usage() {
  cat >&2 <<'EOF'
usage: gpu-bench-ac-check.sh [--power-supply-dir PATH] [--dt-model PATH]
         [--pkg-dir PATH ...] [--power-only] [--require-cli-fix]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --power-supply-dir)
      (($# >= 2)) || usage
      power_supply_dir=$2
      shift
      ;;
    --dt-model)
      (($# >= 2)) || usage
      dt_model_path=$2
      shift
      ;;
    --pkg-dir)
      (($# >= 2)) || usage
      pkg_dirs+=("$2")
      shift
      ;;
    --power-only)
      power_only=1
      ;;
    --require-cli-fix)
      require_cli_fix=1
      ;;
    -h|--help)
      usage
      ;;
    *)
      printf 'unknown option: %s\n' "$1" >&2
      usage
      ;;
  esac
  shift
done

issues=0

# Read a single trimmed text token from a sysfs/DT file (strips trailing NULs).
read_token() {
  local path=$1 raw=""
  [[ -r $path ]] || return 1
  raw=$(tr -d '\0' <"$path" 2>/dev/null | awk 'NR == 1 { gsub(/^[[:space:]]+|[[:space:]]+$/, ""); print; exit }')
  printf '%s' "$raw"
}

read_binary_online() {
  local val=""
  val=$(read_token "$1" || true)
  if [[ $val == "0" || $val == "1" ]]; then
    printf '%s' "$val"
    return 0
  fi
  return 1
}

is_desktop_model() {
  case $1 in
    "Apple Mac mini"*|"Apple Mac Studio"*|"Apple iMac"*|"Apple Mac Pro"*)
      return 0
      ;;
  esac
  return 1
}

# --- 1. AC power readiness (sysfs power_supply + desktop form factor) ---
# Only reads type, scope, present, online and /proc/device-tree/model: never
# reads serial_number, manufacturer, model_name, cycle_count, or uevent.
mains_total=0
mains_online=0
ext_total=0
ext_online=0
has_system_battery=0
ignored_device_supplies=0
ac_state="unknown"
form_factor="unknown"
ac_reason=""

dt_model=$(read_token "$dt_model_path" || true)
if is_desktop_model "$dt_model"; then
  form_factor="desktop"
elif [[ $dt_model == "Apple MacBook"* ]]; then
  form_factor="laptop"
fi

if [[ ! -d $power_supply_dir || ! -r $power_supply_dir ]]; then
  ac_state="unknown"
  ac_reason="power_supply_unreadable"
else
  shopt -s nullglob
  entries=("$power_supply_dir"/*)
  shopt -u nullglob

  for entry in "${entries[@]}"; do
    [[ -d $entry ]] || continue
    scope=$(read_token "$entry/scope" || true)
    if [[ $scope == "Device" ]]; then
      ignored_device_supplies=$((ignored_device_supplies + 1))
      continue
    fi
    kind=$(read_token "$entry/type" || true)
    if [[ $kind == "Battery" ]]; then
      present=$(read_token "$entry/present" || true)
      if [[ $present != "0" ]]; then
        has_system_battery=1
        form_factor="laptop"
      fi
      continue
    fi
    if val=$(read_binary_online "$entry/online"); then
      ext_total=$((ext_total + 1))
      (( val == 1 )) && ext_online=$((ext_online + 1))
      if [[ $kind == "Mains" ]]; then
        mains_total=$((mains_total + 1))
        (( val == 1 )) && mains_online=$((mains_online + 1))
      fi
    fi
  done

  if (( mains_total > 0 )); then
    if (( mains_online > 0 )); then
      ac_state="online"
    else
      ac_state="offline"
      ac_reason="on_battery_plug_in_ac"
    fi
  elif (( ext_online > 0 )); then
    ac_state="online"
  elif (( has_system_battery )); then
    if (( ext_total > 0 )); then
      ac_state="offline"
      ac_reason="on_battery_plug_in_ac"
    else
      ac_state="unknown"
      ac_reason="ac_not_confirmed"
    fi
  elif is_desktop_model "$dt_model"; then
    ac_state="online"
    ac_reason="desktop_no_battery"
  else
    if (( ext_total > 0 )); then
      ac_state="offline"
      ac_reason="on_battery_plug_in_ac"
    else
      ac_state="unknown"
      ac_reason="ac_not_confirmed"
    fi
  fi
fi

sys_bat_str="no"
(( has_system_battery )) && sys_bat_str="yes"
extra_ac=""
(( ignored_device_supplies > 0 )) && extra_ac+=" ignored_device_supplies=$ignored_device_supplies"
[[ -n $ac_reason ]] && extra_ac+=" reason=$ac_reason"

if [[ $ac_state == "online" ]]; then
  printf 'ac_power: PASS (ac=%s form_factor=%s mains=%d/%d ext_online=%d/%d system_battery=%s%s)\n' \
    "$ac_state" "$form_factor" "$mains_online" "$mains_total" "$ext_online" "$ext_total" "$sys_bat_str" "$extra_ac"
else
  printf 'ac_power: FAIL (ac=%s form_factor=%s mains=%d/%d ext_online=%d/%d system_battery=%s%s)\n' \
    "$ac_state" "$form_factor" "$mains_online" "$mains_total" "$ext_online" "$ext_total" "$sys_bat_str" "$extra_ac"
  issues=$((issues + 1))
fi

# --- 2. Installed omarchy_m_test / lab test engine checks ---
if (( ${#pkg_dirs[@]} == 0 )); then
  if [[ -n ${OMARCHY_M_TEST_PKG_DIR:-} ]]; then
    pkg_dirs+=("$OMARCHY_M_TEST_PKG_DIR")
  else
    home_dir=${HOME:-/root}
    shopt -s nullglob
    for d in "$home_dir"/.local/share/lab/engine/*/omarchy-m-test/omarchy_m_test; do
      [[ -d $d ]] && pkg_dirs+=("$d")
    done
    shopt -u nullglob
    if [[ -d "$home_dir/.local/share/omarchy-m-test/omarchy_m_test" ]]; then
      pkg_dirs+=("$home_dir/.local/share/omarchy-m-test/omarchy_m_test")
    fi
  fi
fi

check_report_schema() {
  local path=$1
  [[ -r $path ]] || { printf 'missing'; return 0; }
  awk '
    BEGIN { in_tool = 0; in_props = 0; in_name = 0; depth = 0; has_lab = 0; has_omt = 0; has_const = 0 }
    /"tool"[[:space:]]*:[[:space:]]*\{/ { in_tool = 1; depth = 1; next }
    in_tool {
      line = $0
      if (!in_props && line ~ /"properties"[[:space:]]*:[[:space:]]*\{/) {
        in_props = 1
      } else if (in_props && !in_name && line ~ /"name"[[:space:]]*:[[:space:]]*\{/) {
        in_name = 1
        name_depth = depth
      }
      if (in_name) {
        if (line ~ /"const"[[:space:]]*:[[:space:]]*"omarchy-m-test"/) has_const = 1
        if (line ~ /"lab"/) has_lab = 1
        if (line ~ /"omarchy-m-test"/) has_omt = 1
      }
      n_open = gsub(/\{/, "{", line)
      n_close = gsub(/\}/, "}", line)
      depth += n_open - n_close
      if (in_name && depth <= name_depth) {
        in_name = 0
        exit
      }
      if (depth <= 0) {
        in_tool = 0
        exit
      }
    }
    END {
      if (has_lab && has_omt && !has_const) {
        print "ok"
      } else if (has_const) {
        print "stale_const_omarchy_m_test"
      } else {
        print "unrecognized"
      }
    }
  ' "$path"
}

check_gpu_benchmark_py() {
  local path=$1
  [[ -r $path ]] || { printf 'missing'; return 0; }
  awk '
    BEGIN { in_cli = 0; saw_exec = 0; pre_offline = 0; pre_unknown = 0; pre_msg = 0; concrete_err = 0 }
    /^[[:space:]]*def cli\(/ { in_cli = 1; next }
    in_cli && /^def / { in_cli = 0 }
    in_cli {
      line = $0
      sub(/#.*$/, "", line)
      if (!saw_exec) {
        if (line ~ /execute\(/) saw_exec = 1
        if (line ~ /==[[:space:]]*["'\'']offline["'\'']/) pre_offline = 1
        if (line ~ /==[[:space:]]*["'\'']unknown["'\'']/) pre_unknown = 1
        if (line ~ /Plug in AC power|require AC power/) pre_msg = 1
      }
      if (line ~ /for problem in problems/) concrete_err = 1
    }
    END {
      if (pre_offline && pre_unknown && pre_msg && concrete_err) {
        print "ok"
      } else if (pre_offline && pre_msg) {
        print "partial_preflight"
      } else {
        print "missing_ac_preflight"
      }
    }
  ' "$path"
}

check_launcher_py() {
  local path=$1
  [[ -r $path ]] || { printf 'missing'; return 0; }
  awk '
    BEGIN { has_desktop = 0; has_read_ac = 0; has_scope_device = 0 }
    {
      line = $0
      sub(/#.*$/, "", line)
      if (line ~ /DESKTOP_MODELS/) has_desktop = 1
      if (line ~ /def read_ac\(/) has_read_ac = 1
      if (line ~ /["'\'']Device["'\'']/) has_scope_device = 1
    }
    END {
      if (has_desktop && has_read_ac && has_scope_device) {
        print "ok"
      } else {
        print "missing_desktop_ac_detection"
      }
    }
  ' "$path"
}

emit_cli_status() {
  local label=$1 state=$2 detail=$3
  if [[ $state == "ok" ]]; then
    printf '%s: PASS (%s)\n' "$label" "$detail"
  elif (( power_only && ! require_cli_fix )); then
    printf '%s: INFO (%s power_only=yes)\n' "$label" "$detail"
  else
    printf '%s: FAIL (%s)\n' "$label" "$detail"
    issues=$((issues + 1))
  fi
}

if (( ${#pkg_dirs[@]} == 0 )); then
  if (( require_cli_fix )); then
    printf 'omarchy_m_test: FAIL (missing=no_installed_package_dir_found)\n'
    issues=$((issues + 1))
  else
    printf 'omarchy_m_test: INFO (missing=no_installed_package_dir_found)\n'
  fi
else
  for dir in "${pkg_dirs[@]}"; do
    schema_path="$dir/gpu_native/report.schema.json"
    bench_path="$dir/gpu_benchmark.py"
    launcher_path="$dir/gpu_native/launcher.py"

    schema_state=$(check_report_schema "$schema_path")
    if [[ $schema_state == "ok" ]]; then
      emit_cli_status "report_schema" "ok" "path=$schema_path tool_name=omarchy-m-test,lab"
    else
      emit_cli_status "report_schema" "$schema_state" "path=$schema_path reason=$schema_state"
    fi

    bench_state=$(check_gpu_benchmark_py "$bench_path")
    if [[ $bench_state == "ok" ]]; then
      emit_cli_status "gpu_benchmark_py" "ok" "path=$bench_path ac_preflight=yes schema_errors=concrete"
    else
      emit_cli_status "gpu_benchmark_py" "$bench_state" "path=$bench_path reason=$bench_state"
    fi

    launcher_state=$(check_launcher_py "$launcher_path")
    if [[ $launcher_state == "ok" ]]; then
      emit_cli_status "launcher_py" "ok" "path=$launcher_path desktop_ac=yes"
    else
      emit_cli_status "launcher_py" "$launcher_state" "path=$launcher_path reason=$launcher_state"
    fi
  done
fi

if (( issues == 0 )); then
  printf 'result: PASS (0 issues)\n'
  exit 0
else
  printf 'result: FAIL (%d issues)\n' "$issues"
  exit 1
fi
