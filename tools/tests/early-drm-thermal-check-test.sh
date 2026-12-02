#!/bin/bash
# Host tests for tools/early-drm-thermal-check.sh and
# patches/linux-t6041-gpu-thermal-sustainable-power.patch (OMS-69).
# Runs as a normal user on any Linux:
#   bash tools/tests/early-drm-thermal-check-test.sh
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd -- "$here/../.." && pwd)
checker=$repo/tools/early-drm-thermal-check.sh
patch=$repo/patches/linux-t6041-gpu-thermal-sustainable-power.patch

tmp=$(mktemp -d)
trap 'chmod -R u+rwx "$tmp" 2>/dev/null || true; rm -rf "$tmp"' EXIT

fails=0
n=0

pass() {
  n=$((n + 1))
  echo "ok: $1"
}

fail() {
  n=$((n + 1))
  fails=$((fails + 1))
  echo "FAIL: $1" >&2
}

expect_rc() {
  local name=$1 want_rc=$2
  shift 2
  local rc=0
  "$@" >"$tmp/out" 2>"$tmp/err" || rc=$?
  if [[ $rc == "$want_rc" ]]; then
    pass "$name"
  else
    fail "$name (exit $rc, want $want_rc; out=$(tr '\n' ' ' <"$tmp/out") err=$(tr '\n' ' ' <"$tmp/err"))"
  fi
}

expect_stdout_contains() {
  local name=$1 needle=$2
  if grep -qF -- "$needle" "$tmp/out"; then
    pass "$name"
  else
    fail "$name (stdout missing '$needle'; got: $(tr '\n' ' ' <"$tmp/out"))"
  fi
}

expect_stderr_contains() {
  local name=$1 needle=$2
  if grep -qF -- "$needle" "$tmp/err"; then
    pass "$name"
  else
    fail "$name (stderr missing '$needle'; got: $(tr '\n' ' ' <"$tmp/err"))"
  fi
}

# Helper to create a mock thermal_zone directory.
# Args: root zone_name type policy sp k_po k_pu k_i passive_cnt cdev_cnt temp_val
make_zone() {
  local root=$1 zname=$2 ztype=$3 policy=$4 sp=$5 k_po=$6 k_pu=$7 k_i=$8 passive_cnt=$9 cdev_cnt=${10} temp_val=${11}
  local zdir=$root/$zname
  mkdir -p "$zdir"
  printf '%s\n' "$ztype" >"$zdir/type"
  printf '%s\n' "$policy" >"$zdir/policy"
  printf '%s\n' "$sp" >"$zdir/sustainable_power"
  printf '%s\n' "$k_po" >"$zdir/k_po"
  printf '%s\n' "$k_pu" >"$zdir/k_pu"
  printf '%s\n' "$k_i" >"$zdir/k_i"
  local i
  for ((i = 0; i < passive_cnt; i++)); do
    printf 'passive\n' >"$zdir/trip_point_${i}_type"
    printf '%d\n' $((90000 + i * 11000)) >"$zdir/trip_point_${i}_temp"
  done
  printf 'critical\n' >"$zdir/trip_point_${passive_cnt}_type"
  printf '118000\n' >"$zdir/trip_point_${passive_cnt}_temp"
  for ((i = 0; i < cdev_cnt; i++)); do
    mkdir -p "$root/cooling_device${i}"
    ln -s "../cooling_device${i}" "$zdir/cdev${i}"
  done
  if [[ $temp_val != "__OMIT__" ]]; then
    printf '%s\n' "$temp_val" >"$zdir/temp"
  fi
}

# --- Thermal sysfs fixtures ---

# 1. Clean patched J616c thermal tree (48 W sustainable_power on gpu0..3).
tz_clean=$tmp/tz-clean
mkdir -p "$tz_clean"
make_zone "$tz_clean" thermal_zone1 cpu-die-thermal power_allocator 48000 12288 24576 1228 2 4 47500
make_zone "$tz_clean" thermal_zone18 gpu0-thermal power_allocator 48000 4468 8936 893 2 3 49200
make_zone "$tz_clean" thermal_zone19 gpu1-thermal power_allocator 48000 4468 8936 893 2 3 49500
make_zone "$tz_clean" thermal_zone20 gpu2-thermal power_allocator 48000 4468 8936 893 2 3 49100
make_zone "$tz_clean" thermal_zone21 gpu3-thermal power_allocator 48000 4468 8936 893 2 3 49600

# 2. Unpatched J616c thermal tree (sustainable_power=0, k_po=0, k_pu=0, k_i=1).
tz_unpatched=$tmp/tz-unpatched
mkdir -p "$tz_unpatched"
make_zone "$tz_unpatched" thermal_zone1 cpu-die-thermal power_allocator 48000 12288 24576 1228 2 4 49000
make_zone "$tz_unpatched" thermal_zone18 gpu0-thermal power_allocator 0 0 0 1 2 3 45000
make_zone "$tz_unpatched" thermal_zone19 gpu1-thermal power_allocator 0 0 0 1 2 3 45000
make_zone "$tz_unpatched" thermal_zone20 gpu2-thermal power_allocator 0 0 0 1 2 3 45000
make_zone "$tz_unpatched" thermal_zone21 gpu3-thermal power_allocator 0 0 0 1 2 3 45000

# 3. Missing cooling devices on gpu0-thermal.
tz_no_cdev=$tmp/tz-no-cdev
mkdir -p "$tz_no_cdev"
make_zone "$tz_no_cdev" thermal_zone18 gpu0-thermal power_allocator 48000 4468 8936 893 2 0 46000

# 4. Non-power_allocator policy with sustainable_power=0 (allowed).
tz_stepwise=$tmp/tz-stepwise
mkdir -p "$tz_stepwise"
make_zone "$tz_stepwise" thermal_zone18 gpu0-thermal step_wise 0 0 0 0 2 3 46000

# 5. Numeric sorting fixture (thermal_zone2, thermal_zone18, thermal_zone100).
tz_sort=$tmp/tz-sort
mkdir -p "$tz_sort"
make_zone "$tz_sort" thermal_zone100 gpu2-thermal power_allocator 48000 4468 8936 893 2 3 50000
make_zone "$tz_sort" thermal_zone2 gpu0-thermal power_allocator 48000 4468 8936 893 2 3 48000
make_zone "$tz_sort" thermal_zone18 gpu1-thermal power_allocator 48000 4468 8936 893 2 3 49000

# 6. Empty thermal dir.
tz_empty=$tmp/tz-empty
mkdir -p "$tz_empty"

# --- Kernel log fixtures ---

cat >"$tmp/log-clean" <<'EOF'
Dec 02 21:21:14 archlinux kernel: thermal_sys: Registered thermal governor 'fair_share'
Dec 02 21:21:14 archlinux kernel: thermal_sys: Registered thermal governor 'step_wise'
Dec 02 21:21:14 archlinux kernel: thermal_sys: Registered thermal governor 'power_allocator'
Dec 02 21:21:14 archlinux kernel: [drm] Initialized simpledrm 1.0.0 for 108d1474000.framebuffer on minor 0
Dec 02 21:21:15 archlinux kernel: [drm] Initialized apple 1.0.0 for display-subsystem on minor 2
Dec 02 21:21:15 archlinux kernel: apple-drm display-subsystem: [drm] fb0: appledrmfb frame buffer device
EOF

cat >"$tmp/log-fw27-xr24-only" <<'EOF'
Dec 02 21:21:14 archlinux kernel: thermal_sys: Registered thermal governor 'power_allocator'
Dec 02 21:21:15 archlinux kernel: [drm] Initialized apple 1.0.0 for display-subsystem on minor 2
Dec 02 21:21:15 archlinux kernel: apple-drm display-subsystem: [drm] format XR24 little-endian (0x34325258) not supported
Dec 02 21:21:15 archlinux kernel: apple-drm display-subsystem: [drm] format XR24 little-endian (0x34325258) not supported
Dec 02 21:21:15 archlinux kernel: apple-drm display-subsystem: [drm] format XR24 little-endian (0x34325258) not supported
Dec 02 21:21:15 archlinux kernel: apple-drm display-subsystem: [drm] format XR24 little-endian (0x34325258) not supported
Dec 02 21:21:15 archlinux kernel: apple-drm display-subsystem: [drm] format XR24 little-endian (0x34325258) not supported
Dec 02 21:21:15 archlinux kernel: apple-drm display-subsystem: [drm] No compatible format found
Dec 02 21:21:15 archlinux kernel: apple-drm display-subsystem: [drm] fb0: appledrmfb frame buffer device
EOF

cat >"$tmp/log-j616c-unpatched" <<'EOF'
Dec 02 21:21:14 archlinux kernel: thermal_sys: Registered thermal governor 'power_allocator'
Dec 02 21:21:14 archlinux kernel: thermal thermal_zone18: power_allocator: sustainable_power will be estimated
Dec 02 21:21:14 archlinux kernel: thermal thermal_zone19: power_allocator: sustainable_power will be estimated
Dec 02 21:21:14 archlinux kernel: thermal thermal_zone20: power_allocator: sustainable_power will be estimated
Dec 02 21:21:14 archlinux kernel: thermal thermal_zone21: power_allocator: sustainable_power will be estimated
Dec 02 21:21:15 archlinux kernel: [drm] Initialized apple 1.0.0 for display-subsystem on minor 2
Dec 02 21:21:15 archlinux kernel: apple-drm display-subsystem: [drm] format XR24 little-endian (0x34325258) not supported
Dec 02 21:21:15 archlinux kernel: apple-drm display-subsystem: [drm] format XR24 little-endian (0x34325258) not supported
Dec 02 21:21:15 archlinux kernel: apple-drm display-subsystem: [drm] format XR24 little-endian (0x34325258) not supported
Dec 02 21:21:15 archlinux kernel: apple-drm display-subsystem: [drm] format XR24 little-endian (0x34325258) not supported
Dec 02 21:21:15 archlinux kernel: apple-drm display-subsystem: [drm] format XR24 little-endian (0x34325258) not supported
Dec 02 21:21:15 archlinux kernel: apple-drm display-subsystem: [drm] No compatible format found
Dec 02 21:21:15 archlinux kernel: apple-drm display-subsystem: [drm] fb0: appledrmfb frame buffer device
EOF

cat >"$tmp/log-xr24-no-fbdev" <<'EOF'
[    4.100000] [drm] Initialized apple 1.0.0 for display-subsystem on minor 2
[    4.101000] apple-drm display-subsystem: [drm] format XR24 little-endian (0x34325258) not supported
[    4.102000] apple-drm display-subsystem: [drm] No compatible format found
EOF

cat >"$tmp/log-non-xr24-fmt" <<'EOF'
[    4.100000] [drm] Initialized apple 1.0.0 for display-subsystem on minor 2
[    4.101000] apple-drm display-subsystem: [drm] format AR24 little-endian (0x34325241) not supported
[    4.102000] apple-drm display-subsystem: [drm] fb0: appledrmfb frame buffer device
EOF

cat >"$tmp/log-fbdev-fail" <<'EOF'
[    4.100000] [drm] Initialized apple 1.0.0 for display-subsystem on minor 2
[    4.101000] apple-drm display-subsystem: [drm] fbdev: Failed to setup emulation (ret=-22)
EOF

cat >"$tmp/log-dcp-fmt-warn" <<'EOF'
[    4.100000] [drm] Initialized apple 1.0.0 for display-subsystem on minor 2
[    4.101000] apple-drm display-subsystem: [drm] fb0: appledrmfb frame buffer device
[    5.200000] DRM format 34325258 not supported in DCP
EOF

cat >"$tmp/log-thermal-errors" <<'EOF'
[    1.100000] thermal thermal_zone18: power_allocator: binding failed
[    1.101000] thermal thermal_zone19: power_allocator: cpufreq-cpu0 is not a power actor
[    1.102000] thermal_sys: Failed to parse trip points for /thermal-zones/gpu0-thermal id=23
[    1.103000] thermal_sys: Invalid cooling-device entry
[    1.104000] thermal thermal_zone20: failed to read out thermal zone (-5)
[    4.100000] [drm] Initialized apple 1.0.0 for display-subsystem on minor 2
[    4.101000] apple-drm display-subsystem: [drm] fb0: appledrmfb frame buffer device
EOF

# Large log (>300 KiB) for SIGPIPE verification.
{
  for ((i = 0; i < 4500; i++)); do
    printf '[%8d.000000] noise: kernel padding line %04d for large-log sigpipe test 0123456789abcdef\n' "$i" "$i"
  done
  cat "$tmp/log-j616c-unpatched"
} >"$tmp/log-large"

# --- Test cases ---

# 1. Clean log + clean patched thermal dir.
expect_rc "clean log + patched thermal dir exits 0" 0 \
  bash "$checker" --dmesg "$tmp/log-clean" --thermal-dir "$tz_clean" --require-gpu-zones
expect_stdout_contains "clean reports drm_fbdev_registered=1" "drm_fbdev_registered: 1"
expect_stdout_contains "clean reports cpu_die_sustainable_power_mw=48000" "cpu_die_sustainable_power_mw: 48000"
expect_stdout_contains "clean reports 4 healthy gpu zones" \
  "gpu_thermal_zones: count=4 zero_sustainable=0 uninit_pid=0 missing_cdev=0 gated_temp=0 temp_errors=0"
expect_stdout_contains "clean reports gpu0-thermal PID gains" \
  "gpu_thermal_zone: thermal_zone18 type=gpu0-thermal policy=power_allocator sustainable_power=48000 k_po=4468 k_pu=8936 k_i=893 cdevs=3 passive_trips=2 temp=49200mC"

# 2. fw27 XR24 fbdev warnings only + patched thermal dir: strict fails, allow passes.
expect_rc "fw27 XR24 warnings fail in strict mode" 1 \
  bash "$checker" --dmesg "$tmp/log-fw27-xr24-only" --thermal-dir "$tz_clean"
expect_stdout_contains "fw27 reports xr24=5" "drm_format_unsupported: total=5 xr24=5 detail=XR24(x5)"
expect_stdout_contains "fw27 reports no_compat_format=1" "drm_no_compat_format: 1"
expect_stderr_contains "fw27 stderr mentions XR24" "early DRM fbdev probe rejected XR24"

expect_rc "fw27 XR24 warnings pass with --allow-xr24-fbdev-warn when appledrmfb registered" 0 \
  bash "$checker" --dmesg "$tmp/log-fw27-xr24-only" --thermal-dir "$tz_clean" --allow-xr24-fbdev-warn

# 3. --allow-xr24-fbdev-warn never masks real DRM failures.
expect_rc "XR24 warnings without appledrmfb still fail with --allow-xr24-fbdev-warn" 1 \
  bash "$checker" --dmesg "$tmp/log-xr24-no-fbdev" --thermal-dir "$tz_clean" --allow-xr24-fbdev-warn
expect_stderr_contains "missing appledrmfb reported" "appledrmfb did not register"

expect_rc "non-XR24 format unsupported fails even with --allow-xr24-fbdev-warn" 1 \
  bash "$checker" --dmesg "$tmp/log-non-xr24-fmt" --thermal-dir "$tz_clean" --allow-xr24-fbdev-warn
expect_stdout_contains "non-XR24 reports AR24 detail" "drm_format_unsupported: total=1 xr24=0 detail=AR24(x1)"
expect_stderr_contains "non-XR24 stderr mentions non-XR24" "non-XR24 unsupported DRM format"

expect_rc "fbdev setup failure fails even with --allow-xr24-fbdev-warn" 1 \
  bash "$checker" --dmesg "$tmp/log-fbdev-fail" --thermal-dir "$tz_clean" --allow-xr24-fbdev-warn
expect_stdout_contains "fbdev setup failure counted" "drm_fbdev_errors: fbdev=1 dcp_format=0"

expect_rc "DCP unsupported surface format warning fails" 1 \
  bash "$checker" --dmesg "$tmp/log-dcp-fmt-warn" --thermal-dir "$tz_clean" --allow-xr24-fbdev-warn
expect_stdout_contains "DCP format warning counted" "drm_fbdev_errors: fbdev=0 dcp_format=1"

# 4. Unpatched J616c fixture (both XR24 and gpu0..3-thermal warnings + sysfs).
expect_rc "unpatched J616c fixture exits 1" 1 \
  bash "$checker" --dmesg "$tmp/log-j616c-unpatched" --thermal-dir "$tz_unpatched"
expect_stdout_contains "unpatched annotates thermal zones with sysfs types" \
  "thermal_sustainable_est_warns: total=4 zones=thermal_zone18(gpu0-thermal),thermal_zone19(gpu1-thermal),thermal_zone20(gpu2-thermal),thermal_zone21(gpu3-thermal)"
expect_stdout_contains "unpatched counts zero_sustainable=4 and uninit_pid=4" \
  "gpu_thermal_zones: count=4 zero_sustainable=4 uninit_pid=4 missing_cdev=0 gated_temp=0 temp_errors=0"
expect_stderr_contains "unpatched stderr flags gpu0-thermal sustainable_power=0" \
  "gpu0-thermal (thermal_zone18): sustainable_power=0"

expect_rc "unpatched J616c still exits 1 with --allow-xr24-fbdev-warn" 1 \
  bash "$checker" --dmesg "$tmp/log-j616c-unpatched" --thermal-dir "$tz_unpatched" --allow-xr24-fbdev-warn

# 5. --skip-thermal keeps raw thermal_zoneN names and skips sysfs output.
expect_rc "unpatched log with --skip-thermal exits 1" 1 \
  bash "$checker" --dmesg "$tmp/log-j616c-unpatched" --skip-thermal
expect_stdout_contains "skip-thermal reports skipped" "thermal_dir: skipped"
expect_stdout_contains "skip-thermal keeps unannotated zone names" \
  "thermal_sustainable_est_warns: total=4 zones=thermal_zone18,thermal_zone19,thermal_zone20,thermal_zone21"

# 6. Thermal power_allocator & thermal_sys / cooling-map errors in kernel log.
expect_rc "thermal power_allocator and thermal_of log errors exit 1" 1 \
  bash "$checker" --dmesg "$tmp/log-thermal-errors" --thermal-dir "$tz_clean"
expect_stdout_contains "counts power_allocator=2 other=3" \
  "thermal_log_errors: power_allocator=2 other=3"
expect_stderr_contains "stderr reports power_allocator failure" \
  "power_allocator binding/allocation/actor failure(s)"
expect_stderr_contains "stderr reports other thermal errors" \
  "thermal zone / cooling-map error(s)"

# 7. Missing cooling devices on passive GPU zone fails.
expect_rc "gpu zone with 0 cdevs exits 1" 1 \
  bash "$checker" --dmesg "$tmp/log-clean" --thermal-dir "$tz_no_cdev"
expect_stdout_contains "missing_cdev=1 reported" "missing_cdev=1"
expect_stderr_contains "stderr reports 0 cooling devices" "0 cooling devices bound"

# 8. Non-power_allocator governor with sustainable_power=0 passes.
expect_rc "step_wise governor with sustainable_power=0 exits 0" 0 \
  bash "$checker" --dmesg "$tmp/log-clean" --thermal-dir "$tz_stepwise"

# 9. Empty thermal dir without vs with --require-gpu-zones.
expect_rc "empty thermal dir passes without --require-gpu-zones" 0 \
  bash "$checker" --dmesg "$tmp/log-clean" --thermal-dir "$tz_empty"
expect_rc "empty thermal dir fails with --require-gpu-zones" 1 \
  bash "$checker" --dmesg "$tmp/log-clean" --thermal-dir "$tz_empty" --require-gpu-zones

# 10. Numeric sorting of thermal_zone2, thermal_zone18, thermal_zone100.
expect_rc "numeric thermal_zone sorting exits 0" 0 \
  bash "$checker" --dmesg "$tmp/log-clean" --thermal-dir "$tz_sort"
order=$(awk '/^gpu_thermal_zone: / { printf "%s,", $2 }' "$tmp/out")
if [[ $order == "thermal_zone2,thermal_zone18,thermal_zone100," ]]; then
  pass "thermal zones sorted numerically (2, 18, 100)"
else
  fail "thermal zone order wrong: got '$order'"
fi

# 11. Gated GPU temp (ENODATA via 'No data available') is tolerated, not a failure.
stub_enodata=$tmp/stub-enodata
mkdir -p "$stub_enodata"
real_cat=$(command -v cat)
cat >"$stub_enodata/cat" <<EOF
#!/bin/bash
if [[ \${1:-} == */thermal_zone18/temp ]]; then
  echo "cat: \$1: No data available" >&2
  exit 1
fi
exec "$real_cat" "\$@"
EOF
chmod +x "$stub_enodata/cat"
expect_rc "gated GPU temp (ENODATA) exits 0" 0 \
  env PATH="$stub_enodata:$PATH" bash "$checker" --dmesg "$tmp/log-clean" --thermal-dir "$tz_clean"
expect_stdout_contains "gated temp counted" "gated_temp=1 temp_errors=0"
expect_stdout_contains "gated temp labeled" "thermal_zone18 type=gpu0-thermal"
expect_stdout_contains "gated temp string" "temp=gated(ENODATA)"

# 12. Unexpected error reading temp fails.
stub_eio=$tmp/stub-eio
mkdir -p "$stub_eio"
cat >"$stub_eio/cat" <<EOF
#!/bin/bash
if [[ \${1:-} == */thermal_zone18/temp ]]; then
  echo "cat: \$1: Input/output error" >&2
  exit 1
fi
exec "$real_cat" "\$@"
EOF
chmod +x "$stub_eio/cat"
expect_rc "unexpected temp read error (EIO) exits 1" 1 \
  env PATH="$stub_eio:$PATH" bash "$checker" --dmesg "$tmp/log-clean" --thermal-dir "$tz_clean"
expect_stdout_contains "temp_errors=1 reported" "temp_errors=1"
expect_stdout_contains "temp=error labeled" "temp=error"

# 13. Large log (>300 KiB) passes through full-EOF awk without SIGPIPE.
expect_rc "large >300 KiB log parsed without SIGPIPE" 1 \
  bash "$checker" --dmesg "$tmp/log-large" --thermal-dir "$tz_unpatched"
expect_stdout_contains "large log catches tail XR24" "drm_format_unsupported: total=5 xr24=5"
expect_stdout_contains "large log catches tail thermal warns" "thermal_sustainable_est_warns: total=4"

# 14. Environment overrides DMESG_FILE and THERMAL_DIR.
expect_rc "DMESG_FILE + THERMAL_DIR env overrides exit 0" 0 \
  env DMESG_FILE="$tmp/log-clean" THERMAL_DIR="$tz_clean" bash "$checker"

# 15. dmesg fallback when journalctl is unavailable.
stub_dmesg=$tmp/stub-dmesg
mkdir -p "$stub_dmesg"
cat >"$stub_dmesg/journalctl" <<'EOF'
#!/bin/bash
exit 1
EOF
cat >"$stub_dmesg/dmesg" <<EOF
#!/bin/bash
"$real_cat" "$tmp/log-clean"
EOF
chmod +x "$stub_dmesg/journalctl" "$stub_dmesg/dmesg"
expect_rc "falls back to dmesg when journalctl fails" 0 \
  env PATH="$stub_dmesg:$PATH" bash "$checker" --thermal-dir "$tz_clean"
expect_stdout_contains "reports dmesg source" "source: dmesg"

# 16. Exit-2 usage and input error paths.
expect_rc "unknown option exits 2" 2 bash "$checker" --bogus
expect_rc "--dmesg and --boot conflict exits 2" 2 \
  bash "$checker" --dmesg "$tmp/log-clean" --boot 0 --skip-thermal
expect_rc "--thermal-dir and --skip-thermal conflict exits 2" 2 \
  bash "$checker" --dmesg "$tmp/log-clean" --thermal-dir "$tz_clean" --skip-thermal
expect_rc "--require-gpu-zones and --skip-thermal conflict exits 2" 2 \
  bash "$checker" --dmesg "$tmp/log-clean" --require-gpu-zones --skip-thermal
expect_rc "unreadable --dmesg exits 2" 2 \
  bash "$checker" --dmesg "$tmp/does-not-exist" --skip-thermal
expect_rc "missing --thermal-dir exits 2" 2 \
  bash "$checker" --dmesg "$tmp/log-clean" --thermal-dir "$tmp/no-such-dir"

stub_nolog=$tmp/stub-nolog
mkdir -p "$stub_nolog"
cat >"$stub_nolog/journalctl" <<'EOF'
#!/bin/bash
exit 1
EOF
cat >"$stub_nolog/dmesg" <<'EOF'
#!/bin/bash
exit 1
EOF
chmod +x "$stub_nolog/journalctl" "$stub_nolog/dmesg"
expect_rc "no readable kernel log source exits 2" 2 \
  env PATH="$stub_nolog:$PATH" bash "$checker" --skip-thermal

# 17. Patch integrity checks for patches/linux-t6041-gpu-thermal-sustainable-power.patch.
if [[ -f $patch && -s $patch ]]; then
  pass "gpu thermal patch file exists and is non-empty"
else
  fail "gpu thermal patch file missing or empty ($patch)"
fi

if grep -qF "a/arch/arm64/boot/dts/apple/t6041-j614c-j616c.dtsi" "$patch"; then
  pass "patch targets t6041-j614c-j616c.dtsi"
else
  fail "patch does not target t6041-j614c-j616c.dtsi"
fi

sp_adds=$(grep -c $'^+\t\t\tsustainable-power = <48000>;$' "$patch" || true)
if [[ $sp_adds == "4" ]]; then
  pass "patch adds sustainable-power = <48000> to all 4 GPU zones"
else
  fail "expected 4 sustainable-power additions, got $sp_adds"
fi

if grep -qF "Signed-off-by: Allan Clempe <allan.clempe@gmail.com>" "$patch"; then
  pass "patch carries human Signed-off-by"
else
  fail "patch missing human Signed-off-by"
fi

# Verify patch hunks apply cleanly to a pre-patch fixture of t6041-j614c-j616c.dtsi.
mkdir -p "$tmp/tree/arch/arm64/boot/dts/apple"
cat >"$tmp/tree/arch/arm64/boot/dts/apple/t6041-j614c-j616c.dtsi" <<'EOF'
		 * 90 C), and they shut down at 118 C after three samples. Each
		 * zone reads one of the GPU's hotter sensors; which cluster each
		 * sits on is not known, and under load they read within 1 C.
		 */
		gpu0-thermal {
			polling-delay-passive = <1000>;
			polling-delay = <5000>;
			critical-samples = <3>;
			thermal-sensors = <&smc_hwmon 23>;	/* Tg05 */

			trips {
		gpu1-thermal {
			polling-delay-passive = <1000>;
			polling-delay = <5000>;
			critical-samples = <3>;
			thermal-sensors = <&smc_hwmon 39>;	/* Tg1V */

			trips {
		gpu2-thermal {
			polling-delay-passive = <1000>;
			polling-delay = <5000>;
			critical-samples = <3>;
			thermal-sensors = <&smc_hwmon 46>;	/* Tg2Q */

			trips {
		gpu3-thermal {
			polling-delay-passive = <1000>;
			polling-delay = <5000>;
			critical-samples = <3>;
			thermal-sensors = <&smc_hwmon 54>;	/* Tg3q */

			trips {
EOF
if git -C "$tmp/tree" apply --check "$patch" 2>"$tmp/apply-err"; then
  pass "patch applies cleanly to pre-patch t6041-j614c-j616c.dtsi fixture"
else
  fail "patch fixture apply failed: $(cat "$tmp/apply-err")"
fi

echo ""
echo "early-drm-thermal-check-test: $((n - fails)) passed, $fails failed (total $n)"
((fails == 0))
