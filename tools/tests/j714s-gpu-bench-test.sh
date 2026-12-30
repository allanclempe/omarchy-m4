#!/bin/bash
# Host unit tests for tools/j714s-gpu-bench.sh (OMS-86, JOURNEY-M5 M5.15).
# Plain Bash, runs on Linux without root, GPU, or host writes.
set -euo pipefail

REPO_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
BENCH="$REPO_ROOT/tools/j714s-gpu-bench.sh"

pass=0
fail=0
skip=0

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
  mkdir -p "$dir/gpu" "$dir/pkg-ok/gpu_native" "$dir/pkg-old/gpu_native" \
           "$dir/pkg-stray35/gpu_native" "$dir/pkg-old-c/gpu_native" \
           "$dir/pkg-unused-macro-c/gpu_native"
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

  # Patched install (Python + C)
  cat >"$dir/pkg-ok/gpu_benchmark.py" <<'PY'
NATIVE_DRIVER_IDS = (26, 35)
if identity['driver_id'] not in NATIVE_DRIVER_IDS:
    return failure
PY
  cat >"$dir/pkg-ok/gpu_native/launcher.py" <<'PY'
NATIVE_DRIVER_IDS = (26, 35)
if identity['driver_id'] not in NATIVE_DRIVER_IDS:
    raise ValueError('identity')
PY
  cat >"$dir/pkg-ok/gpu_native/benchmark.c" <<'C'
#define BENCH_DRIVER_ID_MESA_HONEYKRISP ((VkDriverId)26)
#define BENCH_DRIVER_ID_AURORA_BOREALIS ((VkDriverId)35)
static bool native_identity(const VkPhysicalDeviceDriverProperties *driver) {
  return driver->driverID == BENCH_DRIVER_ID_MESA_HONEYKRISP ||
         driver->driverID == BENCH_DRIVER_ID_AURORA_BOREALIS;
}
C

  # Unpatched install
  cat >"$dir/pkg-old/gpu_benchmark.py" <<'PY'
if identity['driver_id'] != 26:
    return failure
PY
  cat >"$dir/pkg-old/gpu_native/launcher.py" <<'PY'
if identity['driver_id'] != 26:
    raise ValueError('identity')
PY

  # Unpatched install with stray "35" substrings (must NOT false-positive!)
  cat >"$dir/pkg-stray35/gpu_benchmark.py" <<'PY'
TIMEOUT = 35
LIMIT = 65535
if identity['driver_id'] != 26:
    return failure
PY
  cat >"$dir/pkg-stray35/gpu_native/launcher.py" <<'PY'
TIMEOUT = 35
if identity['driver_id'] != 26:
    raise ValueError('identity')
PY

  # Python patched, but benchmark.c still Honeykrisp-only
  cp "$dir/pkg-ok/gpu_benchmark.py" "$dir/pkg-old-c/"
  cp "$dir/pkg-ok/gpu_native/launcher.py" "$dir/pkg-old-c/gpu_native/"
  cat >"$dir/pkg-old-c/gpu_native/benchmark.c" <<'C'
#define BENCH_DRIVER_ID_MESA_HONEYKRISP ((VkDriverId)26)
static bool native_identity(const VkPhysicalDeviceDriverProperties *driver) {
  return driver->driverID == BENCH_DRIVER_ID_MESA_HONEYKRISP;
}
C

  # Partial backport: benchmark.c defines Borealis macro without comparing driverID
  cp "$dir/pkg-ok/gpu_benchmark.py" "$dir/pkg-unused-macro-c/"
  cp "$dir/pkg-ok/gpu_native/launcher.py" "$dir/pkg-unused-macro-c/gpu_native/"
  cat >"$dir/pkg-unused-macro-c/gpu_native/benchmark.c" <<'C'
#define BENCH_DRIVER_ID_MESA_HONEYKRISP ((VkDriverId)26)
#define BENCH_DRIVER_ID_AURORA_BOREALIS ((VkDriverId)35)
static bool native_identity(const VkPhysicalDeviceDriverProperties *driver) {
  return driver->driverID == BENCH_DRIVER_ID_MESA_HONEYKRISP;
}
C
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

# 2. Baseline M5 Pro (v272-28, no cached bind, unpatched CLI) notes gaps by default and passes
run_bench \
  --vk-probe-json "$tmp/fx/vk-m5-nocached.json" \
  --gpu-sysfs "$tmp/fx/gpu" \
  --power-profile "$tmp/fx/profile" \
  --pkg-dir "$tmp/fx/pkg-old"
assert_eq "m5 baseline non-strict exit 0" "0" "$last_rc"
assert_contains "m5 baseline result pass" "RESULT: PASS" "$last_out"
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

# 4b. Unpatched install with stray "35" / "65535" must still fail --require-borealis-bench
run_bench \
  --vk-probe-json "$tmp/fx/vk-m5-cached.json" \
  --gpu-sysfs "$tmp/fx/gpu" \
  --power-profile "$tmp/fx/profile" \
  --pkg-dir "$tmp/fx/pkg-stray35" \
  --require-borealis-bench
assert_eq "stray35 unpatched fail exit 1" "1" "$last_rc"
assert_contains "stray35 fail msg" "missing-borealis-driver-id-35" "$last_out"

# 4c. Python patched but benchmark.c unpatched fails --require-borealis-bench
run_bench \
  --vk-probe-json "$tmp/fx/vk-m5-cached.json" \
  --gpu-sysfs "$tmp/fx/gpu" \
  --power-profile "$tmp/fx/profile" \
  --pkg-dir "$tmp/fx/pkg-old-c" \
  --require-borealis-bench
assert_eq "unpatched benchmark.c fail exit 1" "1" "$last_rc"
assert_contains "unpatched benchmark.c fail msg" "missing-borealis-driver-id-35" "$last_out"

# 4d. benchmark.c defining BENCH_DRIVER_ID_AURORA_BOREALIS without comparing driverID must fail
run_bench \
  --vk-probe-json "$tmp/fx/vk-m5-cached.json" \
  --gpu-sysfs "$tmp/fx/gpu" \
  --power-profile "$tmp/fx/profile" \
  --pkg-dir "$tmp/fx/pkg-unused-macro-c" \
  --require-borealis-bench
assert_eq "unused macro benchmark.c fail exit 1" "1" "$last_rc"
assert_contains "unused macro benchmark.c fail msg" "missing-borealis-driver-id-35" "$last_out"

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

# 9. Privacy redaction: $HOME path redacted to ~/, and /home/<other>/... redacted to <home>/...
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
assert_eq "privacy redaction HOME exit 0" "0" "$rc"
assert_contains "home redacted to tilde" "ok:~/pkg" "$out"
assert_not_contains "secret username not leaked" "secretuser" "$out"

rc=0
out=$(HOME="$fake_home" bash "$BENCH" \
  --vk-probe-json "/home/othersecret/no-such-fixture.json" 2>&1) || rc=$?
assert_eq "privacy redaction /home/*/* exit 1" "1" "$rc"
assert_contains "other home redacted to <home>" "<home>/no-such-fixture.json" "$out"
assert_not_contains "other username not leaked" "othersecret" "$out"

# 10. Usage errors return exit 2 (including --json combined with --run-bench/--ab-weak-barrier/--with-vkmark)
run_bench --bogus-flag
assert_eq "unknown flag exit 2" "2" "$last_rc"
run_bench --vk-probe-json
assert_eq "missing arg exit 2" "2" "$last_rc"
run_bench --help
assert_eq "help exit 2" "2" "$last_rc"
run_bench --json --run-bench
assert_eq "json + run-bench exit 2" "2" "$last_rc"
run_bench --json --ab-weak-barrier
assert_eq "json + ab-weak-barrier exit 2" "2" "$last_rc"
run_bench --json --with-vkmark
assert_eq "json + with-vkmark exit 2" "2" "$last_rc"

# 11. Unreadable fixture fails cleanly with exit 1
run_bench --vk-probe-json "$tmp/no-such-file.json"
assert_eq "missing fixture exit 1" "1" "$last_rc"

# 12. --run-bench without gcc/glslangValidator in PATH fails cleanly with exit 1
min_bin="$tmp/minbin"
mkdir -p "$min_bin"
for b in bash awk tr cat python3 mktemp rm; do
  p=$(command -v "$b" || true)
  [[ -n $p ]] && ln -sf "$p" "$min_bin/$b"
done
rc=0
out=$(PATH="$min_bin" bash "$BENCH" \
  --vk-probe-json "$tmp/fx/vk-m5-cached.json" \
  --gpu-sysfs "$tmp/fx/gpu" \
  --power-profile "$tmp/fx/profile" \
  --pkg-dir "$tmp/fx/pkg-ok" \
  --run-bench 2>&1) || rc=$?
assert_eq "run-bench missing gcc exit 1" "1" "$rc"
assert_contains "run-bench missing gcc msg" "FAIL: --run-bench requires gcc in PATH" "$out"

# 13. Embedded C benchmark compiles cleanly with -Wall -Wextra -Werror (incl. _Static_assert ABI checks)
c_out="$tmp/embedded_bench.c"
python3 - "$BENCH" "$c_out" "$tmp" <<'PY'
import re, pathlib, sys
txt = pathlib.Path(sys.argv[1]).read_text()
m = re.search(r'cat >"\$tmpd/bench\.c" <<\x27EOF\x27\n(.*?)\nEOF', txt, re.S)
assert m, "embedded bench.c not found"
pathlib.Path(sys.argv[2]).write_text(m.group(1) + "\n")
shaders = re.findall(r'cat >"\$tmpd/([^"]+\.comp)" <<\x27EOF\x27\n(.*?)\nEOF', txt, re.S)
assert len(shaders) == 3, f"expected 3 embedded shaders, found {len(shaders)}"
for name, code in shaders:
    (pathlib.Path(sys.argv[3]) / name).write_text(code + "\n")
PY
if command -v gcc >/dev/null 2>&1; then
  gcc -std=c11 -O2 -Wall -Wextra -Werror "$c_out" -ldl -o "$tmp/embedded_bench"
  pass=$((pass + 1))
else
  printf 'SKIP: gcc not installed; skipping embedded bench.c compile check\n'
  skip=$((skip + 1))
fi

if command -v glslangValidator >/dev/null 2>&1; then
  for s in pp_step atomic_inc copy_ab; do
    glslangValidator --target-env vulkan1.3 -V "$tmp/$s.comp" -o "$tmp/$s.spv" >/dev/null
    pass=$((pass + 1))
  done
else
  printf 'SKIP: glslangValidator not installed; skipping embedded GLSL check\n'
  skip=$((skip + 1))
fi

printf 'j714s-gpu-bench-test: %d passed, %d failed, %d skipped\n' "$pass" "$fail" "$skip"
(( fail == 0 ))
