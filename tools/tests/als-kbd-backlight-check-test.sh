#!/bin/bash
# Host unit tests for tools/als-kbd-backlight-check.sh (OMS-66, JOURNEY 9.113).
# Plain Bash, runs on Linux without root or host writes.
set -euo pipefail

REPO_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
CHECK="$REPO_ROOT/tools/als-kbd-backlight-check.sh"

pass=0
fail=0

assert_eq() {
  local name=$1 want=$2 got=$3
  if [[ $want == "$got" ]]; then
    pass=$((pass + 1))
  else
    printf 'FAIL: %s: expected %q, got %q\n' "$name" "$want" "$got" >&2
    fail=$((fail + 1))
  fi
}

assert_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ $haystack == *"$needle"* ]]; then
    pass=$((pass + 1))
  else
    printf 'FAIL: %s: expected output to contain %q\n--- output ---\n%s\n' "$name" "$needle" "$haystack" >&2
    fail=$((fail + 1))
  fi
}

assert_not_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ $haystack != *"$needle"* ]]; then
    pass=$((pass + 1))
  else
    printf 'FAIL: %s: did not expect output to contain %q\n--- output ---\n%s\n' "$name" "$needle" "$haystack" >&2
    fail=$((fail + 1))
  fi
}

run_check() {
  local rc=0
  out=$(bash "$CHECK" "$@" 2>&1) || rc=$?
  last_rc=$rc
  last_out=$out
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

make_systemctl_stub() {
  local path=$1 load=$2 enabled=$3 active=$4 sub=$5 proxy=${6:-inactive}
  cat >"$path" <<SH
#!/bin/bash
if [[ \${1:-} == "--user" && \${2:-} == "show" ]]; then
  printf 'LoadState=%s\nUnitFileState=%s\nActiveState=%s\nSubState=%s\n' '$load' '$enabled' '$active' '$sub'
  exit 0
fi
if [[ \${1:-} == "is-active" && \${2:-} == "iio-sensor-proxy.service" ]]; then
  printf '%s\n' '$proxy'
  [[ '$proxy' == "active" ]] && exit 0 || exit 3
fi
exit 1
SH
  chmod +x "$path"
}

make_auto_stub() {
  local path=$1 rc=$2
  cat >"$path" <<SH
#!/bin/bash
[[ \${1:-} == "--available" ]] && exit $rc
exit 0
SH
  chmod +x "$path"
}

# --- Fixture 1: Patched J616c (aop-sensors-als + aop-sensors-als-temp + aop-sensors-las + apple::kbd_backlight + active loop) ---
f1="$tmp/f1"
mkdir -p "$f1/iio/iio:device0" "$f1/iio/iio:device1" "$f1/iio/iio:device2/of_node" \
         "$f1/leds/input4::capslock" "$f1/leds/apple::kbd_backlight" \
         "$f1/config/systemd/user" "$f1/units" "$f1/bin"

printf 'aop-sensors-las\n' >"$f1/iio/iio:device0/name"
printf '108.0\n' >"$f1/iio/iio:device0/in_angl_input"
printf 'aop-sensors-als-temp\n' >"$f1/iio/iio:device1/name"
printf '30000\n' >"$f1/iio/iio:device1/in_temp_input"
printf 'aop-sensors-als\n' >"$f1/iio/iio:device2/name"
printf 'apple,t6041-aop-als\0apple,aop-als\0' >"$f1/iio/iio:device2/of_node/compatible"
printf '1.312463\n' >"$f1/iio/iio:device2/in_illuminance_input"
printf '5222.8\n' >"$f1/iio/iio:device2/in_colortemp_input"

printf '0\n' >"$f1/leds/input4::capslock/brightness"
printf '1\n' >"$f1/leds/input4::capslock/max_brightness"
printf '255\n' >"$f1/leds/apple::kbd_backlight/brightness"
printf '255\n' >"$f1/leds/apple::kbd_backlight/max_brightness"
printf '[none] timer heartbeat\n' >"$f1/leds/apple::kbd_backlight/trigger"

touch "$f1/units/omarchy-brightness-keyboard-auto.service"
make_auto_stub "$f1/bin/omarchy-brightness-keyboard-auto" 0
cat >"$f1/bin/omarchy-brightness-keyboard" <<'SH'
#!/bin/bash
printf '%s\n' "0" >"${XDG_RUNTIME_DIR:-/tmp}/omarchy-brightness-keyboard-manual"
SH
chmod +x "$f1/bin/omarchy-brightness-keyboard"
make_systemctl_stub "$f1/bin/systemctl" "loaded" "enabled" "active" "running" "inactive"

run_check \
  --iio-dir "$f1/iio" \
  --leds-dir "$f1/leds" \
  --auto-bin "$f1/bin/omarchy-brightness-keyboard-auto" \
  --kbd-bin "$f1/bin/omarchy-brightness-keyboard" \
  --unit-path "$f1/units/omarchy-brightness-keyboard-auto.service" \
  --user-config-dir "$f1/config" \
  --systemctl-bin "$f1/bin/systemctl" \
  --require-manual-handoff

assert_eq "healthy J616c exit 0" "0" "$last_rc"
assert_contains "healthy J616c selects aop-sensors-als over las and als-temp" "als: PASS (device=iio:device2 name=aop-sensors-als compatible=apple,t6041-aop-als,apple,aop-als channel=in_illuminance_input lux=1.312463 expected_kbd_pct=100% colortemp_k=5222.8)" "$last_out"
assert_contains "healthy J616c detects apple::kbd_backlight" "kbd_led: PASS (name=apple::kbd_backlight naming=prefixed brightness=255/255 pct=100% trigger=none)" "$last_out"
assert_contains "healthy J616c auto_bin passes" "auto_bin: PASS (" "$last_out"
assert_contains "healthy J616c auto_service passes" "auto_service: PASS (unit=omarchy-brightness-keyboard-auto.service unit_file=yes load=loaded enabled=enabled active=active sub=running masked=no)" "$last_out"
assert_contains "healthy J616c manual_handoff passes" "manual_handoff: PASS (" "$last_out"
assert_contains "healthy J616c iio-sensor-proxy inactive is informational" "iio_sensor_proxy: INFO (state=inactive required=no)" "$last_out"
assert_contains "healthy J616c summary" "result: PASS (0 issues)" "$last_out"

# --- Fixture 2: Unpatched J616c (hardware healthy, auto tool/service missing, manual handoff missing) ---
f2="$tmp/f2"
mkdir -p "$f2/bin" "$f2/config/systemd/user"
cat >"$f2/bin/omarchy-brightness-keyboard" <<'SH'
#!/bin/bash
echo "legacy without manual marker"
SH
chmod +x "$f2/bin/omarchy-brightness-keyboard"
make_systemctl_stub "$f2/bin/systemctl" "not-found" "unknown" "inactive" "dead" "inactive"

run_check \
  --iio-dir "$f1/iio" \
  --leds-dir "$f1/leds" \
  --auto-bin "$f2/bin/missing-auto" \
  --kbd-bin "$f2/bin/omarchy-brightness-keyboard" \
  --unit-path "$f2/missing.service" \
  --user-config-dir "$f2/config" \
  --systemctl-bin "$f2/bin/systemctl"

assert_eq "unpatched J616c default mode fails" "1" "$last_rc"
assert_contains "unpatched als passes" "als: PASS (" "$last_out"
assert_contains "unpatched kbd_led passes" "kbd_led: PASS (" "$last_out"
assert_contains "unpatched auto_bin fails" "auto_bin: FAIL (missing=" "$last_out"
assert_contains "unpatched auto_service fails" "auto_service: FAIL (unit=omarchy-brightness-keyboard-auto.service unit_file=no load=not-found enabled=unknown active=inactive sub=dead masked=no)" "$last_out"
assert_contains "unpatched manual_handoff INFO without flag" "manual_handoff: INFO (" "$last_out"
assert_contains "unpatched summary 2 issues" "result: FAIL (2 issues)" "$last_out"

run_check \
  --iio-dir "$f1/iio" \
  --leds-dir "$f1/leds" \
  --auto-bin "$f2/bin/missing-auto" \
  --kbd-bin "$f2/bin/omarchy-brightness-keyboard" \
  --unit-path "$f2/missing.service" \
  --user-config-dir "$f2/config" \
  --systemctl-bin "$f2/bin/systemctl" \
  --hardware-only

assert_eq "unpatched J616c --hardware-only passes" "0" "$last_rc"
assert_contains "hardware-only auto_bin is INFO" "auto_bin: INFO (" "$last_out"
assert_contains "hardware-only auto_service is INFO" "auto_service: INFO (" "$last_out"
assert_contains "hardware-only summary" "result: PASS (0 issues)" "$last_out"

run_check \
  --iio-dir "$f1/iio" \
  --leds-dir "$f1/leds" \
  --auto-bin "$f2/bin/missing-auto" \
  --kbd-bin "$f2/bin/omarchy-brightness-keyboard" \
  --unit-path "$f2/missing.service" \
  --user-config-dir "$f2/config" \
  --systemctl-bin "$f2/bin/systemctl" \
  --require-manual-handoff

assert_eq "require-manual-handoff counts 3 issues" "1" "$last_rc"
assert_contains "require-manual-handoff fails" "manual_handoff: FAIL (" "$last_out"
assert_contains "require-manual-handoff summary" "result: FAIL (3 issues)" "$last_out"

# --- Fixture 3: Raw illuminance + scale, M3 white:kbd_backlight, and legacy kbd_backlight precedence ---
f3="$tmp/f3"
mkdir -p "$f3/iio/iio:device0" "$f3/leds/white:kbd_backlight" "$f3/config/systemd/user"
printf 'ACPI-ALS\n' >"$f3/iio/iio:device0/name"
printf '2000\n' >"$f3/iio/iio:device0/in_illuminance_raw"
printf '0.05\n' >"$f3/iio/iio:device0/in_illuminance_scale"
printf '128\n' >"$f3/leds/white:kbd_backlight/brightness"
printf '255\n' >"$f3/leds/white:kbd_backlight/max_brightness"
printf 'none [default-on]\n' >"$f3/leds/white:kbd_backlight/trigger"

run_check \
  --iio-dir "$f3/iio" \
  --leds-dir "$f3/leds" \
  --auto-bin "$f1/bin/omarchy-brightness-keyboard-auto" \
  --kbd-bin "$f1/bin/omarchy-brightness-keyboard" \
  --unit-path "$f1/units/omarchy-brightness-keyboard-auto.service" \
  --user-config-dir "$f3/config" \
  --systemctl-bin "$f1/bin/systemctl"

assert_eq "scaled raw + white:kbd_backlight passes" "0" "$last_rc"
assert_contains "scaled raw computes lux=100.000 and 46%" "channel=in_illuminance_raw lux=100.000 expected_kbd_pct=46% scale=0.05" "$last_out"
assert_contains "white:kbd_backlight naming=prefixed" "kbd_led: PASS (name=white:kbd_backlight naming=prefixed brightness=128/255 pct=50% trigger=default-on)" "$last_out"

# Add exact kbd_backlight alongside white:kbd_backlight; exact kbd_backlight wins with naming=legacy.
mkdir -p "$f3/leds/kbd_backlight"
printf '64\n' >"$f3/leds/kbd_backlight/brightness"
printf '255\n' >"$f3/leds/kbd_backlight/max_brightness"
rm -f "$f3/iio/iio:device0/in_illuminance_scale"
printf '094\n' >"$f3/iio/iio:device0/in_illuminance_raw"

run_check \
  --iio-dir "$f3/iio" \
  --leds-dir "$f3/leds" \
  --auto-bin "$f1/bin/omarchy-brightness-keyboard-auto" \
  --kbd-bin "$f1/bin/omarchy-brightness-keyboard" \
  --unit-path "$f1/units/omarchy-brightness-keyboard-auto.service" \
  --user-config-dir "$f3/config" \
  --systemctl-bin "$f1/bin/systemctl"

assert_eq "leading-zero raw + legacy kbd_backlight passes" "0" "$last_rc"
assert_contains "leading-zero 094 maps cleanly without octal error" "lux=094 expected_kbd_pct=50%" "$last_out"
assert_contains "legacy kbd_backlight preferred over prefixed" "kbd_led: PASS (name=kbd_backlight naming=legacy brightness=64/255 pct=25%" "$last_out"

# Leading-dot lux (.5) -> 100%
printf '.5\n' >"$f3/iio/iio:device0/in_illuminance_raw"
run_check \
  --iio-dir "$f3/iio" \
  --leds-dir "$f3/leds" \
  --auto-bin "$f1/bin/omarchy-brightness-keyboard-auto" \
  --kbd-bin "$f1/bin/omarchy-brightness-keyboard" \
  --unit-path "$f1/units/omarchy-brightness-keyboard-auto.service" \
  --user-config-dir "$f3/config" \
  --systemctl-bin "$f1/bin/systemctl"
assert_eq "leading-dot lux passes" "0" "$last_rc"
assert_contains "leading-dot lux maps to 100%" "lux=.5 expected_kbd_pct=100%" "$last_out"

# --- Fixture 4: Failure paths (missing ALS, bad ALS reading, missing LED, bad LED max, failing --available, inactive/masked service) ---
f4="$tmp/f4"
mkdir -p "$f4/empty_iio" "$f4/empty_leds" "$f4/bad_iio/iio:device0" "$f4/bad_leds/apple::kbd_backlight" "$f4/config/systemd/user" "$f4/bin"
printf 'aop-sensors-als\n' >"$f4/bad_iio/iio:device0/name"
printf 'not-a-number\n' >"$f4/bad_iio/iio:device0/in_illuminance_input"
printf '10\n' >"$f4/bad_leds/apple::kbd_backlight/brightness"
printf '0\n' >"$f4/bad_leds/apple::kbd_backlight/max_brightness"
make_auto_stub "$f4/bin/omarchy-brightness-keyboard-auto" 1
make_systemctl_stub "$f4/bin/systemctl" "masked" "masked" "inactive" "dead" "active"
ln -s /dev/null "$f4/config/systemd/user/omarchy-brightness-keyboard-auto.service"

run_check \
  --iio-dir "$f4/empty_iio" \
  --leds-dir "$f4/empty_leds" \
  --auto-bin "$f4/bin/omarchy-brightness-keyboard-auto" \
  --kbd-bin "$f4/bin/missing-kbd" \
  --unit-path "$f1/units/omarchy-brightness-keyboard-auto.service" \
  --user-config-dir "$f4/config" \
  --systemctl-bin "$f4/bin/systemctl" \
  --require-manual-handoff

assert_eq "missing hardware and failed loop exits 1" "1" "$last_rc"
assert_contains "missing ALS fails" "als: FAIL (no readable IIO ambient light sensor" "$last_out"
assert_contains "missing LED fails" "kbd_led: FAIL (no *kbd_backlight* LED" "$last_out"
assert_contains "failing --available fails" "auto_bin: FAIL (" "$last_out"
assert_contains "masked inactive service reports masked=yes" "auto_service: FAIL (unit=omarchy-brightness-keyboard-auto.service unit_file=yes load=masked enabled=masked active=inactive sub=dead masked=yes)" "$last_out"
assert_contains "missing kbd_bin fails with --require-manual-handoff" "manual_handoff: FAIL (missing=" "$last_out"
assert_contains "active iio-sensor-proxy still INFO" "iio_sensor_proxy: INFO (state=active required=no)" "$last_out"
assert_contains "five issues counted" "result: FAIL (5 issues)" "$last_out"

run_check \
  --iio-dir "$f4/bad_iio" \
  --leds-dir "$f4/bad_leds" \
  --hardware-only \
  --auto-bin "$f4/bin/omarchy-brightness-keyboard-auto" \
  --kbd-bin "$f1/bin/omarchy-brightness-keyboard" \
  --unit-path "$f1/units/omarchy-brightness-keyboard-auto.service" \
  --user-config-dir "$f1/config" \
  --systemctl-bin "$f1/bin/systemctl"

assert_eq "corrupt ALS & max_brightness=0 fail in hardware-only" "1" "$last_rc"
assert_contains "non-numeric ALS fails" "als: FAIL (device=iio:device0 name=aop-sensors-als channel=in_illuminance_input value=not-a-number reason=unreadable_or_non_numeric)" "$last_out"
assert_contains "max_brightness=0 fails" "kbd_led: FAIL (name=apple::kbd_backlight brightness=10 max_brightness=0 reason=invalid_sysfs_values)" "$last_out"
assert_contains "hardware-only auto_bin fail stays INFO" "auto_bin: INFO (" "$last_out"
assert_contains "corrupt hardware counts 2 issues" "result: FAIL (2 issues)" "$last_out"

# --- Fixture 5: CLI usage errors & SIGPIPE safety ---
run_check --no-such-flag
assert_eq "unknown option exits 2" "2" "$last_rc"
assert_contains "unknown option prints usage" "usage: als-kbd-backlight-check.sh" "$last_out"

run_check --iio-dir
assert_eq "missing option arg exits 2" "2" "$last_rc"

run_check --help
assert_eq "--help exits 2" "2" "$last_rc"

# SIGPIPE safety: piping output to head -n 1 must not crash with nonzero from pipe consumer.
first_line=$(bash "$CHECK" --iio-dir "$f1/iio" --leds-dir "$f1/leds" \
  --auto-bin "$f1/bin/omarchy-brightness-keyboard-auto" \
  --kbd-bin "$f1/bin/omarchy-brightness-keyboard" \
  --unit-path "$f1/units/omarchy-brightness-keyboard-auto.service" \
  --user-config-dir "$f1/config" \
  --systemctl-bin "$f1/bin/systemctl" | head -n 1 || true)
assert_contains "SIGPIPE truncated first line is als: PASS" "als: PASS (" "$first_line"

# --- Fixture 6: Live read-only check when running on a J616c (or Mac with aop-sensors-als + apple::kbd_backlight) ---
if [[ -r /sys/bus/iio/devices/iio:device0/name && -d /sys/class/leds/apple::kbd_backlight ]]; then
  run_check --hardware-only
  assert_eq "live J616c --hardware-only exits 0" "0" "$last_rc"
  assert_contains "live J616c detects aop-sensors-als" "name=aop-sensors-als" "$last_out"
  assert_contains "live J616c detects apple::kbd_backlight" "name=apple::kbd_backlight" "$last_out"
  assert_contains "live J616c summary passes in hardware-only" "result: PASS (0 issues)" "$last_out"
fi

# --- Fixture 7: Patch files present and well-formed ---
for patch in \
  "$REPO_ROOT/patches/omarchy-auto-keyboard-backlight-als.patch" \
  "$REPO_ROOT/patches/omarchy-m-test-kbd-backlight-name.patch"; do
  if [[ -s $patch ]]; then
    pass=$((pass + 1))
  else
    printf 'FAIL: patch file missing or empty: %s\n' "$patch" >&2
    fail=$((fail + 1))
    continue
  fi
  if grep -q '^diff --git a/' "$patch"; then
    pass=$((pass + 1))
  else
    printf 'FAIL: patch lacks a/b git diff prefix: %s\n' "$patch" >&2
    fail=$((fail + 1))
  fi
done

printf 'als-kbd-backlight-check-test: %d passed, %d failed\n' "$pass" "$fail"
(( fail == 0 ))
