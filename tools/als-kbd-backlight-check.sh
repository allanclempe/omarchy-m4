#!/bin/bash
# Read-only diagnostic check for the ambient light sensor (IIO ALS), keyboard
# backlight LED (*kbd_backlight*), and the automatic keyboard-backlight loop
# (omarchy-brightness-keyboard-auto and its user systemd service) (OMS-66,
# JOURNEY 9.113).
#
# Never runs sudo, never writes to /sys/class/leds/*/brightness, and never
# mutates systemd units or runtime state.
#
# Usage:
#   bash tools/als-kbd-backlight-check.sh \
#     [--iio-dir PATH] [--leds-dir PATH] \
#     [--auto-bin PATH] [--kbd-bin PATH] [--unit-path PATH] \
#     [--user-config-dir PATH] [--systemctl-bin PATH] \
#     [--hardware-only] [--require-manual-handoff]
#
# Exit codes:
#   0  all required checks pass
#   1  one or more required checks failed
#   2  usage error
set -euo pipefail

iio_dir=${OMARCHY_IIO_DEVICES_DIR:-/sys/bus/iio/devices}
leds_dir=${OMARCHY_LEDS_DIR:-/sys/class/leds}
auto_bin=${AUTO_BIN:-/usr/bin/omarchy-brightness-keyboard-auto}
auto_bin_explicit=0
[[ -n ${AUTO_BIN:-} ]] && auto_bin_explicit=1
kbd_bin=${KBD_BIN:-/usr/bin/omarchy-brightness-keyboard}
unit_path=${AUTO_UNIT_PATH:-/usr/lib/systemd/user/omarchy-brightness-keyboard-auto.service}
user_config_dir=${USER_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}}
systemctl_bin=${SYSTEMCTL_BIN:-systemctl}
hardware_only=0
require_manual_handoff=0

DARK_LUX=8
BRIGHT_LUX=180

usage() {
  cat >&2 <<'EOF'
usage: als-kbd-backlight-check.sh [--iio-dir PATH] [--leds-dir PATH]
         [--auto-bin PATH] [--kbd-bin PATH] [--unit-path PATH]
         [--user-config-dir PATH] [--systemctl-bin PATH]
         [--hardware-only] [--require-manual-handoff]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --iio-dir)
      (($# >= 2)) || usage
      iio_dir=$2
      shift
      ;;
    --leds-dir)
      (($# >= 2)) || usage
      leds_dir=$2
      shift
      ;;
    --auto-bin)
      (($# >= 2)) || usage
      auto_bin=$2
      auto_bin_explicit=1
      shift
      ;;
    --kbd-bin)
      (($# >= 2)) || usage
      kbd_bin=$2
      shift
      ;;
    --unit-path)
      (($# >= 2)) || usage
      unit_path=$2
      shift
      ;;
    --user-config-dir)
      (($# >= 2)) || usage
      user_config_dir=$2
      shift
      ;;
    --systemctl-bin)
      (($# >= 2)) || usage
      systemctl_bin=$2
      shift
      ;;
    --hardware-only)
      hardware_only=1
      ;;
    --require-manual-handoff)
      require_manual_handoff=1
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

lux_to_percent() {
  local lux=$(( 10#$1 ))
  (( lux < 0 )) && lux=0
  if (( lux <= DARK_LUX )); then
    printf '100\n'
  elif (( lux >= BRIGHT_LUX )); then
    printf '0\n'
  else
    printf '%d\n' $(( (100 * (BRIGHT_LUX - lux)) / (BRIGHT_LUX - DARK_LUX) ))
  fi
}

read_first_line() {
  local path=$1 line=""
  [[ -r $path ]] || return 1
  IFS= read -r line <"$path" || [[ -n $line ]] || return 1
  printf '%s' "$line"
}

read_compat_list() {
  local path=$1 raw=""
  [[ -r $path ]] || return 1
  raw=$(tr '\0' ',' <"$path" 2>/dev/null || true)
  raw=${raw%,}
  [[ -n $raw ]] || return 1
  printf '%s' "$raw"
}

extract_active_trigger() {
  local raw=$1 token=""
  for token in $raw; do
    if [[ $token == \[*\] ]]; then
      token=${token#\[}
      token=${token%\]}
      printf '%s' "$token"
      return 0
    fi
  done
  printf 'unknown'
}

# --- 1. Ambient light sensor (IIO ALS) ---
als_dev=""
als_name=""
als_channel=""
als_path=""
als_compat=""
als_raw=""
als_scale=""
als_lux=""
als_lux_int=""
als_colortemp=""

find_als_device() {
  local d name
  shopt -s nullglob
  local -a devices=("$iio_dir"/iio:device*)
  shopt -u nullglob

  # Prefer an IIO device whose name contains "als" (skipping non-illuminance
  # sibling nodes like aop-sensors-als-temp and non-ALS nodes like aop-sensors-las).
  for d in "${devices[@]}"; do
    [[ -r $d/name ]] || continue
    name=$(read_first_line "$d/name" || true)
    [[ ${name,,} == *als* ]] || continue
    if [[ -r $d/in_illuminance_input ]]; then
      als_dev=$(basename "$d")
      als_name=$name
      als_channel="in_illuminance_input"
      als_path="$d/in_illuminance_input"
      return 0
    fi
    if [[ -r $d/in_illuminance_raw ]]; then
      als_dev=$(basename "$d")
      als_name=$name
      als_channel="in_illuminance_raw"
      als_path="$d/in_illuminance_raw"
      return 0
    fi
  done

  for d in "${devices[@]}"; do
    if [[ -r $d/in_illuminance_input ]]; then
      als_dev=$(basename "$d")
      als_name=$(read_first_line "$d/name" || printf 'unknown')
      als_channel="in_illuminance_input"
      als_path="$d/in_illuminance_input"
      return 0
    fi
    if [[ -r $d/in_illuminance_raw ]]; then
      als_dev=$(basename "$d")
      als_name=$(read_first_line "$d/name" || printf 'unknown')
      als_channel="in_illuminance_raw"
      als_path="$d/in_illuminance_raw"
      return 0
    fi
  done
  return 1
}

if find_als_device; then
  als_compat=$(read_compat_list "$iio_dir/$als_dev/of_node/compatible" || printf 'none')
  als_colortemp=$(read_first_line "$iio_dir/$als_dev/in_colortemp_input" || true)
  als_colortemp=${als_colortemp//[[:space:]]/}
  als_raw=$(read_first_line "$als_path" || true)
  als_raw=${als_raw//[[:space:]]/}

  if [[ $als_raw =~ ^(\.[0-9]+|[0-9]+(\.[0-9]+)?)$ ]]; then
    als_lux=$als_raw
    if [[ $als_channel == "in_illuminance_raw" && -r $iio_dir/$als_dev/in_illuminance_scale ]]; then
      als_scale=$(read_first_line "$iio_dir/$als_dev/in_illuminance_scale" || true)
      als_scale=${als_scale//[[:space:]]/}
      if [[ $als_scale =~ ^(\.[0-9]+|[0-9]+(\.[0-9]+)?)$ ]]; then
        als_lux=$(awk -v r="$als_raw" -v s="$als_scale" 'BEGIN { printf "%.3f\n", r * s }')
      else
        als_scale="invalid"
      fi
    fi
    if [[ $als_lux =~ ^\.[0-9]+$ ]]; then
      als_lux_int=0
    else
      als_lux_int=${als_lux%%.*}
    fi
    expected_pct=$(lux_to_percent "$als_lux_int")
    extra_als=""
    [[ -n $als_scale ]] && extra_als+=" scale=$als_scale"
    [[ -n $als_colortemp ]] && extra_als+=" colortemp_k=$als_colortemp"
    printf 'als: PASS (device=%s name=%s compatible=%s channel=%s lux=%s expected_kbd_pct=%s%%%s)\n' \
      "$als_dev" "$als_name" "$als_compat" "$als_channel" "$als_lux" "$expected_pct" "$extra_als"
  else
    printf 'als: FAIL (device=%s name=%s channel=%s value=%s reason=unreadable_or_non_numeric)\n' \
      "$als_dev" "$als_name" "$als_channel" "${als_raw:-empty}"
    issues=$((issues + 1))
  fi
else
  printf 'als: FAIL (no readable IIO ambient light sensor under %s)\n' "$iio_dir"
  issues=$((issues + 1))
fi

# --- 2. Keyboard backlight LED (*kbd_backlight*) ---
kbd_led_path=""
kbd_led_name=""
kbd_brightness=""
kbd_max_brightness=""
kbd_trigger="unknown"
kbd_naming="none"

find_kbd_led() {
  local candidate
  if [[ -e $leds_dir/kbd_backlight/brightness && -r $leds_dir/kbd_backlight/max_brightness ]]; then
    kbd_led_path="$leds_dir/kbd_backlight"
    kbd_led_name="kbd_backlight"
    kbd_naming="legacy"
    return 0
  fi
  shopt -s nullglob
  local -a candidates=("$leds_dir"/*kbd_backlight*)
  shopt -u nullglob
  for candidate in "${candidates[@]}"; do
    if [[ -e $candidate/brightness && -r $candidate/max_brightness ]]; then
      kbd_led_path=$candidate
      kbd_led_name=$(basename "$candidate")
      if [[ $kbd_led_name == "kbd_backlight" ]]; then
        kbd_naming="legacy"
      else
        kbd_naming="prefixed"
      fi
      return 0
    fi
  done
  return 1
}

if find_kbd_led; then
  kbd_brightness=$(read_first_line "$kbd_led_path/brightness" || true)
  kbd_brightness=${kbd_brightness//[[:space:]]/}
  kbd_max_brightness=$(read_first_line "$kbd_led_path/max_brightness" || true)
  kbd_max_brightness=${kbd_max_brightness//[[:space:]]/}
  if [[ -r $kbd_led_path/trigger ]]; then
    kbd_trigger=$(extract_active_trigger "$(read_first_line "$kbd_led_path/trigger" || true)")
  fi

  if [[ $kbd_brightness =~ ^[0-9]+$ && $kbd_max_brightness =~ ^[0-9]+$ ]] && (( 10#$kbd_max_brightness > 0 )); then
    kbd_pct=$(( (10#$kbd_brightness) * 100 / (10#$kbd_max_brightness) ))
    printf 'kbd_led: PASS (name=%s naming=%s brightness=%s/%s pct=%s%% trigger=%s)\n' \
      "$kbd_led_name" "$kbd_naming" "$kbd_brightness" "$kbd_max_brightness" "$kbd_pct" "$kbd_trigger"
  else
    printf 'kbd_led: FAIL (name=%s brightness=%s max_brightness=%s reason=invalid_sysfs_values)\n' \
      "$kbd_led_name" "${kbd_brightness:-empty}" "${kbd_max_brightness:-empty}"
    issues=$((issues + 1))
  fi
else
  printf 'kbd_led: FAIL (no *kbd_backlight* LED under %s)\n' "$leds_dir"
  issues=$((issues + 1))
fi

# --- 3. Auto keyboard-backlight binary ---
resolved_auto_bin=""
if [[ -x $auto_bin ]]; then
  resolved_auto_bin=$auto_bin
elif (( ! auto_bin_explicit )); then
  resolved_auto_bin=$(command -v omarchy-brightness-keyboard-auto 2>/dev/null || true)
fi

if [[ -n $resolved_auto_bin && -x $resolved_auto_bin ]]; then
  if OMARCHY_IIO_DEVICES_DIR="$iio_dir" OMARCHY_LEDS_DIR="$leds_dir" "$resolved_auto_bin" --available >/dev/null 2>&1; then
    printf 'auto_bin: PASS (path=%s available=ok)\n' "$resolved_auto_bin"
  else
    if (( hardware_only )); then
      printf 'auto_bin: INFO (path=%s available=fail hardware_only=yes)\n' "$resolved_auto_bin"
    else
      printf 'auto_bin: FAIL (path=%s available=fail)\n' "$resolved_auto_bin"
      issues=$((issues + 1))
    fi
  fi
else
  if (( hardware_only )); then
    printf 'auto_bin: INFO (missing=%s hardware_only=yes)\n' "$auto_bin"
  else
    printf 'auto_bin: FAIL (missing=%s)\n' "$auto_bin"
    issues=$((issues + 1))
  fi
fi

# --- 4. Auto keyboard-backlight user systemd service ---
unit_name="omarchy-brightness-keyboard-auto.service"
unit_file_present="no"
[[ -f $unit_path ]] && unit_file_present="yes"

user_override="$user_config_dir/systemd/user/$unit_name"
unit_masked="no"
if [[ -L $user_override && $(readlink "$user_override" 2>/dev/null || true) == "/dev/null" ]]; then
  unit_masked="yes"
fi

load_state="unavailable"
enabled_state="unavailable"
active_state="unavailable"
sub_state="unavailable"

if command -v "$systemctl_bin" >/dev/null 2>&1; then
  show_out=$("$systemctl_bin" --user show "$unit_name" \
    --property=LoadState,UnitFileState,ActiveState,SubState 2>/dev/null || true)
  if [[ -n $show_out ]]; then
    while IFS='=' read -r key val; do
      case $key in
        LoadState) load_state=${val:-unknown} ;;
        UnitFileState) enabled_state=${val:-unknown} ;;
        ActiveState) active_state=${val:-unknown} ;;
        SubState) sub_state=${val:-unknown} ;;
      esac
    done <<<"$show_out"
  fi
fi

if [[ $active_state == "active" ]]; then
  printf 'auto_service: PASS (unit=%s unit_file=%s load=%s enabled=%s active=%s sub=%s masked=%s)\n' \
    "$unit_name" "$unit_file_present" "$load_state" "$enabled_state" "$active_state" "$sub_state" "$unit_masked"
elif (( hardware_only )); then
  printf 'auto_service: INFO (unit=%s unit_file=%s load=%s enabled=%s active=%s sub=%s masked=%s hardware_only=yes)\n' \
    "$unit_name" "$unit_file_present" "$load_state" "$enabled_state" "$active_state" "$sub_state" "$unit_masked"
else
  printf 'auto_service: FAIL (unit=%s unit_file=%s load=%s enabled=%s active=%s sub=%s masked=%s)\n' \
    "$unit_name" "$unit_file_present" "$load_state" "$enabled_state" "$active_state" "$sub_state" "$unit_masked"
  issues=$((issues + 1))
fi

# --- 5. Manual keyboard-brightness handoff ---
if [[ -r $kbd_bin ]]; then
  if grep -Fq 'omarchy-brightness-keyboard-manual' "$kbd_bin"; then
    printf 'manual_handoff: PASS (path=%s records_manual_level=yes)\n' "$kbd_bin"
  elif (( require_manual_handoff )); then
    printf 'manual_handoff: FAIL (path=%s records_manual_level=no)\n' "$kbd_bin"
    issues=$((issues + 1))
  else
    printf 'manual_handoff: INFO (path=%s records_manual_level=no)\n' "$kbd_bin"
  fi
else
  if (( require_manual_handoff )); then
    printf 'manual_handoff: FAIL (missing=%s)\n' "$kbd_bin"
    issues=$((issues + 1))
  else
    printf 'manual_handoff: INFO (missing=%s)\n' "$kbd_bin"
  fi
fi

# --- 6. Optional iio-sensor-proxy (informational; direct IIO sysfs loop does not need it) ---
proxy_state="unavailable"
if command -v "$systemctl_bin" >/dev/null 2>&1; then
  proxy_state=$("$systemctl_bin" is-active iio-sensor-proxy.service 2>/dev/null || true)
  [[ -n $proxy_state ]] || proxy_state="inactive"
fi
printf 'iio_sensor_proxy: INFO (state=%s required=no)\n' "$proxy_state"

if (( issues == 0 )); then
  printf 'result: PASS (0 issues)\n'
  exit 0
else
  printf 'result: FAIL (%d issues)\n' "$issues"
  exit 1
fi
