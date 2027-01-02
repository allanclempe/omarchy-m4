#!/bin/bash
# Read-only diagnostic and readiness audit for automatic keyboard backlighting
# from the ambient light sensor (IIO ALS + *kbd_backlight* LED + daemon/session
# prerequisites) on Apple Silicon Macs running Omarchy (M5 Pro J714s, M4 Max
# J616c, M1-M5; OMS-90, JOURNEY-M5 M5.20).
#
# Never runs sudo, never writes to /sys/class/leds/*/brightness, and never
# mutates systemd units or runtime state.
#
# Checks:
#   1. Board / SoC identity from device-tree compatible
#   2. Ambient light sensor (IIO ALS, in_illuminance_input / raw+scale, lux curve)
#   3. Keyboard backlight LED (*kbd_backlight*, bare vs prefixed, brightnessctl)
#   4. Omarchy keyboard-auto daemon (omarchy-brightness-keyboard-auto + user unit + toggle)
#   5. Aurora keyboard-auto fallback (aurora-kbd-light.service + display-light conflict)
#   6. Combined automatic keyboard-backlight verdict (--require-auto-active gate)
#   7. wluma / omarchy-brightness-auto screen-only status
#   8. Runtime & session prerequisites (apple-silicon, lid, lock helper, user env, logind, flock)
#   9. Installed omarchy-m-test compatibility (#70 prefixed LED, #91 aurora-kbd-light)
#
# Usage:
#   bash tools/als-kbd-backlight-check.sh \
#     [--dt-dir PATH] [--iio-dir PATH] [--leds-dir PATH] \
#     [--auto-bin PATH] [--kbd-bin PATH] [--unit-path PATH] [--wants-path PATH] \
#     [--user-config-dir PATH] [--user-state-dir PATH] [--off-toggle-path PATH] \
#     [--omarchy-m-test-dir PATH] [--systemctl-bin PATH] [--brightnessctl-bin PATH] \
#     [--apple-silicon-bin PATH] [--lid-closed-bin PATH] \
#     [--session-locked-bin PATH] [--busctl-bin PATH] \
#     [--hardware-only] [--require-auto-active]
#
# Exit codes:
#   0  all checks passed (warnings allowed)
#   1  one or more checks failed
#   2  usage error or unreadable explicit input
set -euo pipefail

dt_dir=${DT_DIR:-/proc/device-tree}
iio_dir=${OMARCHY_IIO_DEVICES_DIR:-/sys/bus/iio/devices}
leds_dir=${OMARCHY_LEDS_DIR:-/sys/class/leds}
auto_bin=${AUTO_BIN:-/usr/bin/omarchy-brightness-keyboard-auto}
auto_bin_explicit=0
[[ -n ${AUTO_BIN:-} ]] && auto_bin_explicit=1
kbd_bin=${KBD_BIN:-/usr/bin/omarchy-brightness-keyboard}
unit_path=${AUTO_UNIT_PATH:-/usr/lib/systemd/user/omarchy-brightness-keyboard-auto.service}
wants_path=${AUTO_WANTS_PATH:-/usr/lib/systemd/user/graphical-session.target.wants/omarchy-brightness-keyboard-auto.service}
user_config_dir=${USER_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}}
user_config_explicit=0
[[ -n ${USER_CONFIG_DIR:-} ]] && user_config_explicit=1
user_state_dir=${USER_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}}
user_state_explicit=0
[[ -n ${USER_STATE_DIR:-} ]] && user_state_explicit=1
off_toggle_path=${OFF_TOGGLE_PATH:-}
mtest_dir=${OMARCHY_M_TEST_DIR:-}
mtest_dir_explicit=0
[[ -n $mtest_dir ]] && mtest_dir_explicit=1

systemctl_bin=${SYSTEMCTL_BIN:-systemctl}
brightnessctl_bin=${BRIGHTNESSCTL_BIN:-brightnessctl}
apple_silicon_bin=${APPLE_SILICON_BIN:-omarchy-hw-apple-silicon}
lid_closed_bin=${LID_CLOSED_BIN:-omarchy-hw-laptop-closed}
session_locked_bin=${SESSION_LOCKED_BIN:-omarchy-hyprland-session-locked}
busctl_bin=${BUSCTL_BIN:-busctl}

hardware_only=0
require_auto_active=0

DARK_LUX=8
BRIGHT_LUX=180
DARK_DEFAULT_PERCENT=25

usage() {
  cat >&2 <<'EOF'
usage: als-kbd-backlight-check.sh [--dt-dir PATH] [--iio-dir PATH] [--leds-dir PATH]
         [--auto-bin PATH] [--kbd-bin PATH] [--unit-path PATH] [--wants-path PATH]
         [--user-config-dir PATH] [--user-state-dir PATH] [--off-toggle-path PATH]
         [--omarchy-m-test-dir PATH] [--systemctl-bin PATH] [--brightnessctl-bin PATH]
         [--apple-silicon-bin PATH] [--lid-closed-bin PATH]
         [--session-locked-bin PATH] [--busctl-bin PATH]
         [--hardware-only] [--require-auto-active]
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
    --wants-path)
      (($# >= 2)) || usage
      wants_path=$2
      shift
      ;;
    --user-config-dir)
      (($# >= 2)) || usage
      user_config_dir=$2
      user_config_explicit=1
      shift
      ;;
    --user-state-dir)
      (($# >= 2)) || usage
      user_state_dir=$2
      user_state_explicit=1
      shift
      ;;
    --off-toggle-path)
      (($# >= 2)) || usage
      off_toggle_path=$2
      shift
      ;;
    --omarchy-m-test-dir)
      (($# >= 2)) || usage
      mtest_dir=$2
      mtest_dir_explicit=1
      shift
      ;;
    --systemctl-bin)
      (($# >= 2)) || usage
      systemctl_bin=$2
      shift
      ;;
    --brightnessctl-bin)
      (($# >= 2)) || usage
      brightnessctl_bin=$2
      shift
      ;;
    --apple-silicon-bin)
      (($# >= 2)) || usage
      apple_silicon_bin=$2
      shift
      ;;
    --lid-closed-bin)
      (($# >= 2)) || usage
      lid_closed_bin=$2
      shift
      ;;
    --session-locked-bin)
      (($# >= 2)) || usage
      session_locked_bin=$2
      shift
      ;;
    --busctl-bin)
      (($# >= 2)) || usage
      busctl_bin=$2
      shift
      ;;
    --hardware-only)
      hardware_only=1
      ;;
    --require-auto-active)
      require_auto_active=1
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

if (( hardware_only && require_auto_active )); then
  printf 'als-kbd-backlight-check: --hardware-only and --require-auto-active are mutually exclusive\n' >&2
  exit 2
fi

dt_dir=${dt_dir%/}
iio_dir=${iio_dir%/}
leds_dir=${leds_dir%/}
user_config_dir=${user_config_dir%/}
user_state_dir=${user_state_dir%/}

# Match #142's unit ConditionPathExists=!%h/.local/state/omarchy/toggles/keyboard-light-auto-off
# regardless of XDG_STATE_HOME, unless --off-toggle-path or explicit --user-state-dir was given.
if [[ -z $off_toggle_path ]]; then
  if (( user_state_explicit )); then
    off_toggle_path="$user_state_dir/omarchy/toggles/keyboard-light-auto-off"
  else
    off_toggle_path="$HOME/.local/state/omarchy/toggles/keyboard-light-auto-off"
  fi
fi

if (( mtest_dir_explicit )) && [[ ! -d $mtest_dir ]]; then
  printf 'als-kbd-backlight-check: omarchy-m-test dir unreadable (%s)\n' "$mtest_dir" >&2
  exit 2
fi

fails=0
warns=0

add_fail() { fails=$((fails + 1)); }
add_warn() { warns=$((warns + 1)); }

run_with_timeout() {
  local secs=$1
  shift
  if command -v timeout >/dev/null 2>&1; then
    timeout "$secs" "$@"
  else
    "$@"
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

# Read dark_percent from omarchy-brightness-keyboard-auto's state file (or default 25 %).
dark_percent=$DARK_DEFAULT_PERCENT
state_file="$user_state_dir/omarchy/keyboard-light-auto"
state_source="default"
if [[ -r $state_file ]]; then
  saved_dark=""
  saved_auto=""
  read -r saved_dark saved_auto <"$state_file" 2>/dev/null || true
  if [[ $saved_dark =~ ^(100|[1-9][0-9]?)$ ]]; then
    dark_percent=$saved_dark
    state_source="state"
  fi
fi

lux_to_percent() {
  local lux=$(( 10#$1 ))
  (( lux < 0 )) && lux=0
  if (( lux <= DARK_LUX )); then
    printf '%d\n' "$dark_percent"
  elif (( lux >= BRIGHT_LUX )); then
    printf '0\n'
  else
    printf '%d\n' $(( (dark_percent * (BRIGHT_LUX - lux)) / (BRIGHT_LUX - DARK_LUX) ))
  fi
}

# --- 1. Board / SoC identity ---
board_compat=$(read_compat_list "$dt_dir/compatible" || true)
if [[ -n $board_compat ]]; then
  printf 'board: PASS (compatible=%s)\n' "$board_compat"
else
  printf 'board: WARN (missing=%s/compatible)\n' "$dt_dir"
  add_warn
fi

# --- 2. Ambient light sensor (IIO ALS) ---
als_dev=""
als_name=""
als_channel=""
als_path=""
als_compat=""
als_raw=""
als_scale=""
als_scaled_lux=""
als_lux_int=""
als_colortemp=""

find_als_device() {
  local d name
  shopt -s nullglob
  local -a devices=("$iio_dir"/iio:device*)
  shopt -u nullglob

  # Prefer an IIO device whose name contains "als" (skipping aop-sensors-als-temp and aop-sensors-las).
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
    # Match #142's read_lux(): evaluate expected_kbd_pct directly from the channel file.
    if [[ $als_raw =~ ^\.[0-9]+$ ]]; then
      als_lux_int=0
    else
      als_lux_int=${als_raw%%.*}
    fi
    expected_pct=$(lux_to_percent "$als_lux_int")
    extra_als=""
    if [[ $als_channel == "in_illuminance_raw" && -r $iio_dir/$als_dev/in_illuminance_scale ]]; then
      als_scale=$(read_first_line "$iio_dir/$als_dev/in_illuminance_scale" || true)
      als_scale=${als_scale//[[:space:]]/}
      if [[ $als_scale =~ ^(\.[0-9]+|[0-9]+(\.[0-9]+)?)$ ]]; then
        als_scaled_lux=$(awk -v r="$als_raw" -v s="$als_scale" 'BEGIN { printf "%.3f\n", r * s }')
        extra_als+=" scaled_lux=$als_scaled_lux scale=$als_scale"
        if awk -v s="$als_scale" 'BEGIN { exit ((s + 0) != 1 ? 0 : 1) }'; then
          extra_als+=" note=scale_ignored_by_142"
        fi
      else
        extra_als+=" scale=invalid"
      fi
    fi
    [[ -n $als_colortemp ]] && extra_als+=" colortemp_k=$als_colortemp"
    printf 'als: PASS (device=%s name=%s compatible=%s channel=%s lux=%s expected_kbd_pct=%s%% dark_end=%s%%[%s]%s)\n' \
      "$als_dev" "$als_name" "$als_compat" "$als_channel" "$als_raw" "$expected_pct" "$dark_percent" "$state_source" "$extra_als"
  else
    printf 'als: FAIL (device=%s name=%s channel=%s value=%s reason=unreadable_or_non_numeric)\n' \
      "$als_dev" "$als_name" "$als_channel" "${als_raw:-empty}"
    add_fail
  fi
else
  printf 'als: FAIL (no readable IIO ambient light sensor under %s)\n' "$iio_dir"
  add_fail
fi

# --- 3. Keyboard backlight LED (*kbd_backlight*) ---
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

brightnessctl_state="missing"
if command -v "$brightnessctl_bin" >/dev/null 2>&1; then
  brightnessctl_state="ok"
fi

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
    printf 'kbd_led: PASS (name=%s naming=%s brightness=%s/%s pct=%s%% trigger=%s brightnessctl=%s)\n' \
      "$kbd_led_name" "$kbd_naming" "$kbd_brightness" "$kbd_max_brightness" "$kbd_pct" "$kbd_trigger" "$brightnessctl_state"
  else
    printf 'kbd_led: FAIL (name=%s brightness=%s max_brightness=%s reason=invalid_sysfs_values)\n' \
      "$kbd_led_name" "${kbd_brightness:-empty}" "${kbd_max_brightness:-empty}"
    add_fail
  fi
else
  printf 'kbd_led: FAIL (no *kbd_backlight* LED under %s)\n' "$leds_dir"
  add_fail
fi

# --- 4. Omarchy automatic keyboard-backlight daemon (omacom/omarchy-mac-pkgs#142) ---
resolved_auto_bin=""
if [[ -x $auto_bin ]]; then
  resolved_auto_bin=$auto_bin
elif (( ! auto_bin_explicit )); then
  resolved_auto_bin=$(command -v omarchy-brightness-keyboard-auto 2>/dev/null || true)
fi

auto_bin_state="missing"
if [[ -n $resolved_auto_bin && -x $resolved_auto_bin ]]; then
  if OMARCHY_IIO_DEVICES_DIR="$iio_dir" OMARCHY_LEDS_DIR="$leds_dir" run_with_timeout 5 "$resolved_auto_bin" --available >/dev/null 2>&1; then
    auto_bin_state="available"
  else
    auto_bin_state="unavailable"
  fi
fi

unit_name="omarchy-brightness-keyboard-auto.service"
unit_file_present="no"
[[ -f $unit_path ]] && unit_file_present="yes"
wants_link_present="no"
[[ -L $wants_path ]] && wants_link_present="yes"

off_toggle="no"
[[ -e $off_toggle_path ]] && off_toggle="yes"

user_override="$user_config_dir/systemd/user/$unit_name"
unit_masked="no"
if [[ -L $user_override && $(readlink "$user_override" 2>/dev/null || true) == "/dev/null" ]]; then
  unit_masked="yes"
fi

om_load="unavailable"
om_enabled="unavailable"
om_active="unavailable"
om_sub="unavailable"

if command -v "$systemctl_bin" >/dev/null 2>&1; then
  show_out=$(run_with_timeout 5 "$systemctl_bin" --user show "$unit_name" \
    --property=LoadState,UnitFileState,ActiveState,SubState 2>/dev/null || true)
  if [[ -n $show_out ]]; then
    while IFS='=' read -r key val; do
      case $key in
        LoadState) om_load=${val:-unknown} ;;
        UnitFileState) om_enabled=${val:-unknown} ;;
        ActiveState) om_active=${val:-unknown} ;;
        SubState) om_sub=${val:-unknown} ;;
      esac
    done <<<"$show_out"
  fi
fi

if [[ $om_load == "masked" || $om_enabled == masked* ]]; then
  unit_masked="yes"
fi

omarchy_auto_ok=0
if [[ $auto_bin_state == "available" && $om_active == "active" && $off_toggle == "no" ]]; then
  omarchy_auto_ok=1
  printf 'auto_omarchy: PASS (bin=%s unit_file=%s wants=%s load=%s enabled=%s active=%s sub=%s off_toggle=%s masked=%s)\n' \
    "$auto_bin_state" "$unit_file_present" "$wants_link_present" "$om_load" "$om_enabled" "$om_active" "$om_sub" "$off_toggle" "$unit_masked"
else
  printf 'auto_omarchy: INFO (bin=%s unit_file=%s wants=%s load=%s enabled=%s active=%s sub=%s off_toggle=%s masked=%s)\n' \
    "$auto_bin_state" "$unit_file_present" "$wants_link_present" "$om_load" "$om_enabled" "$om_active" "$om_sub" "$off_toggle" "$unit_masked"
fi

# --- 5. Aurora keyboard-backlight fallback daemon (aurora-silicon/kbd-light, maclab#91) ---
aurora_load="unavailable"
aurora_active="unavailable"
aurora_display_active="unavailable"
if command -v "$systemctl_bin" >/dev/null 2>&1; then
  show_out=$(run_with_timeout 5 "$systemctl_bin" show aurora-kbd-light.service --property=LoadState,ActiveState 2>/dev/null || true)
  if [[ -n $show_out ]]; then
    while IFS='=' read -r key val; do
      case $key in
        LoadState) aurora_load=${val:-unknown} ;;
        ActiveState) aurora_active=${val:-unknown} ;;
      esac
    done <<<"$show_out"
  fi
  show_out=$(run_with_timeout 5 "$systemctl_bin" --user show aurora-display-light.service --property=ActiveState 2>/dev/null || true)
  if [[ -n $show_out ]]; then
    while IFS='=' read -r key val; do
      case $key in
        ActiveState) aurora_display_active=${val:-unknown} ;;
      esac
    done <<<"$show_out"
  fi
fi

aurora_auto_ok=0
if [[ $aurora_load == "loaded" && $aurora_active == "active" ]]; then
  aurora_auto_ok=1
  printf 'auto_aurora: PASS (unit=aurora-kbd-light.service load=%s active=%s display_light=%s)\n' \
    "$aurora_load" "$aurora_active" "$aurora_display_active"
else
  printf 'auto_aurora: INFO (unit=aurora-kbd-light.service load=%s active=%s display_light=%s)\n' \
    "$aurora_load" "$aurora_active" "$aurora_display_active"
fi

# --- 6. Combined automatic keyboard-backlight verdict ---
if (( hardware_only )); then
  provider="none"
  if (( omarchy_auto_ok && aurora_auto_ok )); then
    provider="both"
  elif (( omarchy_auto_ok )); then
    provider="omarchy-brightness-keyboard-auto"
  elif (( aurora_auto_ok )); then
    provider="aurora-kbd-light"
  fi
  printf 'auto_daemon: INFO (provider=%s hardware_only=yes)\n' "$provider"
elif (( omarchy_auto_ok && aurora_auto_ok )); then
  printf 'auto_daemon: WARN (both omarchy-brightness-keyboard-auto.service and aurora-kbd-light.service are active; disable one to avoid competing writes)\n'
  add_warn
elif (( omarchy_auto_ok )); then
  printf 'auto_daemon: PASS (provider=omarchy-brightness-keyboard-auto)\n'
elif (( aurora_auto_ok )); then
  printf 'auto_daemon: PASS (provider=aurora-kbd-light)\n'
else
  reason="no_daemon_installed_awaiting_omarchy_mac_pkgs_142"
  if [[ $off_toggle == "yes" ]]; then
    reason="disabled_by_off_toggle"
  elif [[ $unit_masked == "yes" ]]; then
    reason="unit_masked"
  elif [[ $auto_bin_state == "available" && $om_load == "loaded" ]]; then
    reason="omarchy_unit_not_active:$om_active"
  elif [[ $auto_bin_state == "available" && $om_load == "unavailable" ]]; then
    reason="user_systemd_unavailable"
  elif [[ $auto_bin_state == "available" ]]; then
    reason="omarchy_unit_not_loaded:$om_load"
  elif [[ $auto_bin_state == "unavailable" ]]; then
    reason="omarchy_auto_available_failed"
  elif [[ $aurora_load == "loaded" ]]; then
    reason="aurora_unit_not_active:$aurora_active"
  fi
  if (( require_auto_active )); then
    printf 'auto_daemon: FAIL (provider=none reason=%s)\n' "$reason"
    add_fail
  else
    printf 'auto_daemon: WARN (provider=none reason=%s)\n' "$reason"
    add_warn
  fi
fi

# --- 7. wluma / omarchy-brightness-auto screen-only status ---
wluma_active="unavailable"
wluma_enabled="unavailable"
if command -v "$systemctl_bin" >/dev/null 2>&1; then
  show_out=$(run_with_timeout 5 "$systemctl_bin" --user show wluma.service --property=UnitFileState,ActiveState 2>/dev/null || true)
  if [[ -n $show_out ]]; then
    while IFS='=' read -r key val; do
      case $key in
        UnitFileState) wluma_enabled=${val:-unknown} ;;
        ActiveState) wluma_active=${val:-unknown} ;;
      esac
    done <<<"$show_out"
  fi
fi
wluma_cfg="$user_config_dir/wluma/config.toml"
wluma_kbd="no_config"
if [[ -r $wluma_cfg ]]; then
  if awk '
    /^\[\[keyboard\]\]/ { in_kbd=1; next }
    /^\[/ { in_kbd=0 }
    in_kbd && /^[[:space:]]*enabled[[:space:]]*=[[:space:]]*false([[:space:]]|#|$)/ { found=1 }
    END { exit(found ? 0 : 1) }
  ' "$wluma_cfg"; then
    wluma_kbd="disabled_by_config"
  else
    wluma_kbd="enabled_or_default"
  fi
fi
if (( ! hardware_only )) && [[ $wluma_active == "active" && $aurora_display_active == "active" ]]; then
  printf 'wluma_screen_auto: WARN (wluma=%s enabled=%s config_kbd=%s conflict=aurora-display-light.service_also_active)\n' \
    "$wluma_active" "$wluma_enabled" "$wluma_kbd"
  add_warn
else
  printf 'wluma_screen_auto: INFO (wluma=%s enabled=%s config_kbd=%s note=screen_only_in_omarchy_brightness_auto)\n' \
    "$wluma_active" "$wluma_enabled" "$wluma_kbd"
fi

# --- 8. Runtime & session prerequisites for omarchy-brightness-keyboard-auto (#142) ---
if (( hardware_only )); then
  printf 'runtime_prereqs: INFO (skipped hardware_only=yes)\n'
else
  prereq_warns=()
  if (( EUID == 0 && ! user_config_explicit && ! user_state_explicit )) && [[ $om_load == "unavailable" ]]; then
    prereq_warns+=("running_as_root_use_runuser_for_user_session")
  fi

  apple_state="missing"
  if command -v "$apple_silicon_bin" >/dev/null 2>&1; then
    if run_with_timeout 5 "$apple_silicon_bin" >/dev/null 2>&1; then
      apple_state="ok"
    else
      apple_state="false"
      prereq_warns+=("omarchy-hw-apple-silicon=false")
    fi
  else
    prereq_warns+=("omarchy-hw-apple-silicon=missing")
  fi

  lid_state="missing"
  if command -v "$lid_closed_bin" >/dev/null 2>&1; then
    if run_with_timeout 5 "$lid_closed_bin" >/dev/null 2>&1; then
      lid_state="closed"
    else
      lid_state="open"
    fi
  else
    prereq_warns+=("omarchy-hw-laptop-closed=missing")
  fi

  lock_state="missing"
  if command -v "$session_locked_bin" >/dev/null 2>&1; then
    rc=0
    run_with_timeout 2 "$session_locked_bin" >/dev/null 2>&1 || rc=$?
    case $rc in
      0) lock_state="locked" ;;
      1) lock_state="unlocked" ;;
      124)
        lock_state="undetermined:timeout"
        prereq_warns+=("session-locked=timeout")
        ;;
      *)
        lock_state="undetermined:$rc"
        prereq_warns+=("session-locked=rc_$rc")
        ;;
    esac
  else
    prereq_warns+=("omarchy-hyprland-session-locked=missing")
  fi

  user_wayland="unknown"
  user_hypr="unknown"
  if command -v "$systemctl_bin" >/dev/null 2>&1; then
    env_out=$(run_with_timeout 5 "$systemctl_bin" --user show-environment 2>/dev/null || true)
    if [[ -n $env_out ]]; then
      user_wayland="missing"
      user_hypr="missing"
      while IFS='=' read -r k v; do
        case $k in
          WAYLAND_DISPLAY) [[ -n $v ]] && user_wayland="set" ;;
          HYPRLAND_INSTANCE_SIGNATURE) [[ -n $v ]] && user_hypr="set" ;;
        esac
      done <<<"$env_out"
      [[ $user_wayland == "set" ]] || prereq_warns+=("user_env_WAYLAND_DISPLAY=missing")
      [[ $user_hypr == "set" ]] || prereq_warns+=("user_env_HYPRLAND_INSTANCE_SIGNATURE=missing")
    fi
  fi

  seat_state="unknown"
  if command -v "$busctl_bin" >/dev/null 2>&1; then
    seat_out=$(run_with_timeout 5 "$busctl_bin" get-property org.freedesktop.login1 /org/freedesktop/login1/session/auto \
      org.freedesktop.login1.Session Active 2>/dev/null || true)
    if [[ $seat_out == "b true" ]]; then
      seat_state="active"
    elif [[ $seat_out == "b false" ]]; then
      seat_state="inactive"
      prereq_warns+=("logind_session_auto=inactive")
    else
      seat_state="unavailable"
    fi
  fi

  kbd_flock="missing"
  if [[ -r $kbd_bin ]]; then
    if grep -Fq '.lock' "$kbd_bin" && grep -Fq 'omarchy-brightness-keyboard-' "$kbd_bin"; then
      kbd_flock="ok"
    else
      kbd_flock="no_flock"
      prereq_warns+=("omarchy-brightness-keyboard=no_flock")
    fi
  else
    prereq_warns+=("omarchy-brightness-keyboard=missing")
  fi

  if (( ${#prereq_warns[@]} == 0 )); then
    printf 'runtime_prereqs: PASS (apple=%s lid=%s lock=%s user_wayland=%s user_hypr=%s seat=%s kbd_flock=%s)\n' \
      "$apple_state" "$lid_state" "$lock_state" "$user_wayland" "$user_hypr" "$seat_state" "$kbd_flock"
  else
    printf 'runtime_prereqs: WARN (apple=%s lid=%s lock=%s user_wayland=%s user_hypr=%s seat=%s kbd_flock=%s issues=%s)\n' \
      "$apple_state" "$lid_state" "$lock_state" "$user_wayland" "$user_hypr" "$seat_state" "$kbd_flock" "${prereq_warns[*]}"
    add_warn
  fi
fi

# --- 9. Installed omarchy-m-test compatibility (#70 prefixed LED, #91 aurora-kbd-light) ---
find_mtest_dir() {
  local -a home_eng=() home_std=() sys_eng=() sys_std=() found=()
  local cand
  shopt -s nullglob
  home_eng=("$HOME/.local/share/lab/engine/"*/omarchy-m-test/omarchy_m_test)
  home_std=("$HOME/.local/share/omarchy-m-test/omarchy_m_test")
  sys_eng=(/home/*/.local/share/lab/engine/*/omarchy-m-test/omarchy_m_test)
  sys_std=(/home/*/.local/share/omarchy-m-test/omarchy_m_test)
  shopt -u nullglob

  # Prefer the newest lab/engine/<version> copy (which `lab test` runs), then standalone.
  for group in home_eng home_std sys_eng sys_std; do
    found=()
    local -n arr="$group"
    for cand in "${arr[@]}"; do
      if [[ -d $cand && -r $cand/scripts.py && -r $cand/display.py ]]; then
        found+=("$cand")
      fi
    done
    if (( ${#found[@]} > 0 )); then
      printf '%s\n' "${found[@]}" | sort -V | tail -n1
      return 0
    fi
  done
  return 1
}

if (( hardware_only )); then
  printf 'omarchy_m_test: INFO (skipped hardware_only=yes)\n'
else
  if [[ -z $mtest_dir ]]; then
    mtest_dir=$(find_mtest_dir || true)
  fi

  if [[ -n $mtest_dir && -r $mtest_dir/scripts.py && -r $mtest_dir/display.py ]]; then
    has_prefixed_fix="no"
    if grep -Fq '_has_named_kbd_backlight' "$mtest_dir/scripts.py" &&
       grep -Eq '["'\'']kbd_backlight["'\''][[:space:]]+in[[:space:]]+name\b' "$mtest_dir/display.py"; then
      has_prefixed_fix="yes"
    fi
    has_aurora_fix="no"
    if grep -Fq 'aurora-kbd-light.service' "$mtest_dir/scripts.py"; then
      has_aurora_fix="yes"
    fi
    mtest_issues=()
    if [[ $kbd_naming == "prefixed" && $has_prefixed_fix == "no" ]]; then
      mtest_issues+=("prefixed_led_needs_maclab_70")
    fi
    if (( aurora_auto_ok && ! omarchy_auto_ok )) && [[ $has_aurora_fix == "no" ]]; then
      mtest_issues+=("aurora_service_needs_maclab_91")
    fi
    if (( ${#mtest_issues[@]} == 0 )); then
      printf 'omarchy_m_test: PASS (led_naming=%s prefixed_fix=%s aurora_fix=%s)\n' \
        "$kbd_naming" "$has_prefixed_fix" "$has_aurora_fix"
    else
      printf 'omarchy_m_test: WARN (led_naming=%s prefixed_fix=%s aurora_fix=%s issues=%s)\n' \
        "$kbd_naming" "$has_prefixed_fix" "$has_aurora_fix" "${mtest_issues[*]}"
      add_warn
    fi
  else
    printf 'omarchy_m_test: INFO (not_installed)\n'
  fi
fi

if (( fails == 0 )); then
  printf 'result: PASS (%d fail, %d warn)\n' "$fails" "$warns"
  exit 0
else
  printf 'result: FAIL (%d fail, %d warn)\n' "$fails" "$warns"
  exit 1
fi
