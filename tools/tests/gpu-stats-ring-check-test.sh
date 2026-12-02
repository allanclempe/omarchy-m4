#!/bin/bash
# Host tests for tools/gpu-stats-ring-check.sh and
# patches/linux-t6041-26b123-gpu-stats-tag32.patch (OMS-50).
# Runs as a normal user on any Linux:
#   bash tools/tests/gpu-stats-ring-check-test.sh
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd -- "$here/../.." && pwd)
checker=$repo/tools/gpu-stats-ring-check.sh
patch=$repo/patches/linux-t6041-26b123-gpu-stats-tag32.patch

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

cat >"$tmp/stats-active" <<'EOF'
utilisation_status valid
util_tiler_percent 12
util_renderer_percent 84
util_device_percent 91
pstate_status valid
pstate 10
requested_frequency_hz unsupported
achieved_frequency_hz 1578000000
busy_ns 16340000000
power_mw unsupported
temperature_raw unsupported
utilisation_source firmware-statistics-tag-0x13
utilisation_samples 42
utilisation_host_ns 99000000000
EOF

cat >"$tmp/stats-idle" <<'EOF'
utilisation_status unavailable
util_tiler_percent unsupported
util_renderer_percent unsupported
util_device_percent unsupported
pstate_status unsupported
pstate unsupported
requested_frequency_hz unsupported
achieved_frequency_hz unsupported
busy_ns unsupported
power_mw unsupported
temperature_raw unsupported
utilisation_source firmware-statistics-tag-0x13
utilisation_samples 0
utilisation_host_ns 0
EOF

cat >"$tmp/stats-gated-idle" <<'EOF'
utilisation_status valid
util_tiler_percent 0
util_renderer_percent 0
util_device_percent 0
pstate_status valid
pstate 0
requested_frequency_hz unsupported
achieved_frequency_hz 0
busy_ns 16340000000
power_mw unsupported
temperature_raw unsupported
utilisation_source firmware-statistics-tag-0x13
utilisation_samples 0
utilisation_host_ns 99000000000
EOF

cat >"$tmp/stats-stale" <<'EOF'
utilisation_status stale
util_tiler_percent unsupported
util_renderer_percent unsupported
util_device_percent unsupported
pstate_status unsupported
pstate unsupported
requested_frequency_hz unsupported
achieved_frequency_hz unsupported
busy_ns unsupported
power_mw unsupported
temperature_raw unsupported
utilisation_source firmware-statistics-tag-0x13
utilisation_samples 0
utilisation_host_ns 481000000000
EOF

cat >"$tmp/stats-busy-stale" <<'EOF'
utilisation_status valid
util_tiler_percent 0
util_renderer_percent 0
util_device_percent 0
pstate_status valid
pstate 0
requested_frequency_hz unsupported
achieved_frequency_hz 0
busy_ns stale
power_mw unsupported
temperature_raw unsupported
utilisation_source firmware-statistics-tag-0x13
utilisation_samples 1
utilisation_host_ns 500000000000
EOF

cat >"$tmp/reports-clean" <<'EOF'
admission suspended=false discard_queued=[false, false] quarantine=[[false, false], [false, false]] power_epoch=1 powered=true cutoff=[None, None]
EOF

cat >"$tmp/reports-primary-quarantined" <<'EOF'
admission suspended=false discard_queued=[true, true] quarantine=[[false, true], [false, false]] power_epoch=1 powered=true cutoff=[None, None]
EOF

cat >"$tmp/reports-secondary-quarantined" <<'EOF'
admission suspended=false discard_queued=[true, true] quarantine=[[false, false], [false, true]] power_epoch=1 powered=true cutoff=[None, None]
EOF

cat >"$tmp/reports-trace-only-quarantined" <<'EOF'
admission suspended=false discard_queued=[false, false] quarantine=[[true, false], [false, false]] power_epoch=1 powered=true cutoff=[None, None]
EOF

cat >"$tmp/dmesg-clean" <<'EOF'
[    4.120000] aurora 28a600000.gpu: GPU firmware build: Apple GFX 26B123 for T6041 (normalized loaded image, 32-core J616C)
[    4.130000] [drm] Initialized aurora 1.0.0 for 28a600000.gpu on minor 1
EOF

cat >"$tmp/dmesg-stopped" <<'EOF'
[    4.120000] aurora 28a600000.gpu: GPU firmware build: Apple GFX 26B123 for T6041 (normalized loaded image, 32-core J616C)
[  481.200000] aurora 28a600000.gpu: G17 Primary Statistics ring stopped: EIO
EOF

cat >"$tmp/dmesg-secondary-stopped" <<'EOF'
[  512.400000] aurora 28a600000.gpu: G17 Secondary Statistics ring stopped: EIO
EOF

# Large (>128 KiB) dmesg file with a stop line near the top, to guard against
# SIGPIPE under pipefail.
cp "$tmp/dmesg-stopped" "$tmp/dmesg-large-stopped"
for _ in $(seq 1 2500); do
  printf '[  500.000000] filler line padding kernel log beyond pipe buffer size\n' >>"$tmp/dmesg-large-stopped"
done

expect_rc "healthy active stats ring passes default check" 0 \
  bash "$checker" --agx-stats "$tmp/stats-active" --reports "$tmp/reports-clean" --dmesg "$tmp/dmesg-clean"

expect_rc "healthy active stats ring passes --require-active" 0 \
  bash "$checker" --require-active --agx-stats "$tmp/stats-active" --reports "$tmp/reports-clean" --dmesg "$tmp/dmesg-clean"

expect_rc "healthy idle/unavailable stats passes default check" 0 \
  bash "$checker" --agx-stats "$tmp/stats-idle" --reports "$tmp/reports-clean" --dmesg "$tmp/dmesg-clean"

expect_rc "idle/unavailable stats fails --require-active" 1 \
  bash "$checker" --require-active --agx-stats "$tmp/stats-idle" --reports "$tmp/reports-clean" --dmesg "$tmp/dmesg-clean"

expect_rc "gated idle stats (valid, 0 samples) passes default check" 0 \
  bash "$checker" --agx-stats "$tmp/stats-gated-idle" --reports "$tmp/reports-clean" --dmesg "$tmp/dmesg-clean"

expect_rc "gated idle stats (valid, 0 samples) fails --require-active" 1 \
  bash "$checker" --require-active --agx-stats "$tmp/stats-gated-idle" --reports "$tmp/reports-clean" --dmesg "$tmp/dmesg-clean"

expect_rc "stopped ring in dmesg + stale agx_stats fails" 1 \
  bash "$checker" --agx-stats "$tmp/stats-stale" --reports "$tmp/reports-primary-quarantined" --dmesg "$tmp/dmesg-stopped"

expect_rc "stopped ring in dmesg fails even when agx_stats is unavailable" 1 \
  bash "$checker" --agx-stats "$tmp/stats-idle" --reports "$tmp/reports-clean" --dmesg "$tmp/dmesg-stopped"

expect_rc "secondary statistics ring stop in dmesg fails" 1 \
  bash "$checker" --agx-stats "$tmp/stats-active" --reports "$tmp/reports-clean" --dmesg "$tmp/dmesg-secondary-stopped"

expect_rc "large dmesg (>128 KiB) with early stop line fails cleanly without SIGPIPE" 1 \
  bash "$checker" --agx-stats "$tmp/stats-active" --reports "$tmp/reports-clean" --dmesg "$tmp/dmesg-large-stopped"

expect_rc "quarantined primary stats ring in firmware_reports fails" 1 \
  bash "$checker" --agx-stats "$tmp/stats-active" --reports "$tmp/reports-primary-quarantined" --dmesg "$tmp/dmesg-clean"

expect_rc "quarantined secondary stats ring in firmware_reports fails" 1 \
  bash "$checker" --agx-stats "$tmp/stats-active" --reports "$tmp/reports-secondary-quarantined" --dmesg "$tmp/dmesg-clean"

expect_rc "trace-only quarantine does not flag statistics ring" 0 \
  bash "$checker" --agx-stats "$tmp/stats-active" --reports "$tmp/reports-trace-only-quarantined" --dmesg "$tmp/dmesg-clean"

expect_rc "busy_ns stale in agx_stats fails" 1 \
  bash "$checker" --agx-stats "$tmp/stats-busy-stale" --reports "$tmp/reports-clean" --dmesg "$tmp/dmesg-clean"

expect_rc "missing agx_stats path exits 2" 2 \
  bash "$checker" --agx-stats "$tmp/does-not-exist" --dmesg "$tmp/dmesg-clean"

expect_rc "explicit missing --reports path exits 2" 2 \
  bash "$checker" --agx-stats "$tmp/stats-active" --reports "$tmp/does-not-exist" --dmesg "$tmp/dmesg-clean"

expect_rc "explicit missing --dmesg path exits 2" 2 \
  bash "$checker" --agx-stats "$tmp/stats-active" --dmesg "$tmp/does-not-exist"

# Verify the upstream #3767 backport patch structure and applicability.
if [[ -f $patch ]] &&
   git apply --stat "$patch" >"$tmp/stat" 2>"$tmp/stat-err" &&
   grep -qF 'drivers/gpu/drm/asahi/g17/initdata.rs' "$tmp/stat" &&
   grep -qF 'tools/asahi/g17-telemetry-integration-tests.py' "$tmp/stat" &&
   grep -qF '+        if self.m5 || self.v26b123 {' "$patch" &&
   grep -qF '+    fn v26b123_admits_statistics_tag_32_without_quarantine()' "$patch"; then
  pass "backport patch parses cleanly and carries v26b123 fix and host regression test"
else
  fail "backport patch missing expected structure, fix, or regression test"
fi

# Apply the initdata.rs hunk to a minimal pre-#3767 fixture.
mkdir -p "$tmp/tree/drivers/gpu/drm/asahi/g17"
cat >"$tmp/tree/drivers/gpu/drm/asahi/g17/initdata.rs" <<'EOF'
impl InitData {

    /// The statistics record tags the family's firmware emits.
    pub(super) fn statistics_types(&self) -> u64 {
        if self.m5 {
            super::fw::m5::STATISTICS_TYPES
        } else {
            u64::from(super::fw::channels::STATISTICS_TYPES)
        }
    }
}
EOF

if git -C "$tmp/tree" apply --check --include=drivers/gpu/drm/asahi/g17/initdata.rs "$patch" 2>"$tmp/apply-err"; then
  pass "initdata.rs hunk applies cleanly to pre-#3767 fixture"
else
  fail "initdata.rs hunk failed to apply: $(cat "$tmp/apply-err")"
fi

if ((fails)); then
  echo "gpu-stats-ring-check tests: $fails of $n failed" >&2
  exit 1
fi
echo "gpu-stats-ring-check tests: $n passed"
