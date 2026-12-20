#!/bin/bash
# Offline unit tests for tools/als-kbd-backlight-check.sh (OMS-90).
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
check_script="$script_dir/../als-kbd-backlight-check.sh"

pass_count=0
fail_count=0

pass() {
  pass_count=$((pass_count + 1))
  printf 'PASS: %s\n' "$1"
}

fail() {
  fail_count=$((fail_count + 1))
  printf 'FAIL: %s (%s)\n' "$1" "${2:-}" >&2
}

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ $actual == "$expected" ]]; then
    pass "$name"
  else
    fail "$name" "expected='$expected' actual='$actual'"
  fi
}

assert_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ $haystack == *"$needle"* ]]; then
    pass "$name"
  else
    fail "$name" "missing '$needle' in output"
  fi
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

make_base_fixture() {
  local dir=$1
  mkdir -p \
    "$dir/dt" \
    "$dir/iio/iio:device0" \
    "$dir/iio/iio:device1/of_node" \
    "$dir/iio/iio:device2" \
    "$dir/leds/kbd_backlight" \
    "$dir/bin" \
    "$dir/systemd/user/graphical-session.target.wants" \
    "$dir/config/systemd/user" \
    "$dir/config/wluma" \
    "$dir/state/omarchy/toggles" \
    "$dir/mtest"

  printf 'apple,j714s\0apple,t6050\0apple,arm-platform\0' >"$dir/dt/compatible"

  printf 'aop-sensors-las\n' >"$dir/iio/iio:device0/name"
  printf 'aop-sensors-als\n' >"$dir/iio/iio:device1/name"
  printf 'apple,t6050-aop-als\0apple,aop-als\0' >"$dir/iio/iio:device1/of_node/compatible"
  printf '60.827117\n' >"$dir/iio/iio:device1/in_illuminance_input"
  printf '3164.4\n' >"$dir/iio/iio:device1/in_colortemp_input"
  printf 'aop-sensors-als-temp\n' >"$dir/iio/iio:device2/name"

  printf '0\n' >"$dir/leds/kbd_backlight/brightness"
  printf '255\n' >"$dir/leds/kbd_backlight/max_brightness"
  printf '[none] kbd-scrolllock\n' >"$dir/leds/kbd_backlight/trigger"

  cat >"$dir/bin/omarchy-brightness-keyboard" <<'SH'
#!/bin/bash
saved="${XDG_RUNTIME_DIR:-/tmp}/omarchy-brightness-keyboard-$device"
exec {lock_fd}>"$saved.lock"
SH
  printf '#!/bin/bash\nexit 0\n' >"$dir/bin/brightnessctl"
  printf '#!/bin/bash\nexit 0\n' >"$dir/bin/omarchy-hw-apple-silicon"
  printf '#!/bin/bash\nexit 1\n' >"$dir/bin/omarchy-hw-laptop-closed"
  printf '#!/bin/bash\nexit 1\n' >"$dir/bin/omarchy-hyprland-session-locked"
  cat >"$dir/bin/busctl" <<'SH'
#!/bin/bash
printf 'b true\n'
SH
  cat >"$dir/bin/systemctl" <<'SH'
#!/bin/bash
if [[ $1 == "--user" && $2 == "show-environment" ]]; then
  printf 'WAYLAND_DISPLAY=wayland-1\nHYPRLAND_INSTANCE_SIGNATURE=abc123\n'
  exit 0
fi
if [[ $1 == "--user" && $2 == "show" ]]; then
  case $3 in
    omarchy-brightness-keyboard-auto.service)
      printf 'LoadState=%s\nUnitFileState=%s\nActiveState=%s\nSubState=%s\n' \
        "${OM_LOAD:-not-found}" "${OM_ENABLED:-}" "${OM_ACTIVE:-inactive}" "${OM_SUB:-dead}"
      ;;
    aurora-display-light.service)
      printf 'ActiveState=%s\n' "${AURORA_DISP_ACTIVE:-inactive}"
      ;;
    wluma.service)
      printf 'UnitFileState=%s\nActiveState=%s\n' \
        "${WLUMA_ENABLED:-disabled}" "${WLUMA_ACTIVE:-inactive}"
      ;;
  esac
  exit 0
fi
if [[ $1 == "show" && $2 == "aurora-kbd-light.service" ]]; then
  printf 'LoadState=%s\nActiveState=%s\n' "${AURORA_LOAD:-not-found}" "${AURORA_ACTIVE:-inactive}"
  exit 0
fi
exit 0
SH
  chmod +x "$dir/bin/"*

  # Unpatched omarchy-m-test (bare kbd_backlight, no aurora-kbd-light)
  printf 'KEYBOARD = "kbd_backlight"\n' >"$dir/mtest/display.py"
  printf 'KEYBOARD_AUTO = "omarchy-brightness-keyboard-auto"\n' >"$dir/mtest/scripts.py"
}

run_check() {
  local dir=$1
  shift
  bash "$check_script" \
    --dt-dir "$dir/dt" \
    --iio-dir "$dir/iio" \
    --leds-dir "$dir/leds" \
    --auto-bin "$dir/bin/omarchy-brightness-keyboard-auto" \
    --kbd-bin "$dir/bin/omarchy-brightness-keyboard" \
    --unit-path "$dir/systemd/user/omarchy-brightness-keyboard-auto.service" \
    --wants-path "$dir/systemd/user/graphical-session.target.wants/omarchy-brightness-keyboard-auto.service" \
    --user-config-dir "$dir/config" \
    --user-state-dir "$dir/state" \
    --omarchy-m-test-dir "$dir/mtest" \
    --systemctl-bin "$dir/bin/systemctl" \
    --brightnessctl-bin "$dir/bin/brightnessctl" \
    --apple-silicon-bin "$dir/bin/omarchy-hw-apple-silicon" \
    --lid-closed-bin "$dir/bin/omarchy-hw-laptop-closed" \
    --session-locked-bin "$dir/bin/omarchy-hyprland-session-locked" \
    --busctl-bin "$dir/bin/busctl" \
    "$@"
}

# --- Case 1: M5 Pro J714s baseline (hardware works, #142 not installed yet) ---
f1="$work/f1"
make_base_fixture "$f1"
out=$(run_check "$f1") && rc=0 || rc=$?
assert_eq "j714s baseline exits 0 (warnings only)" "0" "$rc"
assert_contains "j714s board compatible" "board: PASS (compatible=apple,j714s,apple,t6050,apple,arm-platform)" "$out"
assert_contains "j714s ALS skips las/temp and computes 25% curve at 60 lux" "als: PASS (device=iio:device1 name=aop-sensors-als compatible=apple,t6050-aop-als,apple,aop-als channel=in_illuminance_input lux=60.827117 expected_kbd_pct=17% dark_end=25%[default] colortemp_k=3164.4)" "$out"
assert_contains "j714s bare kbd_backlight LED" "kbd_led: PASS (name=kbd_backlight naming=legacy brightness=0/255 pct=0% trigger=none brightnessctl=ok)" "$out"
assert_contains "j714s warns awaiting #142" "auto_daemon: WARN (provider=none reason=no_daemon_installed_awaiting_omarchy_mac_pkgs_142)" "$out"
assert_contains "j714s wluma screen-only info" "wluma_screen_auto: INFO (wluma=inactive enabled=disabled config_kbd=no_config" "$out"
assert_contains "j714s runtime prereqs pass" "runtime_prereqs: PASS (apple=ok lid=open lock=unlocked user_wayland=set user_hypr=set seat=active kbd_flock=ok)" "$out"
assert_contains "j714s stock omarchy-m-test passes on bare LED" "omarchy_m_test: PASS (led_naming=legacy prefixed_fix=no aurora_fix=no)" "$out"
assert_contains "j714s summary 0 fail 1 warn" "result: PASS (0 fail, 1 warn)" "$out"

# Same baseline with --require-auto-active fails cleanly
out=$(run_check "$f1" --require-auto-active) && rc=0 || rc=$?
assert_eq "j714s baseline --require-auto-active fails" "1" "$rc"
assert_contains "j714s --require-auto-active reports FAIL" "auto_daemon: FAIL (provider=none reason=no_daemon_installed_awaiting_omarchy_mac_pkgs_142)" "$out"
assert_contains "j714s --require-auto-active summary" "result: FAIL (1 fail, 0 warn)" "$out"

# Same baseline with --hardware-only exits 0 with 0 warnings
out=$(run_check "$f1" --hardware-only) && rc=0 || rc=$?
assert_eq "j714s --hardware-only exits 0" "0" "$rc"
assert_contains "j714s --hardware-only 0 fail 0 warn" "result: PASS (0 fail, 0 warn)" "$out"

# --- Case 2: #142 omarchy-brightness-keyboard-auto installed and active with learned state ---
f2="$work/f2"
make_base_fixture "$f2"
printf '#!/bin/bash\n[[ $1 == --available ]] && exit 0\n' >"$f2/bin/omarchy-brightness-keyboard-auto"
chmod +x "$f2/bin/omarchy-brightness-keyboard-auto"
printf '[Unit]\nDescription=Test\n' >"$f2/systemd/user/omarchy-brightness-keyboard-auto.service"
ln -s ../omarchy-brightness-keyboard-auto.service \
  "$f2/systemd/user/graphical-session.target.wants/omarchy-brightness-keyboard-auto.service"
printf '50 85\n' >"$f2/state/omarchy/keyboard-light-auto"
printf '85\n' >"$f2/leds/kbd_backlight/brightness"
cat >"$f2/config/wluma/config.toml" <<'TOML'
[[output.backlight]]
name = "eDP-1"

[[keyboard]]
name = "kbd_backlight"
path = "/sys/class/leds/kbd_backlight"
enabled = false
TOML

out=$(OM_LOAD=loaded OM_ENABLED=static OM_ACTIVE=active OM_SUB=running WLUMA_ENABLED=enabled WLUMA_ACTIVE=active \
  run_check "$f2" --require-auto-active) && rc=0 || rc=$?
assert_eq "active #142 with --require-auto-active passes" "0" "$rc"
assert_contains "learned dark_end=50% used in expected_kbd_pct" "expected_kbd_pct=34% dark_end=50%[state]" "$out"
assert_contains "auto_omarchy PASS" "auto_omarchy: PASS (bin=available unit_file=yes wants=yes load=loaded enabled=static active=active sub=running off_toggle=no masked=no)" "$out"
assert_contains "auto_daemon provider=omarchy-brightness-keyboard-auto" "auto_daemon: PASS (provider=omarchy-brightness-keyboard-auto)" "$out"
assert_contains "wluma config_kbd=disabled_by_config" "wluma_screen_auto: INFO (wluma=active enabled=enabled config_kbd=disabled_by_config" "$out"
assert_contains "active #142 zero warnings" "result: PASS (0 fail, 0 warn)" "$out"

# --- Case 3: Off toggle disables #142 cleanly ---
touch "$f2/state/omarchy/toggles/keyboard-light-auto-off"
out=$(OM_LOAD=loaded OM_ENABLED=static OM_ACTIVE=inactive OM_SUB=dead \
  run_check "$f2" --require-auto-active) && rc=0 || rc=$?
assert_eq "off toggle fails --require-auto-active" "1" "$rc"
assert_contains "off toggle reported" "off_toggle=yes" "$out"
assert_contains "off toggle reason" "auto_daemon: FAIL (provider=none reason=disabled_by_off_toggle)" "$out"
rm -f "$f2/state/omarchy/toggles/keyboard-light-auto-off"

# --- Case 4: Masked user unit (via ~/.config symlink AND via runtime/etc mask reported by systemd) ---
ln -s /dev/null "$f2/config/systemd/user/omarchy-brightness-keyboard-auto.service"
out=$(OM_LOAD=masked OM_ENABLED=masked OM_ACTIVE=inactive OM_SUB=dead \
  run_check "$f2" --require-auto-active) && rc=0 || rc=$?
assert_eq "masked unit fails --require-auto-active" "1" "$rc"
assert_contains "masked reason" "auto_daemon: FAIL (provider=none reason=unit_masked)" "$out"
rm -f "$f2/config/systemd/user/omarchy-brightness-keyboard-auto.service"

# Runtime mask (no ~/.config symlink, only LoadState=masked / UnitFileState=masked-runtime)
out=$(OM_LOAD=masked OM_ENABLED=masked-runtime OM_ACTIVE=inactive OM_SUB=dead \
  run_check "$f2" --require-auto-active) && rc=0 || rc=$?
assert_eq "runtime-masked unit fails --require-auto-active" "1" "$rc"
assert_contains "runtime-masked sets masked=yes" "masked=yes" "$out"
assert_contains "runtime-masked reports unit_masked" "auto_daemon: FAIL (provider=none reason=unit_masked)" "$out"

# Installed binary but unreachable user systemd (e.g. root lab_exec) or missing unit file
out=$(OM_LOAD=unavailable OM_ENABLED=unavailable OM_ACTIVE=unavailable OM_SUB=unavailable \
  run_check "$f2" --require-auto-active) && rc=0 || rc=$?
assert_eq "available bin with unreachable user systemd fails --require-auto-active" "1" "$rc"
assert_contains "unreachable user systemd reports user_systemd_unavailable" "auto_daemon: FAIL (provider=none reason=user_systemd_unavailable)" "$out"

out=$(OM_LOAD=not-found OM_ENABLED= OM_ACTIVE=inactive OM_SUB=dead \
  run_check "$f2" --require-auto-active) && rc=0 || rc=$?
assert_eq "available bin with not-found unit fails --require-auto-active" "1" "$rc"
assert_contains "not-found unit reports omarchy_unit_not_loaded:not-found" "auto_daemon: FAIL (provider=none reason=omarchy_unit_not_loaded:not-found)" "$out"

# Custom XDG_STATE_HOME still checks $HOME/.local/state/omarchy/toggles/keyboard-light-auto-off (F9)
f_xdg="$work/f_xdg"
make_base_fixture "$f_xdg"
mkdir -p "$f_xdg/home/.local/state/omarchy/toggles" "$f_xdg/xdg-state/omarchy"
touch "$f_xdg/home/.local/state/omarchy/toggles/keyboard-light-auto-off"
printf '#!/bin/bash\n[[ $1 == --available ]] && exit 0\n' >"$f_xdg/bin/omarchy-brightness-keyboard-auto"
chmod +x "$f_xdg/bin/omarchy-brightness-keyboard-auto"
out=$(HOME="$f_xdg/home" XDG_STATE_HOME="$f_xdg/xdg-state" OM_LOAD=loaded OM_ACTIVE=inactive \
  bash "$check_script" \
    --dt-dir "$f_xdg/dt" \
    --iio-dir "$f_xdg/iio" \
    --leds-dir "$f_xdg/leds" \
    --auto-bin "$f_xdg/bin/omarchy-brightness-keyboard-auto" \
    --kbd-bin "$f_xdg/bin/omarchy-brightness-keyboard" \
    --unit-path "$f_xdg/systemd/user/omarchy-brightness-keyboard-auto.service" \
    --wants-path "$f_xdg/systemd/user/graphical-session.target.wants/omarchy-brightness-keyboard-auto.service" \
    --user-config-dir "$f_xdg/config" \
    --omarchy-m-test-dir "$f_xdg/mtest" \
    --systemctl-bin "$f_xdg/bin/systemctl" \
    --brightnessctl-bin "$f_xdg/bin/brightnessctl" \
    --apple-silicon-bin "$f_xdg/bin/omarchy-hw-apple-silicon" \
    --lid-closed-bin "$f_xdg/bin/omarchy-hw-laptop-closed" \
    --session-locked-bin "$f_xdg/bin/omarchy-hyprland-session-locked" \
    --busctl-bin "$f_xdg/bin/busctl" \
    --require-auto-active) && rc=0 || rc=$?
assert_eq "custom XDG_STATE_HOME still sees HOME off toggle" "1" "$rc"
assert_contains "custom XDG_STATE_HOME reports disabled_by_off_toggle" "auto_daemon: FAIL (provider=none reason=disabled_by_off_toggle)" "$out"

# --- Case 5: aurora-kbd-light.service active + unpatched omarchy-m-test (#91) + wluma/display-light conflict ---
f5="$work/f5"
make_base_fixture "$f5"
out=$(AURORA_LOAD=loaded AURORA_ACTIVE=active AURORA_DISP_ACTIVE=active WLUMA_ACTIVE=active WLUMA_ENABLED=enabled \
  run_check "$f5" --require-auto-active) && rc=0 || rc=$?
assert_eq "active aurora-kbd-light passes --require-auto-active (with warnings)" "0" "$rc"
assert_contains "aurora provider recognized" "auto_daemon: PASS (provider=aurora-kbd-light)" "$out"
assert_contains "display-light + wluma conflict warned" "wluma_screen_auto: WARN (wluma=active enabled=enabled config_kbd=no_config conflict=aurora-display-light.service_also_active)" "$out"
assert_contains "unpatched mtest warns maclab#91" "aurora_service_needs_maclab_91" "$out"

# With patched omarchy-m-test (#91), aurora_fix=yes and mtest passes
printf 'KEYBOARD_AUTO = "omarchy-brightness-keyboard-auto"\nAURORA = "aurora-kbd-light.service"\n' >"$f5/mtest/scripts.py"
out=$(AURORA_LOAD=loaded AURORA_ACTIVE=active AURORA_DISP_ACTIVE=inactive WLUMA_ACTIVE=inactive \
  run_check "$f5" --require-auto-active) && rc=0 || rc=$?
assert_eq "aurora-kbd-light with #91 patched passes cleanly" "0" "$rc"
assert_contains "mtest aurora_fix=yes" "omarchy_m_test: PASS (led_naming=legacy prefixed_fix=no aurora_fix=yes)" "$out"
assert_contains "aurora + #91 zero warnings" "result: PASS (0 fail, 0 warn)" "$out"

# --- Case 6: Both daemons active simultaneously -> WARN (suppressed under --hardware-only) ---
out=$(OM_LOAD=loaded OM_ACTIVE=active AURORA_LOAD=loaded AURORA_ACTIVE=active \
  run_check "$f2") && rc=0 || rc=$?
assert_eq "both daemons active exits 0 with WARN" "0" "$rc"
assert_contains "competing daemons warned" "auto_daemon: WARN (both omarchy-brightness-keyboard-auto.service and aurora-kbd-light.service are active" "$out"

out=$(OM_LOAD=loaded OM_ACTIVE=active AURORA_LOAD=loaded AURORA_ACTIVE=active AURORA_DISP_ACTIVE=active WLUMA_ACTIVE=active \
  run_check "$f2" --hardware-only) && rc=0 || rc=$?
assert_eq "--hardware-only suppresses competing daemon and wluma/mtest warnings" "0" "$rc"
assert_contains "--hardware-only yields 0 fail 0 warn even with software conflicts" "result: PASS (0 fail, 0 warn)" "$out"

# --- Case 7: Prefixed LED (M4 Max J616c apple::kbd_backlight) + raw/scale ALS + #70 check ---
f7="$work/f7"
make_base_fixture "$f7"
rm -rf "$f7/leds/kbd_backlight"
mkdir -p "$f7/leds/apple::kbd_backlight"
printf '64\n' >"$f7/leds/apple::kbd_backlight/brightness"
printf '255\n' >"$f7/leds/apple::kbd_backlight/max_brightness"
printf '[none]\n' >"$f7/leds/apple::kbd_backlight/trigger"
rm -f "$f7/iio/iio:device1/in_illuminance_input" "$f7/iio/iio:device1/in_colortemp_input"
printf '200\n' >"$f7/iio/iio:device1/in_illuminance_raw"
printf '0.25\n' >"$f7/iio/iio:device1/in_illuminance_scale"
printf 'apple,j616c\0apple,t6041\0' >"$f7/dt/compatible"

# Unrelated 'in name' in display.py must NOT falsely count as #70 patched
printf 'KEYBOARD = "kbd_backlight"\n# unrelated check: "x" in name\n' >"$f7/mtest/display.py"
out=$(run_check "$f7") && rc=0 || rc=$?
assert_eq "j616c prefixed LED exits 0" "0" "$rc"
assert_contains "j616c raw+scale matches #142 raw lux=200 -> 0% with scaled_lux note" "als: PASS (device=iio:device1 name=aop-sensors-als compatible=apple,t6050-aop-als,apple,aop-als channel=in_illuminance_raw lux=200 expected_kbd_pct=0% dark_end=25%[default] scaled_lux=50.000 scale=0.25 note=scale_ignored_by_142)" "$out"
assert_contains "j616c prefixed LED detected" "kbd_led: PASS (name=apple::kbd_backlight naming=prefixed brightness=64/255 pct=25% trigger=none brightnessctl=ok)" "$out"
assert_contains "j616c unpatched mtest warns maclab#70 even with unrelated in name" "prefixed_led_needs_maclab_70" "$out"

# Partial #70 (scripts.py only, unpatched display.py) must still warn
printf 'def _has_named_kbd_backlight(): pass\n' >"$f7/mtest/scripts.py"
out=$(run_check "$f7") && rc=0 || rc=$?
assert_contains "j616c partial #70 (scripts.py only) still warns" "prefixed_led_needs_maclab_70" "$out"

# Full #70 (both scripts.py and display.py) passes
printf 'if "kbd_backlight" in name:\n    pass\n' >"$f7/mtest/display.py"
out=$(run_check "$f7") && rc=0 || rc=$?
assert_contains "j616c full #70 patched mtest passes" "omarchy_m_test: PASS (led_naming=prefixed prefixed_fix=yes aurora_fix=no)" "$out"

# Auto-discovery prefers newest lab/engine/*/omarchy-m-test over stale standalone omarchy-m-test
f_eng="$work/f_eng"
make_base_fixture "$f_eng"
mkdir -p "$f_eng/home/.local/share/omarchy-m-test/omarchy_m_test" \
         "$f_eng/home/.local/share/lab/engine/0.2.15/omarchy-m-test/omarchy_m_test" \
         "$f_eng/home/.local/share/lab/engine/0.2.16/omarchy-m-test/omarchy_m_test"
printf 'KEYBOARD = "kbd_backlight"\n' >"$f_eng/home/.local/share/omarchy-m-test/omarchy_m_test/display.py"
printf 'KEYBOARD_AUTO = "omarchy-brightness-keyboard-auto"\n' >"$f_eng/home/.local/share/omarchy-m-test/omarchy_m_test/scripts.py"
printf 'KEYBOARD = "kbd_backlight"\n' >"$f_eng/home/.local/share/lab/engine/0.2.15/omarchy-m-test/omarchy_m_test/display.py"
printf 'KEYBOARD_AUTO = "omarchy-brightness-keyboard-auto"\n' >"$f_eng/home/.local/share/lab/engine/0.2.15/omarchy-m-test/omarchy_m_test/scripts.py"
printf 'if "kbd_backlight" in name: pass\n' >"$f_eng/home/.local/share/lab/engine/0.2.16/omarchy-m-test/omarchy_m_test/display.py"
printf 'def _has_named_kbd_backlight(): pass\nAURORA = "aurora-kbd-light.service"\n' >"$f_eng/home/.local/share/lab/engine/0.2.16/omarchy-m-test/omarchy_m_test/scripts.py"
out=$(HOME="$f_eng/home" bash "$check_script" \
  --dt-dir "$f_eng/dt" \
  --iio-dir "$f_eng/iio" \
  --leds-dir "$f_eng/leds" \
  --auto-bin "$f_eng/bin/omarchy-brightness-keyboard-auto" \
  --kbd-bin "$f_eng/bin/omarchy-brightness-keyboard" \
  --unit-path "$f_eng/systemd/user/omarchy-brightness-keyboard-auto.service" \
  --wants-path "$f_eng/systemd/user/graphical-session.target.wants/omarchy-brightness-keyboard-auto.service" \
  --user-config-dir "$f_eng/config" \
  --user-state-dir "$f_eng/state" \
  --systemctl-bin "$f_eng/bin/systemctl" \
  --brightnessctl-bin "$f_eng/bin/brightnessctl" \
  --apple-silicon-bin "$f_eng/bin/omarchy-hw-apple-silicon" \
  --lid-closed-bin "$f_eng/bin/omarchy-hw-laptop-closed" \
  --session-locked-bin "$f_eng/bin/omarchy-hyprland-session-locked" \
  --busctl-bin "$f_eng/bin/busctl") && rc=0 || rc=$?
assert_contains "lab/engine newest version preferred over stale standalone copy" "omarchy_m_test: PASS (led_naming=legacy prefixed_fix=yes aurora_fix=yes)" "$out"

# --- Case 8: Runtime prerequisite issues (session-locked=2, missing user env, inactive seat, no flock) ---
f8="$work/f8"
make_base_fixture "$f8"
printf '#!/bin/bash\nexit 2\n' >"$f8/bin/omarchy-hyprland-session-locked"
printf '#!/bin/bash\nprintf "b false\\n"\n' >"$f8/bin/busctl"
printf '#!/bin/bash\necho simple\n' >"$f8/bin/omarchy-brightness-keyboard"
cat >"$f8/bin/systemctl" <<'SH'
#!/bin/bash
if [[ $1 == "--user" && $2 == "show-environment" ]]; then
  printf 'PATH=/usr/bin\n'
  exit 0
fi
exit 0
SH
chmod +x "$f8/bin/"*
out=$(run_check "$f8") && rc=0 || rc=$?
assert_eq "prereq issues produce WARN not FAIL" "0" "$rc"
assert_contains "lock=undetermined:2 warned" "session-locked=rc_2" "$out"
assert_contains "missing WAYLAND_DISPLAY warned" "user_env_WAYLAND_DISPLAY=missing" "$out"
assert_contains "missing HYPRLAND_INSTANCE_SIGNATURE warned" "user_env_HYPRLAND_INSTANCE_SIGNATURE=missing" "$out"
assert_contains "inactive seat warned" "logind_session_auto=inactive" "$out"
assert_contains "no_flock warned" "omarchy-brightness-keyboard=no_flock" "$out"

# Hanging session-locked helper times out via timeout 2 instead of blocking (F4)
printf '#!/bin/bash\nsleep 5\n' >"$f8/bin/omarchy-hyprland-session-locked"
chmod +x "$f8/bin/omarchy-hyprland-session-locked"
out=$(run_check "$f8") && rc=0 || rc=$?
assert_eq "hanging session-locked times out cleanly" "0" "$rc"
assert_contains "timeout reported as undetermined:timeout" "lock=undetermined:timeout" "$out"
assert_contains "timeout issue listed" "session-locked=timeout" "$out"

# --- Case 9: Hardware failures (missing ALS, invalid LED, missing LED) ---
f9="$work/f9"
make_base_fixture "$f9"
rm -rf "$f9/iio/iio:device1" "$f9/leds/kbd_backlight"
out=$(run_check "$f9") && rc=0 || rc=$?
assert_eq "missing ALS + LED fails with exit 1" "1" "$rc"
assert_contains "missing ALS reported" "als: FAIL (no readable IIO ambient light sensor" "$out"
assert_contains "missing LED reported" "kbd_led: FAIL (no *kbd_backlight* LED" "$out"

# Non-numeric ALS + zero max_brightness
f10="$work/f10"
make_base_fixture "$f10"
printf 'nan\n' >"$f10/iio/iio:device1/in_illuminance_input"
printf '0\n' >"$f10/leds/kbd_backlight/max_brightness"
out=$(run_check "$f10") && rc=0 || rc=$?
assert_eq "invalid ALS + zero max_brightness fails" "1" "$rc"
assert_contains "non-numeric ALS FAIL" "reason=unreadable_or_non_numeric" "$out"
assert_contains "zero max_brightness FAIL" "reason=invalid_sysfs_values" "$out"

# --- Case 10: CLI usage errors ---
out=$(bash "$check_script" --unknown-flag 2>&1) && rc=0 || rc=$?
assert_eq "unknown option exits 2" "2" "$rc"
out=$(bash "$check_script" --omarchy-m-test-dir "$work/no-such-dir" 2>&1) && rc=0 || rc=$?
assert_eq "unreadable explicit mtest dir exits 2" "2" "$rc"
out=$(bash "$check_script" --hardware-only --require-auto-active 2>&1) && rc=0 || rc=$?
assert_eq "mutually exclusive --hardware-only and --require-auto-active exit 2" "2" "$rc"

printf '\nSummary: %d passed, %d failed\n' "$pass_count" "$fail_count"
(( fail_count == 0 ))
