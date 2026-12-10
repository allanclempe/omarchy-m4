#!/bin/bash
# Host unit tests for tools/j714s-gpu-bench.sh (OMS-86, JOURNEY-M5 M5.15).
# Plain Bash, runs on Linux without root, GPU, or host writes.
set -euo pipefail

REPO_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
BENCH="$REPO_ROOT/tools/j714s-gpu-bench.sh"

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

run_bench() {
  local rc=0
  out=$(bash "$BENCH" "$@" 2>&1) || rc=$?
  last_rc=$rc
  last_out=$out
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Base fixture: M5 Pro on aurora-silicon/linux main (cached DEVICE_LOCAL present, patched CLI)
make_fixture() {
  local dir=$1
  mkdir -p "$dir/gpu" "$dir/pkg-ok/gpu_native" "$dir/pkg-old/gpu_native"
  printf '2\n' >"$dir/gpu/idle_off_delay_ms"
  cat >"$dir/gpu/agx_stats" <<'EOF'
pstate_status valid
pstate 13
achieved_frequency_hz 1620000000
EOF
  printf 'performance\n' >"$dir/profile"

  cat >"$dir/vk-m5-cached.json" <<'EOF'
{
  "ok": true,
  "device_name": "Apple M5 Pro (G17S B1)",
  "vendor_id": 65541,
  "device_id": 24656,
  "device_type": 1,
  "driver_id": 35,
  "driver_name": "Borealis",
  "api_version": "1.4.363",
  "mem_types": [
    {"heap": 0, "flags": 15},
    {"heap": 0, "flags": 7},
    {"heap": 0, "flags": 1}
  ]
}
EOF

  cat >"$dir/vk-m5-nocached.json" <<'EOF'
{
  "ok": true,
  "device_name": "Apple M5 Pro (G17S B1)",
  "vendor_id": 65541,
  "device_id": 24656,
  "device_type": 1,
  "driver_id": 35,
  "driver_name": "Borealis",
  "api_version": "1.4.363",
  "mem_types": [
    {"heap": 0, "flags": 15},
    {"heap": 0, "flags": 7}
  ]
}
EOF

  cat >"$dir/vk-m4-max.json" <<'EOF'
{
  "ok": true,
  "device_name": "Apple M4 Max (G16C B1)",
  "vendor_id": 65541,
  "device_id": 24641,
  "device_type": 1,
  "driver_id": 35,
  "driver_name": "Borealis",
  "api_version": "1.4.363",
  "mem_types": [
    {"heap": 0, "flags": 15},
    {"heap": 0, "flags": 7},
    {"heap": 0, "flags": 1}
  ]
}
EOF

  cat >"$dir/vk-llvmpipe.json" <<'EOF'
{
  "ok": true,
  "device_name": "llvmpipe (LLVM 23.1.5, 128 bits)",
  "vendor_id": 65541,
  "device_id": 0,
  "device_type": 4,
  "driver_id": 13,
  "driver_name": "llvmpipe",
  "api_version": "1.4.363",
  "mem_types": [
    {"heap": 0, "flags": 15}
  ]
}
EOF

  cat >"$dir/pkg-ok/gpu_benchmark.py" <<'PY'
NATIVE_DRIVER_IDS = (26, 35)
PY
  cat >"$dir/pkg-ok/gpu_native/launcher.py" <<'PY'
NATIVE_DRIVER_IDS = (26, 35)
PY

  cat >"$dir/pkg-old/gpu_benchmark.py" <<'PY'
if identity['driver_id'] != 26:
    return failure
PY
  cat >"$dir/pkg-old/gpu_native/launcher.py" <<'PY'
if identity['driver_id'] != 26:
    raise ValueError('identity')
PY
}

make_fixture "$tmp/fx"

# 1. Full M5 Pro upgraded fixture passes strict checks
run_bench \
  --vk-probe-json "$tmp/fx/vk-m5-cached.json" \
  --gpu-sysfs "$tmp/fx/gpu" \
  --power-profile "$tmp/fx/profile" \
  --pkg-dir "$tmp/fx/pkg-ok" \
  --require-cached-bind \
  --require-borealis-bench
assert_eq "m5 upgraded exit 0" "0" "$last_rc"
assert_contains "m5 device name" "Apple M5 Pro (G17S B1)" "$last_out"
assert_contains "m5 cached yes" "cached DEVICE_LOCAL flags=0x1: YES" "$last_out"
assert_contains "m5 freq" "freq=1620000000 Hz" "$last_out"
assert_contains "m5 result pass" "RESULT: PASS" "$last_out"

# 2. Baseline M5 Pro (v272-28, no cached bind, unpatched CLI) notes gaps by default
run_bench \
  --vk-probe-json "$tmp/fx/vk-m5-nocached.json" \
  --gpu-sysfs "$tmp/fx/gpu" \
  --power-profile "$tmp/fx/profile" \
  --pkg-dir "$tmp/fx/pkg-old"
assert_eq "m5 baseline non-strict exit 0" "0" "$last_rc"
assert_contains "m5 baseline cached no" "cached DEVICE_LOCAL flags=0x1: NO" "$last_out"
assert_contains "m5 baseline cached note" "NOTE: pure DEVICE_LOCAL (flags=0x1, DRM_ASAHI_BIND_CACHED) memory type absent" "$last_out"
assert_contains "m5 baseline cli note" "NOTE: omarchy-m-test gpu-benchmark missing Borealis driver_id=35" "$last_out"

# 3. Missing cached DEVICE_LOCAL fails with --require-cached-bind
run_bench \
  --vk-probe-json "$tmp/fx/vk-m5-nocached.json" \
  --gpu-sysfs "$tmp/fx/gpu" \
  --power-profile "$tmp/fx/profile" \
  --pkg-dir "$tmp/fx/pkg-ok" \
  --require-cached-bind
assert_eq "require-cached-bind fail exit 1" "1" "$last_rc"
assert_contains "require-cached-bind fail msg" "FAIL: pure DEVICE_LOCAL (flags=0x1, DRM_ASAHI_BIND_CACHED)" "$last_out"

# 4. Unpatched omarchy-m-test fails with --require-borealis-bench
run_bench \
  --vk-probe-json "$tmp/fx/vk-m5-cached.json" \
  --gpu-sysfs "$tmp/fx/gpu" \
  --power-profile "$tmp/fx/profile" \
  --pkg-dir "$tmp/fx/pkg-old" \
  --require-borealis-bench
assert_eq "require-borealis-bench fail exit 1" "1" "$last_rc"
assert_contains "require-borealis-bench fail msg" "FAIL: omarchy-m-test gpu-benchmark missing Borealis driver_id=35" "$last_out"

# 5. Missing omarchy-m-test install fails with --require-borealis-bench
run_bench \
  --vk-probe-json "$tmp/fx/vk-m5-cached.json" \
  --gpu-sysfs "$tmp/fx/gpu" \
  --power-profile "$tmp/fx/profile" \
  --pkg-dir "$tmp/fx/nonexistent" \
  --require-borealis-bench
assert_eq "missing pkg-dir require-borealis-bench exit 1" "1" "$last_rc"
assert_contains "missing pkg-dir msg" "no omarchy-m-test installation found" "$last_out"

# 6. M4 Max (G16C B1) fixture passes
run_bench \
  --vk-probe-json "$tmp/fx/vk-m4-max.json" \
  --gpu-sysfs "$tmp/fx/gpu" \
  --power-profile "$tmp/fx/profile" \
  --pkg-dir "$tmp/fx/pkg-ok" \
  --require-cached-bind \
  --require-borealis-bench
assert_eq "m4 max exit 0" "0" "$last_rc"
assert_contains "m4 max device name" "Apple M4 Max (G16C B1)" "$last_out"

# 7. Non-Apple software renderer fails
run_bench \
  --vk-probe-json "$tmp/fx/vk-llvmpipe.json" \
  --gpu-sysfs "$tmp/fx/gpu" \
  --power-profile "$tmp/fx/profile" \
  --pkg-dir "$tmp/fx/pkg-ok"
assert_eq "llvmpipe fail exit 1" "1" "$last_rc"
assert_contains "llvmpipe fail msg" "non-native Apple Vulkan driver_id=13" "$last_out"

# 8. --json emits valid JSON with expected fields
run_bench \
  --vk-probe-json "$tmp/fx/vk-m5-cached.json" \
  --gpu-sysfs "$tmp/fx/gpu" \
  --power-profile "$tmp/fx/profile" \
  --pkg-dir "$tmp/fx/pkg-ok" \
  --require-cached-bind \
  --require-borealis-bench \
  --json
assert_eq "json mode exit 0" "0" "$last_rc"
json_ok=$(python3 -c '
import json, sys
d = json.loads(sys.stdin.read())
assert d["status"] == "pass"
assert d["vulkan"]["driver_id"] == 35
assert d["vulkan"]["cached_device_local"] is True
assert d["vulkan"]["mem_type_count"] == 3
assert d["sysfs"]["achieved_frequency_hz"] == 1620000000
assert d["omarchy_m_test_gpu_benchmark"]["borealis_supported"] == 1
print("OK")
' <<<"$last_out")
assert_eq "json parsed OK" "OK" "$json_ok"

# 9. Privacy redaction: $HOME path is redacted to ~/
fake_home="$tmp/home/secretuser"
mkdir -p "$fake_home/pkg/gpu_native"
cp "$tmp/fx/pkg-ok/gpu_benchmark.py" "$fake_home/pkg/"
cp "$tmp/fx/pkg-ok/gpu_native/launcher.py" "$fake_home/pkg/gpu_native/"
rc=0
out=$(HOME="$fake_home" bash "$BENCH" \
  --vk-probe-json "$tmp/fx/vk-m5-cached.json" \
  --gpu-sysfs "$tmp/fx/gpu" \
  --power-profile "$tmp/fx/profile" \
  --pkg-dir "$fake_home/pkg" 2>&1) || rc=$?
assert_eq "privacy redaction exit 0" "0" "$rc"
assert_contains "home redacted to tilde" "ok:~/pkg" "$out"
assert_not_contains "secret username not leaked" "secretuser" "$out"

# 10. Usage errors return exit 2
run_bench --bogus-flag
assert_eq "unknown flag exit 2" "2" "$last_rc"
run_bench --vk-probe-json
assert_eq "missing arg exit 2" "2" "$last_rc"
run_bench --help
assert_eq "help exit 2" "2" "$last_rc"

# 11. Unreadable fixture fails cleanly with exit 1
run_bench --vk-probe-json "$tmp/no-such-file.json"
assert_eq "missing fixture exit 1" "1" "$last_rc"

# 12. Embedded C benchmark compiles cleanly with -Wall -Wextra -Werror
c_out="$tmp/embedded_bench.c"
python3 - "$BENCH" "$c_out" <<'PY'
import re, pathlib, sys
txt = pathlib.Path(sys.argv[1]).read_text()
m = re.search(r'cat >"\$tmpd/bench\.c" <<\x27EOF\x27\n(.*?)\nEOF', txt, re.S)
assert m, "embedded bench.c not found"
pathlib.Path(sys.argv[2]).write_text(m.group(1) + "\n")
PY
if command -v gcc >/dev/null 2>&1; then
  gcc -std=c11 -O2 -Wall -Wextra -Werror "$c_out" -ldl -o "$tmp/embedded_bench"
  pass=$((pass + 1))
fi

printf 'j714s-gpu-bench-test: %d passed, %d failed\n' "$pass" "$fail"
(( fail == 0 ))
