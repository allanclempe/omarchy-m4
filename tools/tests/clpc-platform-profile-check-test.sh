#!/bin/bash
# Host tests for tools/clpc-platform-profile-check.sh and
# patches/linux-pr2549-clpc-platform-profile-no-acpi.patch (OMS-58).
# Runs as a normal user on any Linux:
#   bash tools/tests/clpc-platform-profile-check-test.sh
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd -- "$here/../.." && pwd)
checker=$repo/tools/clpc-platform-profile-check.sh
patch=$repo/patches/linux-pr2549-clpc-platform-profile-no-acpi.patch

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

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

expect_stderr_contains() {
  local name=$1 needle=$2
  if grep -qF "$needle" "$tmp/err"; then
    pass "$name"
  else
    fail "$name (stderr missing '$needle'; got: $(tr '\n' ' ' <"$tmp/err"))"
  fi
}

expect_stdout_contains() {
  local name=$1 needle=$2
  if grep -qF "$needle" "$tmp/out"; then
    pass "$name"
  else
    fail "$name (stdout missing '$needle'; got: $(tr '\n' ' ' <"$tmp/out"))"
  fi
}

# --- Kernel config fixtures ---
cat >"$tmp/config-patched" <<'EOF'
# CONFIG_ACPI is not set
CONFIG_ACPI_PLATFORM_PROFILE=y
CONFIG_APPLE_CLPC=y
EOF

cat >"$tmp/config-patched-mod" <<'EOF'
# CONFIG_ACPI is not set
CONFIG_ACPI_PLATFORM_PROFILE=m
CONFIG_APPLE_CLPC=m
EOF

cat >"$tmp/config-unpatched" <<'EOF'
# CONFIG_ACPI is not set
CONFIG_APPLE_CLPC=y
EOF

cat >"$tmp/config-no-clpc" <<'EOF'
# CONFIG_ACPI is not set
CONFIG_ACPI_PLATFORM_PROFILE=y
# CONFIG_APPLE_CLPC is not set
EOF

cat >"$tmp/config-acpi-no-profile" <<'EOF'
CONFIG_ACPI=y
# CONFIG_ACPI_PLATFORM_PROFILE is not set
CONFIG_APPLE_CLPC=y
EOF

# Large (>128 KiB) plain and gzipped configs with target symbols near the top
# to guard against SIGPIPE under pipefail.
cp "$tmp/config-patched" "$tmp/config-large"
for i in $(seq 1 3500); do
  printf 'CONFIG_DUMMY_PADDING_OPTION_%04d=y\n' "$i" >>"$tmp/config-large"
done
gzip -c "$tmp/config-large" >"$tmp/config-large.gz"

# Corrupt gzip file (valid magic bytes, truncated garbage payload).
printf '\x1f\x8b\x08\x00not-a-valid-gzip-stream' >"$tmp/config-corrupt.gz"

# --- /sys/class/platform-profile fixtures ---
mkdir -p "$tmp/class-ok/platform-profile-0"
printf 'apple-clpc\n' >"$tmp/class-ok/platform-profile-0/name"
printf 'low-power balanced performance\n' >"$tmp/class-ok/platform-profile-0/choices"
printf 'balanced\n' >"$tmp/class-ok/platform-profile-0/profile"

mkdir -p "$tmp/class-empty"

mkdir -p "$tmp/class-wrong-handler/platform-profile-0"
printf 'apple-smc\n' >"$tmp/class-wrong-handler/platform-profile-0/name"
printf 'low-power balanced performance\n' >"$tmp/class-wrong-handler/platform-profile-0/choices"
printf 'balanced\n' >"$tmp/class-wrong-handler/platform-profile-0/profile"

mkdir -p "$tmp/class-multi/platform-profile-0" "$tmp/class-multi/platform-profile-1"
printf 'other-driver\n' >"$tmp/class-multi/platform-profile-0/name"
printf 'balanced\n' >"$tmp/class-multi/platform-profile-0/choices"
printf 'balanced\n' >"$tmp/class-multi/platform-profile-0/profile"
printf 'apple-clpc\n' >"$tmp/class-multi/platform-profile-1/name"
printf 'performance balanced low-power\n' >"$tmp/class-multi/platform-profile-1/choices"
printf 'performance\n' >"$tmp/class-multi/platform-profile-1/profile"

mkdir -p "$tmp/class-partial-choices/platform-profile-0"
printf 'apple-clpc\n' >"$tmp/class-partial-choices/platform-profile-0/name"
printf 'low-power balanced\n' >"$tmp/class-partial-choices/platform-profile-0/choices"
printf 'balanced\n' >"$tmp/class-partial-choices/platform-profile-0/profile"

mkdir -p "$tmp/class-bad-profile/platform-profile-0"
printf 'apple-clpc\n' >"$tmp/class-bad-profile/platform-profile-0/name"
printf 'low-power balanced performance\n' >"$tmp/class-bad-profile/platform-profile-0/choices"
printf 'custom\n' >"$tmp/class-bad-profile/platform-profile-0/profile"

# --- powerprofilesctl fixtures ---
cat >"$tmp/ppd-ok" <<'EOF'
  performance:
    CpuDriver:	cpufreq
    PlatformDriver:	platform_profile
    Degraded:   no

* balanced:
    CpuDriver:	cpufreq
    PlatformDriver:	platform_profile

  power-saver:
    CpuDriver:	cpufreq
    PlatformDriver:	platform_profile
EOF

cat >"$tmp/ppd-placeholder" <<'EOF'
* performance:
    CpuDriver:	cpufreq
    Degraded:   no

  balanced:
    CpuDriver:	cpufreq
    PlatformDriver:	placeholder

  power-saver:
    CpuDriver:	cpufreq
    PlatformDriver:	placeholder
EOF

cat >"$tmp/ppd-perf-missing-drv" <<'EOF'
  performance:
    CpuDriver:	cpufreq
    Degraded:   no

* balanced:
    CpuDriver:	cpufreq
    PlatformDriver:	platform_profile

  power-saver:
    CpuDriver:	cpufreq
    PlatformDriver:	platform_profile
EOF

cat >"$tmp/ppd-no-performance" <<'EOF'
* balanced:
    CpuDriver:	cpufreq
    PlatformDriver:	platform_profile

  power-saver:
    CpuDriver:	cpufreq
    PlatformDriver:	platform_profile
EOF

: >"$tmp/ppd-empty"

# --- Device-tree of_node fixtures ---
make_dt_ok() {
  local dir=$1
  mkdir -p "$dir"
  printf 'apple,t6041-max-clpc\0apple,t6041-clpc\0' >"$dir/compatible"
  : >"$dir/apple,high-power-mode"
  # 2808 MHz = 0x00000af8 big-endian u32
  printf '\x00\x00\x0a\xf8' >"$dir/apple,low-power-frequency-max-mhz"
  printf '\x00\x00\x00\x42' >"$dir/apple,smc"
}

make_dt_ok "$tmp/dt-ok"

make_dt_ok "$tmp/dt-no-hp"
rm -f "$tmp/dt-no-hp/apple,high-power-mode"

make_dt_ok "$tmp/dt-no-lp"
rm -f "$tmp/dt-no-lp/apple,low-power-frequency-max-mhz"

make_dt_ok "$tmp/dt-no-smc"
rm -f "$tmp/dt-no-smc/apple,smc"

make_dt_ok "$tmp/dt-bad-lp-len"
printf '\x0a\xf8' >"$tmp/dt-bad-lp-len/apple,low-power-frequency-max-mhz"

make_dt_ok "$tmp/dt-zero-lp"
printf '\x00\x00\x00\x00' >"$tmp/dt-zero-lp/apple,low-power-frequency-max-mhz"

mkdir -p "$tmp/drv-auto/5048aa000.power-management:performance-controller@1"
ln -s "$tmp/dt-ok" "$tmp/drv-auto/5048aa000.power-management:performance-controller@1/of_node"
mkdir -p "$tmp/drv-empty"

# --- Functional test cases ---
expect_rc "patched 3.1 mock state passes default check" 0 \
  bash "$checker" --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-ok"
expect_stdout_contains "patched 3.1 stdout reports decoded DT MHz" "low_power_max_mhz=2808"

expect_rc "patched 3.1 mock state passes --require-dt" 0 \
  bash "$checker" --require-dt --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-ok"

expect_rc "patched 3.1 state passes with large (>128 KiB) gzipped config without SIGPIPE" 0 \
  bash "$checker" --config "$tmp/config-large.gz" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-ok"

expect_rc "patched 3.1 state passes with large (>128 KiB) plain config" 0 \
  bash "$checker" --config "$tmp/config-large" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-ok"

expect_rc "modular CONFIG_ACPI_PLATFORM_PROFILE=m and CONFIG_APPLE_CLPC=m passes" 0 \
  bash "$checker" --config "$tmp/config-patched-mod" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-ok"

expect_rc "auto-discovered CLPC driver of_node symlink passes --require-dt" 0 \
  bash "$checker" --require-dt --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-driver-dir "$tmp/drv-auto" --ppd-output "$tmp/ppd-ok"

expect_rc "unpatched 2.3 state (no ACPI_PLATFORM_PROFILE, missing class dir, placeholder) fails" 1 \
  bash "$checker" --config "$tmp/config-unpatched" --class-dir "$tmp/does-not-exist-class" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-placeholder"
expect_stderr_contains "unpatched 2.3 stderr mentions PR #2549" "aurora-silicon/linux#2549"
expect_stderr_contains "unpatched 2.3 stderr flags placeholder" "PlatformDriver: placeholder"

expect_rc "empty platform-profile class directory fails" 1 \
  bash "$checker" --config "$tmp/config-patched" --class-dir "$tmp/class-empty" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-ok"

expect_rc "wrong handler (apple-smc instead of apple-clpc) fails" 1 \
  bash "$checker" --config "$tmp/config-patched" --class-dir "$tmp/class-wrong-handler" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-ok"

expect_rc "multiple handlers with apple-clpc at platform-profile-1 passes" 0 \
  bash "$checker" --config "$tmp/config-patched" --class-dir "$tmp/class-multi" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-ok"

expect_rc "apple-clpc missing performance choice fails" 1 \
  bash "$checker" --config "$tmp/config-patched" --class-dir "$tmp/class-partial-choices" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-ok"

expect_rc "apple-clpc active profile not in choices fails" 1 \
  bash "$checker" --config "$tmp/config-patched" --class-dir "$tmp/class-bad-profile" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-ok"

expect_rc "powerprofilesctl placeholder fails even when sysfs and kconfig pass" 1 \
  bash "$checker" --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-placeholder"

expect_rc "powerprofilesctl performance missing platform_profile driver fails" 1 \
  bash "$checker" --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-perf-missing-drv"

expect_rc "powerprofilesctl missing performance profile entry fails" 1 \
  bash "$checker" --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-no-performance"

expect_rc "powerprofilesctl skipped (--ppd-cmd none) passes when kernel checks pass" 0 \
  bash "$checker" --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-ok" --ppd-cmd none
expect_stdout_contains "skipped ppd reports unavail" "powerprofilesctl: unavail"

expect_rc "empty powerprofilesctl output fails" 1 \
  bash "$checker" --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-empty"

expect_rc "skipped kernel config (--config none) passes when sysfs and ppd pass" 0 \
  bash "$checker" --config none --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-ok"

expect_rc "kernel config without CONFIG_APPLE_CLPC fails" 1 \
  bash "$checker" --config "$tmp/config-no-clpc" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-ok"

expect_rc "kernel config with ACPI=y but ACPI_PLATFORM_PROFILE=n fails" 1 \
  bash "$checker" --config "$tmp/config-acpi-no-profile" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-ok"

expect_rc "missing CLPC DT node passes default check" 0 \
  bash "$checker" --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-driver-dir "$tmp/drv-empty" --ppd-output "$tmp/ppd-ok"
expect_stdout_contains "missing DT reports unavail" "clpc_dt: unavail"

expect_rc "missing CLPC DT node fails --require-dt" 1 \
  bash "$checker" --require-dt --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-driver-dir "$tmp/drv-empty" --ppd-output "$tmp/ppd-ok"

expect_rc "DT missing apple,high-power-mode passes default check" 0 \
  bash "$checker" --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-no-hp" --ppd-output "$tmp/ppd-ok"

expect_rc "DT missing apple,high-power-mode fails --require-dt" 1 \
  bash "$checker" --require-dt --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-no-hp" --ppd-output "$tmp/ppd-ok"

expect_rc "DT missing apple,low-power-frequency-max-mhz fails --require-dt" 1 \
  bash "$checker" --require-dt --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-no-lp" --ppd-output "$tmp/ppd-ok"

expect_rc "DT missing apple,smc phandle fails --require-dt" 1 \
  bash "$checker" --require-dt --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-no-smc" --ppd-output "$tmp/ppd-ok"

expect_rc "DT malformed apple,low-power-frequency-max-mhz length fails" 1 \
  bash "$checker" --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-bad-lp-len" --ppd-output "$tmp/ppd-ok"

expect_rc "DT zero apple,low-power-frequency-max-mhz fails" 1 \
  bash "$checker" --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-zero-lp" --ppd-output "$tmp/ppd-ok"

# --- Exit-2 input / usage error cases ---
expect_rc "unknown option exits 2" 2 \
  bash "$checker" --unknown-flag

expect_rc "explicit missing --config exits 2" 2 \
  bash "$checker" --config "$tmp/no-such-config" --class-dir "$tmp/class-ok"

expect_rc "corrupt gzip --config exits 2" 2 \
  bash "$checker" --config "$tmp/config-corrupt.gz" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/ppd-ok"

expect_rc "explicit missing --clpc-of-node exits 2" 2 \
  bash "$checker" --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/no-such-dt" --ppd-output "$tmp/ppd-ok"

expect_rc "explicit missing --ppd-output exits 2" 2 \
  bash "$checker" --config "$tmp/config-patched" --class-dir "$tmp/class-ok" \
    --clpc-of-node "$tmp/dt-ok" --ppd-output "$tmp/no-such-ppd"

# --- Verify patches/linux-pr2549-clpc-platform-profile-no-acpi.patch ---
if [[ -f $patch ]] &&
   git apply --stat "$patch" >"$tmp/stat" 2>"$tmp/stat-err" &&
   grep -qF 'arch/arm64/configs/asahi.config' "$tmp/stat" &&
   grep -qF 'drivers/Makefile' "$tmp/stat" &&
   grep -qF 'drivers/acpi/Kconfig' "$tmp/stat" &&
   grep -qF 'drivers/acpi/platform_profile.c' "$tmp/stat" &&
   grep -qF 'drivers/soc/apple/Kconfig' "$tmp/stat" &&
   grep -qF '+CONFIG_ACPI_PLATFORM_PROFILE=y' "$patch" &&
   grep -qF '+obj-$(CONFIG_ACPI_PLATFORM_PROFILE)' "$patch" &&
   grep -qF '+	select ACPI_PLATFORM_PROFILE' "$patch" &&
   grep -qF 'Signed-off-by: Diljit Singh <hey@djdev.me>' "$patch" &&
   awk '/^---$/ { exit 0 } /^[A-Za-z-]+-[Bb]y:/ && $0 != "Signed-off-by: Diljit Singh <hey@djdev.me>" { exit 1 }' "$patch"; then
  pass "PR #2549 patch parses cleanly with all 5 files and human-only sign-off"
else
  fail "PR #2549 patch missing expected files, hunks, or clean attribution"
fi

# Apply non-platform_profile.c hunks to minimal pre-PR#2549 fixtures.
mkdir -p "$tmp/tree/arch/arm64/configs" "$tmp/tree/drivers/soc/apple"
cat >"$tmp/tree/arch/arm64/configs/asahi.config" <<'EOF'
CONFIG_APPLE_T6041_CIO_RECONFIG=y
CONFIG_APPLE_PMC=y
CONFIG_APPLE_CLUSTER_PWRGATE=y
CONFIG_APPLE_CLPC=y
CONFIG_APPLE_MCC=y
CONFIG_APPLE_DISPLAY_GATE=y
CONFIG_APPLE_PMP=m
EOF

cat >"$tmp/tree/drivers/Makefile" <<'EOF'
obj-y				+= idle/
obj-y				+= char/ipmi/

obj-$(CONFIG_ACPI)		+= acpi/

# PnP must come after ACPI since it will eventually need to check if acpi
# was used and do nothing if so
EOF

cat >"$tmp/tree/drivers/soc/apple/Kconfig" <<'EOF'
config APPLE_CLPC
	depends on ARCH_APPLE || COMPILE_TEST
	depends on (APPLE_PMC || !APPLE_PMC) && CPU_FREQ
	depends on MFD_MACSMC || !MFD_MACSMC
	select ACPI_PLATFORM_PROFILE if ACPI
	default ARCH_APPLE
	help
	  Raises the DRAM controller and SoC fabric performance floors of the
EOF

if git -C "$tmp/tree" apply --check \
     --include=arch/arm64/configs/asahi.config \
     --include=drivers/Makefile \
     --include=drivers/soc/apple/Kconfig \
     "$patch" 2>"$tmp/apply-err"; then
  pass "PR #2549 Kconfig/Makefile/asahi.config hunks apply cleanly to pre-PR#2549 fixtures"
else
  fail "PR #2549 fixture apply failed: $(cat "$tmp/apply-err")"
fi

if ((fails)); then
  echo "clpc-platform-profile-check tests: $fails of $n failed" >&2
  exit 1
fi
echo "clpc-platform-profile-check tests: $n passed"
