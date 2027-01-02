#!/bin/bash
# Offline test suite for tools/j714s-motion-check.sh (OMS-89).
set -euo pipefail

repo_root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
script="$repo_root/tools/j714s-motion-check.sh"

tmp=$(mktemp -d)
trap 'chmod -R u+rwX "$tmp" 2>/dev/null || true; rm -rf "$tmp"' EXIT

pass_count=0
fail_count=0

assert_eq() {
  local name=$1 expected=$2 actual=$3
  if [[ $expected == "$actual" ]]; then
    pass_count=$((pass_count + 1))
  else
    fail_count=$((fail_count + 1))
    printf 'FAIL [%s]: expected=%q actual=%q\n' "$name" "$expected" "$actual" >&2
  fi
}

assert_contains() {
  local name=$1 needle=$2 haystack=$3
  if grep -qF -- "$needle" <<<"$haystack"; then
    pass_count=$((pass_count + 1))
  else
    fail_count=$((fail_count + 1))
    printf 'FAIL [%s]: missing %q in:\n%s\n' "$name" "$needle" "$haystack" >&2
  fi
}

write_dt_strings() {
  local path=$1
  shift
  mkdir -p "$(dirname "$path")"
  : >"$path"
  local s
  for s in "$@"; do
    printf '%s\0' "$s" >>"$path"
  done
}

make_fixture() {
  local name=$1
  local dir="$tmp/$name"
  mkdir -p \
    "$dir/root/usr/lib/asahi-boot" \
    "$dir/root/home/dev/.local/share/omarchy-m-test/omarchy_m_test" \
    "$dir/dt/soc/aop@291600000" \
    "$dir/dt/soc@200000000/aop@290c00000/als" \
    "$dir/dt/soc@200000000/aop@290c00000/las" \
    "$dir/dt/soc@200000000/aop@290c00000/audio" \
    "$dir/sys/bus/platform/devices" \
    "$dir/sys/bus/iio/devices"

  write_dt_strings "$dir/dt/compatible" "apple,j714s" "apple,t6050" "apple,arm-platform"
  write_dt_strings "$dir/dt/soc/aop@291600000/compatible" "apple,t6050-aop2" "apple,aop2"
  write_dt_strings "$dir/dt/soc@200000000/aop@290c00000/compatible" "apple,t6050-aop" "apple,t8152-aop"

  # Stage 2 binary carrying Aura #306 calibration copy strings (both apple,range-intrinsic-cal and -aop NUL-terminated; padded past 128 KiB to catch SIGPIPE regressions).
  printf 'stub\0/arm-io/aop/iop-aop-nub\0apple,range-intrinsic-cal\0apple,nominal-extrinsic-cal\0apple,range-extrinsic-cal\0-aop\0' \
    >"$dir/root/usr/lib/asahi-boot/m1n1.bin"
  dd if=/dev/zero bs=1024 count=256 status=none >>"$dir/root/usr/lib/asahi-boot/m1n1.bin"

  # Always-present IIO devices on J714s.
  mkdir -p "$dir/sys/bus/iio/devices/iio:device0" "$dir/sys/bus/iio/devices/iio:device1" "$dir/sys/bus/iio/devices/iio:device2" "$dir/sys/bus/iio/devices/iio:device3"
  printf 'aop-sensors-las\n' >"$dir/sys/bus/iio/devices/iio:device0/name"
  printf 'aop-sensors-als\n' >"$dir/sys/bus/iio/devices/iio:device1/name"
  printf 'aop-sensors-als-temp\n' >"$dir/sys/bus/iio/devices/iio:device2/name"
  printf 'aop-sensors-devmotion6\n' >"$dir/sys/bus/iio/devices/iio:device3/name"
  printf '0.000000000\n' >"$dir/sys/bus/iio/devices/iio:device3/in_rot_quaternion_scale"
  printf '50\n' >"$dir/sys/bus/iio/devices/iio:device3/sampling_frequency"
  printf '1073741824 0 0 0\n' >"$dir/sys/bus/iio/devices/iio:device3/in_rot_quaternion_raw"

  mkdir -p "$dir/sys/bus/platform/devices/devmotion6.7.auto"
  printf 'DRIVER=devmotion6\nMODALIAS=platform:devmotion6\n' >"$dir/sys/bus/platform/devices/devmotion6.7.auto/uevent"

  printf '%s\n' "$dir"
}

add_ready_motion() {
  local dir=$1
  mkdir -p "$dir/dt/soc@200000000/aop@290c00000/accel" "$dir/dt/soc@200000000/aop@290c00000/gyro"
  write_dt_strings "$dir/dt/soc@200000000/aop@290c00000/accel/compatible" "apple,t6050-aop-accel" "apple,aop-accel"
  write_dt_strings "$dir/dt/soc@200000000/aop@290c00000/accel/label" "accel-base"
  write_dt_strings "$dir/dt/soc@200000000/aop@290c00000/gyro/compatible" "apple,t6050-aop-gyro" "apple,aop-gyro"
  for svc in accel gyro; do
    printf '\x00\x00\x01\x01cal' >"$dir/dt/soc@200000000/aop@290c00000/$svc/apple,range-intrinsic-cal"
    printf '\x00\x00\x01\x01cal' >"$dir/dt/soc@200000000/aop@290c00000/$svc/apple,nominal-extrinsic-cal"
    printf '\x00\x00\x01\x01cal' >"$dir/dt/soc@200000000/aop@290c00000/$svc/apple,range-extrinsic-cal"
  done

  mkdir -p "$dir/sys/bus/platform/devices/accel.2.auto" "$dir/sys/bus/platform/devices/gyro.3.auto"
  printf 'DRIVER=iio_aop_motion\nMODALIAS=of:NaccelT(null)Capple,t6050-aop-accelCapple,aop-accel\n' >"$dir/sys/bus/platform/devices/accel.2.auto/uevent"
  printf 'DRIVER=iio_aop_motion\nMODALIAS=of:NgyroT(null)Capple,t6050-aop-gyroCapple,aop-gyro\n' >"$dir/sys/bus/platform/devices/gyro.3.auto/uevent"

  mkdir -p "$dir/sys/bus/iio/devices/iio:device4" "$dir/sys/bus/iio/devices/iio:device5"
  printf 'aop-sensors-accel\n' >"$dir/sys/bus/iio/devices/iio:device4/name"
  printf -- '-512\n' >"$dir/sys/bus/iio/devices/iio:device4/in_accel_x_raw"
  printf -- '-64992\n' >"$dir/sys/bus/iio/devices/iio:device4/in_accel_y_raw"
  printf '8288\n' >"$dir/sys/bus/iio/devices/iio:device4/in_accel_z_raw"
  printf '0.000149638\n' >"$dir/sys/bus/iio/devices/iio:device4/in_accel_scale"

  printf 'aop-sensors-gyro\n' >"$dir/sys/bus/iio/devices/iio:device5/name"
  printf '0\n' >"$dir/sys/bus/iio/devices/iio:device5/in_anglvel_x_raw"
  printf '10\n' >"$dir/sys/bus/iio/devices/iio:device5/in_anglvel_y_raw"
  printf -- '-5\n' >"$dir/sys/bus/iio/devices/iio:device5/in_anglvel_z_raw"
  printf '0.000000266\n' >"$dir/sys/bus/iio/devices/iio:device5/in_anglvel_scale"

  cat >"$dir/modinfo.txt" <<'EOF'
filename:       /lib/modules/7.3.0-main/kernel/drivers/iio/common/aop_sensors/aop_motion.ko
alias:          of:N*T*Capple,t6050-aop-accel
alias:          of:N*T*Capple,t6050-aop-gyro
alias:          of:N*T*Capple,aop-accel
alias:          of:N*T*Capple,aop-gyro
EOF

  cat >"$dir/root/home/dev/.local/share/omarchy-m-test/omarchy_m_test/hwread.py" <<'EOF'
_SOC_BUS = re.compile(r"soc(@[0-9a-fA-F]+)?")
# checks in_rot_quaternion_raw
EOF
  cat >"$dir/root/home/dev/.local/share/omarchy-m-test/omarchy_m_test/sensors.py" <<'EOF'
def _orientation_only(found): pass
EOF
}

# Case 1: Full #4441-ready M5 Pro (J714s) passes everything with 0 fail, 0 warn.
d1=$(make_fixture full_ready)
add_ready_motion "$d1"
set +e
out1=$(bash "$script" --root "$d1/root" --dt-dir "$d1/dt" --sys-dir "$d1/sys" --modinfo-file "$d1/modinfo.txt" --require-motion-ready --probe-devmotion 2>&1)
rc1=$?
set -e
assert_eq "case1_rc" "0" "$rc1"
assert_contains "case1_board" "PASS  board_identity: compatible=[apple,j714s, apple,t6050, apple,arm-platform] (m5_protocol=1)" "$out1"
assert_contains "case1_aop" "PASS  dt_aop_node: /soc@200000000/aop@290c00000" "$out1"
assert_contains "case1_nodes" "PASS  dt_aop_motion_nodes: accel (apple,t6050-aop-accel label=accel-base) and gyro (apple,t6050-aop-gyro)" "$out1"
assert_contains "case1_cal" "PASS  dt_aop_motion_cal: all 3 calibration properties populated" "$out1"
assert_contains "case1_drv" "PASS  kernel_aop_motion_driver: aop_motion advertises apple,t6050-aop-accel and apple,t6050-aop-gyro" "$out1"
assert_contains "case1_plat" "PASS  aop_platform_subdevices: accel=accel.2.auto:iio_aop_motion gyro=gyro.3.auto:iio_aop_motion" "$out1"
assert_contains "case1_accel" "PASS  iio_accelerometer: iio:device4 (aop-sensors-accel):" "$out1"
assert_contains "case1_mag" "|a|=9.80 m/s^2" "$out1"
assert_contains "case1_gyro" "PASS  iio_gyroscope: iio:device5 (aop-sensors-gyro):" "$out1"
assert_contains "case1_devm" "PASS  iio_devmotion6: iio:device3 (aop-sensors-devmotion6): quaternion-only fusion live (Q30 norm=1.0000)" "$out1"
assert_contains "case1_test" "PASS  omarchy_m_test_sensors: patched" "$out1"
assert_contains "case1_res" "RESULT: PASS (0 fail, 0 warn)" "$out1"

# Case 2: Pre-#4441 v272-28 baseline (exact m5pro14 state).
d2=$(make_fixture v272_28)
mkdir -p "$d2/sys/bus/platform/devices/accel.2.auto" "$d2/sys/bus/platform/devices/gyro.3.auto"
printf 'MODALIAS=platform:accel\n' >"$d2/sys/bus/platform/devices/accel.2.auto/uevent"
printf 'MODALIAS=platform:gyro\n' >"$d2/sys/bus/platform/devices/gyro.3.auto/uevent"
cat >"$d2/modinfo.txt" <<'EOF'
alias:          of:N*T*Capple,aop-accel
alias:          of:N*T*Capple,aop-gyro
EOF
printf 'stock hwread\n' >"$d2/root/home/dev/.local/share/omarchy-m-test/omarchy_m_test/hwread.py"
printf 'stock sensors\n' >"$d2/root/home/dev/.local/share/omarchy-m-test/omarchy_m_test/sensors.py"
# Leave in_rot_quaternion_raw empty to simulate ENODATA reliably under both root and non-root.
: >"$d2/sys/bus/iio/devices/iio:device3/in_rot_quaternion_raw"

set +e
out2=$(bash "$script" --root "$d2/root" --dt-dir "$d2/dt" --sys-dir "$d2/sys" --modinfo-file "$d2/modinfo.txt" 2>&1)
rc2=$?
set -e
assert_eq "case2_rc" "0" "$rc2"
assert_contains "case2_aop" "PASS  dt_aop_node: /soc@200000000/aop@290c00000" "$out2"
assert_contains "case2_nodes" "WARN  dt_aop_motion_nodes: missing accel/gyro DT nodes" "$out2"
assert_contains "case2_cal" "PASS  dt_aop_motion_cal: Stage 2 (" "$out2"
assert_contains "case2_drv" "WARN  kernel_aop_motion_driver: aop_motion lacks apple,t6050-aop-accel" "$out2"
assert_contains "case2_plat" "WARN  aop_platform_subdevices: AOP announced accel/gyro but platform devices are unbound" "$out2"
assert_contains "case2_accel" "WARN  iio_accelerometer: no IIO accelerometer among 4 devices" "$out2"
assert_contains "case2_gyro" "WARN  iio_gyroscope: no IIO gyroscope among 4 devices" "$out2"
assert_contains "case2_devm" "PASS  iio_devmotion6: iio:device3 (aop-sensors-devmotion6): quaternion-only orientation fusion" "$out2"
assert_contains "case2_test" "WARN  omarchy_m_test_sensors: installed omarchy-m-test" "$out2"
assert_contains "case2_res" "RESULT: PASS (0 fail, 6 warn)" "$out2"

# Case 2b: Same pre-#4441 fixture with --require-motion-ready fails cleanly.
set +e
out2b=$(bash "$script" --root "$d2/root" --dt-dir "$d2/dt" --sys-dir "$d2/sys" --modinfo-file "$d2/modinfo.txt" --require-motion-ready 2>&1)
rc2b=$?
set -e
assert_eq "case2b_rc" "1" "$rc2b"
assert_contains "case2b_res" "RESULT: FAIL (5 fail, 1 warn)" "$out2b"

# Case 2c: Same pre-#4441 fixture with --probe-devmotion reports ENODATA as WARN.
set +e
out2c=$(bash "$script" --root "$d2/root" --dt-dir "$d2/dt" --sys-dir "$d2/sys" --modinfo-file "$d2/modinfo.txt" --probe-devmotion 2>&1)
rc2c=$?
set -e
assert_eq "case2c_rc" "0" "$rc2c"
assert_contains "case2c_devm" "WARN  iio_devmotion6: iio:device3 (aop-sensors-devmotion6): quaternion-only fusion returned ENODATA/unreadable" "$out2c"
assert_contains "case2c_res" "RESULT: PASS (0 fail, 7 warn)" "$out2c"

# Case 3: Missing calibration properties on accel/gyro DT nodes fails dt_aop_motion_cal.
d3=$(make_fixture missing_cal)
add_ready_motion "$d3"
rm -f "$d3/dt/soc@200000000/aop@290c00000/accel/apple,range-extrinsic-cal"
set +e
out3=$(bash "$script" --root "$d3/root" --dt-dir "$d3/dt" --sys-dir "$d3/sys" --modinfo-file "$d3/modinfo.txt" 2>&1)
rc3=$?
set -e
assert_eq "case3_rc" "1" "$rc3"
assert_contains "case3_cal" "FAIL  dt_aop_motion_cal: missing/empty bootloader calibration properties: accel/apple,range-extrinsic-cal" "$out3"

# Case 4: Out-of-range accelerometer magnitude and spinning gyroscope fail.
d4=$(make_fixture bad_readings)
add_ready_motion "$d4"
printf '100\n' >"$d4/sys/bus/iio/devices/iio:device4/in_accel_x_raw"
printf '100\n' >"$d4/sys/bus/iio/devices/iio:device4/in_accel_y_raw"
printf '100\n' >"$d4/sys/bus/iio/devices/iio:device4/in_accel_z_raw"
printf '5000000\n' >"$d4/sys/bus/iio/devices/iio:device5/in_anglvel_x_raw"
set +e
out4=$(bash "$script" --root "$d4/root" --dt-dir "$d4/dt" --sys-dir "$d4/sys" --modinfo-file "$d4/modinfo.txt" 2>&1)
rc4=$?
set -e
assert_eq "case4_rc" "1" "$rc4"
assert_contains "case4_accel" "FAIL  iio_accelerometer:" "$out4"
assert_contains "case4_gyro" "FAIL  iio_gyroscope:" "$out4"

# Case 5: Malformed / non-unit quaternion with --probe-devmotion fails.
d5=$(make_fixture bad_quat)
add_ready_motion "$d5"
printf '100 0 0 0\n' >"$d5/sys/bus/iio/devices/iio:device3/in_rot_quaternion_raw"
set +e
out5=$(bash "$script" --root "$d5/root" --dt-dir "$d5/dt" --sys-dir "$d5/sys" --modinfo-file "$d5/modinfo.txt" --probe-devmotion 2>&1)
rc5=$?
set -e
assert_eq "case5_rc" "1" "$rc5"
assert_contains "case5_quat" "FAIL  iio_devmotion6: iio:device3 (aop-sensors-devmotion6): quaternion sample malformed or non-unit" "$out5"

# Case 6: Only apple,t6050-aop2 present (no apple,*-aop sensors node) fails dt_aop_node.
d6=$(make_fixture only_aop2)
rm -rf "$d6/dt/soc@200000000"
set +e
out6=$(bash "$script" --root "$d6/root" --dt-dir "$d6/dt" --sys-dir "$d6/sys" --modinfo-file "$d2/modinfo.txt" 2>&1)
rc6=$?
set -e
assert_eq "case6_rc" "1" "$rc6"
assert_contains "case6_aop" "FAIL  dt_aop_node: no sensors AOP node (apple,*-aop) found" "$out6"

# Case 7: Non-M5 Mac (M4 Max J616c at root /aop@510600000) passes cleanly.
d7="$tmp/j616c"
mkdir -p "$d7/root/home/dev/.local/share/omarchy-m-test/omarchy_m_test" \
  "$d7/dt/aop@510600000/accel" "$d7/dt/aop@510600000/gyro" \
  "$d7/sys/bus/platform/devices/accel.0.auto" "$d7/sys/bus/platform/devices/gyro.1.auto" \
  "$d7/sys/bus/iio/devices/iio:device0" "$d7/sys/bus/iio/devices/iio:device1"
write_dt_strings "$d7/dt/compatible" "apple,j616c" "apple,t6041" "apple,arm-platform"
write_dt_strings "$d7/dt/aop@510600000/compatible" "apple,t6041-aop"
write_dt_strings "$d7/dt/aop@510600000/accel/compatible" "apple,aop-accel"
write_dt_strings "$d7/dt/aop@510600000/gyro/compatible" "apple,aop-gyro"
for svc in accel gyro; do
  printf 'cal' >"$d7/dt/aop@510600000/$svc/apple,range-intrinsic-cal"
  printf 'cal' >"$d7/dt/aop@510600000/$svc/apple,nominal-extrinsic-cal"
  printf 'cal' >"$d7/dt/aop@510600000/$svc/apple,range-extrinsic-cal"
done
printf 'DRIVER=iio_aop_motion\n' >"$d7/sys/bus/platform/devices/accel.0.auto/uevent"
printf 'DRIVER=iio_aop_motion\n' >"$d7/sys/bus/platform/devices/gyro.1.auto/uevent"
printf 'aop-sensors-accel\n' >"$d7/sys/bus/iio/devices/iio:device0/name"
printf '0\n' >"$d7/sys/bus/iio/devices/iio:device0/in_accel_x_input"
printf '0\n' >"$d7/sys/bus/iio/devices/iio:device0/in_accel_y_input"
printf '9.81\n' >"$d7/sys/bus/iio/devices/iio:device0/in_accel_z_input"
printf 'aop-sensors-gyro\n' >"$d7/sys/bus/iio/devices/iio:device1/name"
printf '0.01\n' >"$d7/sys/bus/iio/devices/iio:device1/in_anglvel_x_input"
printf '0.00\n' >"$d7/sys/bus/iio/devices/iio:device1/in_anglvel_y_input"
printf -- '-0.02\n' >"$d7/sys/bus/iio/devices/iio:device1/in_anglvel_z_input"
printf '_SOC_BUS in_rot_quaternion_raw\n' >"$d7/root/home/dev/.local/share/omarchy-m-test/omarchy_m_test/hwread.py"
printf '_orientation_only\n' >"$d7/root/home/dev/.local/share/omarchy-m-test/omarchy_m_test/sensors.py"
set +e
out7=$(bash "$script" --root "$d7/root" --dt-dir "$d7/dt" --sys-dir "$d7/sys" --modinfo-file "$d2/modinfo.txt" --require-motion-ready 2>&1)
rc7=$?
set -e
assert_eq "case7_rc" "0" "$rc7"
assert_contains "case7_aop" "PASS  dt_aop_node: /aop@510600000 (apple,t6041-aop)" "$out7"
assert_contains "case7_res" "RESULT: PASS (0 fail, 0 warn)" "$out7"

# Case 8: Usage and unreadable explicit path errors return exit code 2.
set +e
bash "$script" --unknown-flag >/dev/null 2>&1
rc8a=$?
bash "$script" --modinfo-file "$tmp/nonexistent" >/dev/null 2>&1
rc8b=$?
bash "$script" --hwread-py "$tmp/nonexistent" >/dev/null 2>&1
rc8c=$?
set -e
assert_eq "case8a_usage" "2" "$rc8a"
assert_eq "case8b_modinfo" "2" "$rc8b"
assert_eq "case8c_hwread" "2" "$rc8c"

# Case 9: modinfo with zero of: aliases must NOT abort under pipefail; prints full RESULT.
d9=$(make_fixture no_of_alias)
printf 'filename: /lib/modules/test/aop_motion.ko\nalias: platform:iio_aop_motion\n' >"$d9/modinfo.txt"
set +e
out9=$(bash "$script" --root "$d9/root" --dt-dir "$d9/dt" --sys-dir "$d9/sys" --modinfo-file "$d9/modinfo.txt" 2>&1)
rc9=$?
set -e
assert_eq "case9_rc" "0" "$rc9"
assert_contains "case9_drv" "WARN  kernel_aop_motion_driver: aop_motion lacks apple,t6050-aop-accel / apple,t6050-aop-gyro (aliases: none;" "$out9"
assert_contains "case9_res" "RESULT: PASS (" "$out9"

# Case 10: Pre-#306 Stage 2 (has apple,range-intrinsic-cal without -aop) warns/fails; booted ESP beats package payload.
d10=$(make_fixture legacy_stage2)
mkdir -p "$d10/root/boot/efi/m1n1"
printf 'stub\0apple,range-intrinsic-cal\0apple,t8112-aop\0' >"$d10/root/boot/efi/m1n1/boot-ctxr.bin"
set +e
out10=$(bash "$script" --root "$d10/root" --dt-dir "$d10/dt" --sys-dir "$d10/sys" --modinfo-file "$d2/modinfo.txt" --require-motion-ready 2>&1)
rc10=$?
set -e
assert_eq "case10_rc" "1" "$rc10"
assert_contains "case10_esp_pref" "FAIL  dt_aop_motion_cal: Stage 2 ($d10/root/boot/efi/m1n1/boot-ctxr.bin, booted ESP) carries legacy AOP calibration copy without Aura #306" "$out10"

# Case 11: Scaled in_rot_quaternion_input and leading-whitespace raw Q30 pass --probe-devmotion.
d11=$(make_fixture quat_input)
add_ready_motion "$d11"
rm -f "$d11/sys/bus/iio/devices/iio:device3/in_rot_quaternion_raw"
printf '  1.0 0.0 0.0 0.0 \n' >"$d11/sys/bus/iio/devices/iio:device3/in_rot_quaternion_input"
set +e
out11=$(bash "$script" --root "$d11/root" --dt-dir "$d11/dt" --sys-dir "$d11/sys" --modinfo-file "$d11/modinfo.txt" --probe-devmotion 2>&1)
rc11=$?
set -e
assert_eq "case11_rc" "0" "$rc11"
assert_contains "case11_input" "PASS  iio_devmotion6: iio:device3 (aop-sensors-devmotion6): quaternion-only fusion live (norm=1.0000)" "$out11"

d12=$(make_fixture quat_leading_ws)
add_ready_motion "$d12"
printf '  1073741824 0 0 0\n' >"$d12/sys/bus/iio/devices/iio:device3/in_rot_quaternion_raw"
set +e
out12=$(bash "$script" --root "$d12/root" --dt-dir "$d12/dt" --sys-dir "$d12/sys" --modinfo-file "$d12/modinfo.txt" --probe-devmotion 2>&1)
rc12=$?
set -e
assert_eq "case12_rc" "0" "$rc12"
assert_contains "case12_ws" "PASS  iio_devmotion6: iio:device3 (aop-sensors-devmotion6): quaternion-only fusion live (Q30 norm=1.0000)" "$out12"

# Case 13: Truncated quaternion (<4 fields) reports fields=<n>, not raw=0.
d13=$(make_fixture quat_short)
add_ready_motion "$d13"
printf '1073741824 0 0\n' >"$d13/sys/bus/iio/devices/iio:device3/in_rot_quaternion_raw"
set +e
out13=$(bash "$script" --root "$d13/root" --dt-dir "$d13/dt" --sys-dir "$d13/sys" --modinfo-file "$d13/modinfo.txt" --probe-devmotion 2>&1)
rc13=$?
set -e
assert_eq "case13_rc" "1" "$rc13"
assert_contains "case13_fields" "FAIL  iio_devmotion6: iio:device3 (aop-sensors-devmotion6): quaternion sample malformed or non-unit (raw='1073741824 0 0', fields=3)" "$out13"

printf 'j714s-motion-check-test: %d passed, %d failed\n' "$pass_count" "$fail_count"
((fail_count == 0))
