#!/bin/bash
# Host unit tests for tools/mlx-vulkan-check.sh (OMS-71, JOURNEY 9.117).
# Plain Bash, runs on Linux without root, GPU, or host writes.
set -euo pipefail

REPO_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
CHECK="$REPO_ROOT/tools/mlx-vulkan-check.sh"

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

# Helper: create a fake J616c sysfs + meminfo + DT fixture
make_base_fixture() {
  local dir=$1
  mkdir -p "$dir/drm/card1/device" "$dir/pkg" "$dir/dt"
  cat >"$dir/meminfo" <<'EOF'
MemTotal:       36128016 kB
MemFree:         2352544 kB
MemAvailable:   25059792 kB
EOF
  cat >"$dir/drm/card1/device/gpu_memory" <<'EOF'
user_committed 1643236704
user_resident 1240498712
kernel_resident 1203322880
limit 24786709217
client_limit 18497544192
refused 0
user_kept 0
EOF
  printf '50\n' >"$dir/drm/card1/device/gpu_mem_limit_pct"
  # Raw big-endian apple,core-mask: 0x000000f6fdbf6fdb (popcount = 32)
  python3 -c 'import sys; open(sys.argv[1], "wb").write(bytes.fromhex("000000f6fdbf6fdb"))' "$dir/dt/core-mask"

  cat >"$dir/vk-ok.json" <<'EOF'
{
  "source": "libvulkan",
  "vulkaninfo_installed": false,
  "ok": true,
  "device_name": "Apple M4 Max (G16C B1)",
  "extensions": [
    "VK_KHR_shader_float16_int8",
    "VK_KHR_16bit_storage",
    "VK_KHR_cooperative_matrix",
    "VK_KHR_shader_bfloat16",
    "VK_AMD_shader_core_properties2",
    "VK_EXT_memory_budget"
  ],
  "subgroup_size": 32,
  "active_cu": 32,
  "heap0_bytes": 18496880640,
  "cmat_shapes": [
    "8x8x8:f32xf32->f32",
    "8x8x8:f16xf16->f32",
    "8x8x8:f16xf16->f16",
    "8x8x8:bf16xbf16->f32",
    "8x8x8:bf16xbf16->bf16"
  ]
}
EOF

  cat >"$dir/mlx-fixed.json" <<'EOF'
{
  "ok": true,
  "version": "0.32.4.dev20261202+fixed",
  "default_device": "Device(gpu, 0)",
  "device_name": "Apple M4 Max (G16C B1)",
  "driver": "Borealis",
  "icd_source": "override",
  "gpu_cores": 32,
  "memory_size": 18496880640,
  "max_recommended_working_set_size": 18496880640,
  "memory_limit": 18496880640,
  "cooperative_matrix_f16_8": 1
}
EOF

  cat >"$dir/pkg/compute.py" <<'PY'
OMARCHY_MLX_PYTHON = "/usr/lib/omarchy-mlx/venv/bin/python"
MLX_PYTHONS = ("python3", OMARCHY_MLX_PYTHON)

def _mlx(host):
    return {"state": "ran"}
PY
}

# --- 1. Fully healthy fixed J616c fixture ---
f1="$tmp/f1"
make_base_fixture "$f1"
run_check \
  --mlx-info-json "$f1/mlx-fixed.json" \
  --vulkan-probe-json "$f1/vk-ok.json" \
  --proc-meminfo "$f1/meminfo" \
  --ttm-pages-limit "$f1/no-ttm" \
  --drm-dir "$f1/drm" \
  --dt-core-mask "$f1/dt/core-mask" \
  --pkg-dir "$f1/pkg" \
  --require-cli-fix
assert_eq "healthy_j616c_rc" "0" "$last_rc"
assert_contains "healthy_vk" "vulkan_caps: PASS (source=libvulkan vulkaninfo=no f16=yes storage16=yes coopmat=yes bf16=yes shader_core2=yes active_cu=32 memory_budget=yes subgroup=32 heap0_mib=17640 cmat8_f16_f32=yes cmat8_f16_f16=yes cmat16=no)" "$last_out"
assert_contains "healthy_mlx" 'mlx_venv: PASS (version=0.32.4.dev20261202+fixed default_device="Device(gpu, 0)" device_name="Apple M4 Max (G16C B1)" driver=Borealis icd_source=override cmat_f16_8=1 memory_mib=17640 working_set_mib=17640)' "$last_out"
assert_contains "healthy_cores" "gpu_cores: PASS (mlx=32 hw=32 source=vulkan_shader_core2 vulkan_active_cu=32 dt_core_mask=32)" "$last_out"
assert_contains "healthy_ttm" "ttm_memory: PASS (pages_limit=absent mem_total_mib=35281 note=apple_aurora_uses_shmem_memacct)" "$last_out"
assert_contains "healthy_mem" "gpu_memory: PASS (gpu_mem_limit_pct=50 device_limit_mib=23638 client_limit_mib=17640 mlx_heap_mib=17640 mem_total_mib=35281 refused=0)" "$last_out"
assert_contains "healthy_cli" "omarchy_m_test: PASS (" "$last_out"
assert_contains "healthy_result" "result: PASS (0 issues)" "$last_out"

# --- 2. Unpatched J616c state (gpu_cores=40, heap over-promise 18897 > 17640, unpatched compute.py) ---
f2="$tmp/f2"
make_base_fixture "$f2"
cat >"$f2/mlx-unpatched.json" <<'EOF'
{
  "ok": true,
  "version": "0.32.4.dev202611101859+7ec53476",
  "default_device": "Device(gpu, 0)",
  "device_name": "Apple M4 Max (G16C B1)",
  "driver": "Borealis",
  "icd_source": "override",
  "gpu_cores": 40,
  "memory_size": 19814940672,
  "max_recommended_working_set_size": 19814940672,
  "memory_limit": 19814940672,
  "cooperative_matrix_f16_8": 1
}
EOF
cat >"$f2/pkg/compute.py" <<'PY'
def _mlx(host):
    result = _run(host, ["python3", "-I", "-c", MLX_SCRIPT], 20)
    return {"state": "missing"}
PY
run_check \
  --mlx-info-json "$f2/mlx-unpatched.json" \
  --vulkan-probe-json "$f2/vk-ok.json" \
  --proc-meminfo "$f2/meminfo" \
  --ttm-pages-limit "$f2/no-ttm" \
  --drm-dir "$f2/drm" \
  --dt-core-mask "$f2/dt/core-mask" \
  --pkg-dir "$f2/pkg"
assert_eq "unpatched_j616c_rc" "1" "$last_rc"
assert_contains "unpatched_cores" "gpu_cores: FAIL (mlx=40 hw=32 source=vulkan_shader_core2 vulkan_active_cu=32 dt_core_mask=32 reason=mlx_static_chip_table_mismatch)" "$last_out"
assert_contains "unpatched_mem" "gpu_memory: FAIL (gpu_mem_limit_pct=50 device_limit_mib=23638 client_limit_mib=17640 mlx_heap_mib=18897 over_by_mib=1257 mem_total_mib=35281 refused=0 reason=mlx_heap_exceeds_kernel_client_limit)" "$last_out"
assert_contains "unpatched_cli" "omarchy_m_test: FAIL (" "$last_out"
assert_contains "unpatched_cli_reason" "compute_py=unpatched reason=missing_omarchy_mlx_venv_fallback" "$last_out"
assert_contains "unpatched_result" "result: FAIL (3 issues)" "$last_out"

# Same fixture with allow/skip flags passes with 0 issues
run_check \
  --mlx-info-json "$f2/mlx-unpatched.json" \
  --vulkan-probe-json "$f2/vk-ok.json" \
  --proc-meminfo "$f2/meminfo" \
  --ttm-pages-limit "$f2/no-ttm" \
  --drm-dir "$f2/drm" \
  --dt-core-mask "$f2/dt/core-mask" \
  --pkg-dir "$f2/pkg" \
  --allow-core-mismatch --allow-heap-over-limit --skip-cli-check
assert_eq "allow_flags_rc" "0" "$last_rc"
assert_contains "allow_cores_warn" "gpu_cores: WARN (" "$last_out"
assert_contains "allow_mem_warn" "gpu_memory: WARN (" "$last_out"
assert_contains "allow_cli_info" "omarchy_m_test: INFO (" "$last_out"
assert_contains "allow_result" "result: PASS (0 issues)" "$last_out"

# --- 3. Sub-MiB heap over-promise still rounds up to over_by_mib=1 ---
f3="$tmp/f3"
make_base_fixture "$f3"
cat >"$f3/mlx-submib.json" <<'EOF'
{
  "ok": true,
  "version": "0.32.4",
  "default_device": "Device(gpu, 0)",
  "device_name": "Apple M4 Max (G16C B1)",
  "driver": "Borealis",
  "icd_source": "override",
  "gpu_cores": 32,
  "memory_size": 18497548288,
  "max_recommended_working_set_size": 18497548288,
  "cooperative_matrix_f16_8": 1
}
EOF
run_check \
  --mlx-info-json "$f3/mlx-submib.json" \
  --vulkan-probe-json "$f3/vk-ok.json" \
  --proc-meminfo "$f3/meminfo" \
  --ttm-pages-limit "$f3/no-ttm" \
  --drm-dir "$f3/drm" \
  --dt-core-mask "$f3/dt/core-mask" \
  --pkg-dir "$f3/pkg"
assert_eq "submib_over_rc" "1" "$last_rc"
assert_contains "submib_over_1mib" "over_by_mib=1 " "$last_out"

# --- 4. DT apple,core-mask fallback when VK_AMD_shader_core_properties2 is absent ---
f4="$tmp/f4"
make_base_fixture "$f4"
cat >"$f4/vk-nocore2.json" <<'EOF'
{
  "source": "libvulkan",
  "vulkaninfo_installed": true,
  "ok": true,
  "device_name": "Apple M4 Max (G16C B1)",
  "extensions": [
    "VK_KHR_shader_float16_int8",
    "VK_KHR_16bit_storage",
    "VK_KHR_cooperative_matrix"
  ],
  "subgroup_size": 32,
  "active_cu": 0,
  "heap0_bytes": 18496880640,
  "cmat_shapes": ["8x8x8:f16xf16->f32"]
}
EOF
run_check \
  --mlx-info-json "$f4/mlx-fixed.json" \
  --vulkan-probe-json "$f4/vk-nocore2.json" \
  --proc-meminfo "$f4/meminfo" \
  --ttm-pages-limit "$f4/no-ttm" \
  --drm-dir "$f4/drm" \
  --dt-core-mask "$f4/dt/core-mask" \
  --pkg-dir "$f4/pkg"
assert_eq "dt_fallback_match_rc" "0" "$last_rc"
assert_contains "dt_fallback_source" "gpu_cores: PASS (mlx=32 hw=32 source=dt_core_mask vulkan_active_cu=0 dt_core_mask=32)" "$last_out"

run_check \
  --mlx-info-json "$f2/mlx-unpatched.json" \
  --vulkan-probe-json "$f4/vk-nocore2.json" \
  --proc-meminfo "$f4/meminfo" \
  --ttm-pages-limit "$f4/no-ttm" \
  --drm-dir "$f4/drm" \
  --dt-core-mask "$f4/dt/core-mask" \
  --pkg-dir "$f4/pkg" \
  --allow-heap-over-limit
assert_eq "dt_fallback_mismatch_rc" "1" "$last_rc"
assert_contains "dt_fallback_mismatch" "gpu_cores: FAIL (mlx=40 hw=32 source=dt_core_mask vulkan_active_cu=0 dt_core_mask=32" "$last_out"

# --- 5. TTM present (non-Apple / amdgpu style) and absent aurora gpu_memory ---
f5="$tmp/f5"
make_base_fixture "$f5"
rm -rf "$f5/drm/card1/device/gpu_memory" "$f5/drm/card1/device/gpu_mem_limit_pct"
printf '1800000\n' >"$f5/ttm_pages_limit"
run_check \
  --mlx-info-json "$f5/mlx-fixed.json" \
  --vulkan-probe-json "$f5/vk-ok.json" \
  --proc-meminfo "$f5/meminfo" \
  --ttm-pages-limit "$f5/ttm_pages_limit" \
  --drm-dir "$f5/drm" \
  --dt-core-mask "$f5/dt/core-mask" \
  --pkg-dir "$f5/pkg"
assert_eq "ttm_present_rc" "0" "$last_rc"
assert_contains "ttm_present_info" "ttm_memory: INFO (pages_limit=1800000 " "$last_out"
assert_contains "aurora_absent_info" "gpu_memory: INFO (aurora_gpu_memory=absent " "$last_out"

# --- 6. Missing cooperative matrix extension fails vulkan_caps ---
f6="$tmp/f6"
make_base_fixture "$f6"
cat >"$f6/vk-nocmat.json" <<'EOF'
{
  "source": "libvulkan",
  "vulkaninfo_installed": false,
  "ok": true,
  "device_name": "Apple M4 Max (G16C B1)",
  "extensions": ["VK_KHR_shader_float16_int8", "VK_KHR_16bit_storage"],
  "subgroup_size": 32,
  "active_cu": 32,
  "heap0_bytes": 18496880640,
  "cmat_shapes": []
}
EOF
run_check \
  --mlx-info-json "$f6/mlx-fixed.json" \
  --vulkan-probe-json "$f6/vk-nocmat.json" \
  --proc-meminfo "$f6/meminfo" \
  --ttm-pages-limit "$f6/no-ttm" \
  --drm-dir "$f6/drm" \
  --dt-core-mask "$f6/dt/core-mask" \
  --pkg-dir "$f6/pkg"
assert_eq "vk_nocmat_rc" "1" "$last_rc"
assert_contains "vk_nocmat_fail" "vulkan_caps: FAIL (" "$last_out"
assert_contains "vk_nocmat_flag" "coopmat=no" "$last_out"

# --- 7. MLX venv missing / CPU fallback / executable stub with -I check ---
f7="$tmp/f7"
make_base_fixture "$f7"
run_check \
  --mlx-python "$f7/does-not-exist/python" \
  --vulkan-probe-json "$f7/vk-ok.json" \
  --proc-meminfo "$f7/meminfo" \
  --ttm-pages-limit "$f7/no-ttm" \
  --drm-dir "$f7/drm" \
  --dt-core-mask "$f7/dt/core-mask" \
  --pkg-dir "$f7/pkg" \
  --allow-core-mismatch
assert_eq "missing_venv_rc" "1" "$last_rc"
assert_contains "missing_venv_fail" "mlx_venv: FAIL (" "$last_out"
assert_contains "missing_venv_reason" "reason=missing_venv" "$last_out"

cat >"$f7/mlx-cpu.json" <<'EOF'
{
  "ok": true,
  "version": "0.32.4",
  "default_device": "Device(cpu, 0)",
  "device_name": "CPU",
  "driver": "none",
  "gpu_cores": 32,
  "memory_size": 1000000000
}
EOF
run_check \
  --mlx-info-json "$f7/mlx-cpu.json" \
  --vulkan-probe-json "$f7/vk-ok.json" \
  --proc-meminfo "$f7/meminfo" \
  --ttm-pages-limit "$f7/no-ttm" \
  --drm-dir "$f7/drm" \
  --dt-core-mask "$f7/dt/core-mask" \
  --pkg-dir "$f7/pkg"
assert_eq "mlx_cpu_rc" "1" "$last_rc"
assert_contains "mlx_cpu_fail" "reason=non_gpu_default_device" "$last_out"

# Executable python stub verifying -I flag and suppressing private stderr
cat >"$f7/fake-python" <<'SH'
#!/bin/bash
if [[ ${1:-} != "-I" || ${2:-} != "-c" ]]; then
  echo "missing -I -c" >&2
  exit 9
fi
echo "private stderr /home/secretuser/token123" >&2
printf '{"ok":true,"version":"0.32.4","default_device":"Device(gpu, 0)","device_name":"Apple M4 Max (G16C B1)","driver":"Borealis","icd_source":"override","gpu_cores":32,"memory_size":18496880640,"max_recommended_working_set_size":18496880640,"cooperative_matrix_f16_8":1}\n'
SH
chmod +x "$f7/fake-python"
run_check \
  --mlx-python "$f7/fake-python" \
  --vulkan-probe-json "$f7/vk-ok.json" \
  --proc-meminfo "$f7/meminfo" \
  --ttm-pages-limit "$f7/no-ttm" \
  --drm-dir "$f7/drm" \
  --dt-core-mask "$f7/dt/core-mask" \
  --pkg-dir "$f7/pkg"
assert_eq "stub_python_rc" "0" "$last_rc"
assert_contains "stub_python_pass" "mlx_venv: PASS (" "$last_out"
assert_not_contains "stub_no_stderr_leak" "secretuser" "$last_out"
assert_not_contains "stub_no_token_leak" "token123" "$last_out"

# Noisy stdout line before single-line JSON still parses cleanly; garbage JSON reports invalid_json
cat >"$f7/noisy-python" <<'SH'
#!/bin/bash
printf '[omarchy] advisory startup line\n{"ok":true,"version":"0.32.4","default_device":"Device(gpu, 0)","device_name":"Apple M4 Max (G16C B1)","driver":"Borealis","icd_source":"override","gpu_cores":32,"memory_size":18496880640,"max_recommended_working_set_size":18496880640,"cooperative_matrix_f16_8":1}\n'
SH
chmod +x "$f7/noisy-python"
run_check \
  --mlx-python "$f7/noisy-python" \
  --vulkan-probe-json "$f7/vk-ok.json" \
  --proc-meminfo "$f7/meminfo" \
  --ttm-pages-limit "$f7/no-ttm" \
  --drm-dir "$f7/drm" \
  --dt-core-mask "$f7/dt/core-mask" \
  --pkg-dir "$f7/pkg"
assert_eq "noisy_python_rc" "0" "$last_rc"
assert_contains "noisy_python_pass" "mlx_venv: PASS (" "$last_out"

printf 'not json\n' >"$f7/bad.json"
run_check \
  --mlx-info-json "$f7/bad.json" \
  --vulkan-probe-json "$f7/vk-ok.json" \
  --proc-meminfo "$f7/meminfo" \
  --ttm-pages-limit "$f7/no-ttm" \
  --drm-dir "$f7/drm" \
  --dt-core-mask "$f7/dt/core-mask" \
  --pkg-dir "$f7/pkg" \
  --allow-core-mismatch
assert_eq "bad_json_rc" "1" "$last_rc"
assert_contains "bad_json_reason" "reason=invalid_json" "$last_out"

# --- 8. Commented-out venv path, missing compute.py, multiple pkg-dirs, and HOME sanitization ---
f8="$tmp/f8"
make_base_fixture "$f8"
mkdir -p "$f8/commented" "$f8/empty" "$f8/fakehome/.local/share/omarchy-m-test/omarchy_m_test"
cat >"$f8/commented/compute.py" <<'PY'
# /usr/lib/omarchy-mlx/venv/bin/python
def _mlx(host):
    return {"state": "missing"}
PY
cat >"$f8/fakehome/.local/share/omarchy-m-test/omarchy_m_test/compute.py" <<'PY'
def _mlx(host):
    return {"state": "missing"}
PY

run_check \
  --mlx-info-json "$f8/mlx-fixed.json" \
  --vulkan-probe-json "$f8/vk-ok.json" \
  --proc-meminfo "$f8/meminfo" \
  --ttm-pages-limit "$f8/no-ttm" \
  --drm-dir "$f8/drm" \
  --dt-core-mask "$f8/dt/core-mask" \
  --pkg-dir "$f8/commented" \
  --pkg-dir "$f8/empty"
assert_eq "commented_and_empty_rc" "1" "$last_rc"
assert_contains "commented_unpatched" "compute_py=unpatched" "$last_out"
assert_contains "empty_missing" "compute_py=missing" "$last_out"
assert_contains "commented_empty_2issues" "result: FAIL (2 issues)" "$last_out"

# HOME sanitization: auto-discovered ~/.local/share/omarchy-m-test never prints raw HOME path
rc=0
last_out=$(HOME="$f8/fakehome" OMARCHY_M_TEST_PKG_DIR="" bash "$CHECK" \
  --mlx-info-json "$f8/mlx-fixed.json" \
  --vulkan-probe-json "$f8/vk-ok.json" \
  --proc-meminfo "$f8/meminfo" \
  --ttm-pages-limit "$f8/no-ttm" \
  --drm-dir "$f8/drm" \
  --dt-core-mask "$f8/dt/core-mask" 2>&1) || rc=$?
assert_eq "home_autodiscover_rc" "1" "$rc"
assert_contains "home_sanitized_tilde" "path=~/.local/share/omarchy-m-test/omarchy_m_test" "$last_out"
assert_not_contains "home_no_raw_path" "$f8/fakehome" "$last_out"

# No pkg-dir found: INFO by default, FAIL with --require-cli-fix
mkdir -p "$f8/cleanhome"
rc=0
last_out=$(HOME="$f8/cleanhome" OMARCHY_M_TEST_PKG_DIR="" bash "$CHECK" \
  --mlx-info-json "$f8/mlx-fixed.json" \
  --vulkan-probe-json "$f8/vk-ok.json" \
  --proc-meminfo "$f8/meminfo" \
  --ttm-pages-limit "$f8/no-ttm" \
  --drm-dir "$f8/drm" \
  --dt-core-mask "$f8/dt/core-mask" 2>&1) || rc=$?
assert_eq "no_pkgdir_default_rc" "0" "$rc"
assert_contains "no_pkgdir_info" "omarchy_m_test: INFO (missing=no_installed_package_dir_found)" "$last_out"

rc=0
last_out=$(HOME="$f8/cleanhome" OMARCHY_M_TEST_PKG_DIR="" bash "$CHECK" \
  --mlx-info-json "$f8/mlx-fixed.json" \
  --vulkan-probe-json "$f8/vk-ok.json" \
  --proc-meminfo "$f8/meminfo" \
  --ttm-pages-limit "$f8/no-ttm" \
  --drm-dir "$f8/drm" \
  --dt-core-mask "$f8/dt/core-mask" \
  --require-cli-fix 2>&1) || rc=$?
assert_eq "no_pkgdir_require_rc" "1" "$rc"
assert_contains "no_pkgdir_require_fail" "omarchy_m_test: FAIL (missing=no_installed_package_dir_found)" "$last_out"

# --- 9. Usage errors exit 2 ---
run_check --unknown-flag
assert_eq "unknown_flag_rc" "2" "$last_rc"

run_check --pkg-dir
assert_eq "missing_arg_rc" "2" "$last_rc"

run_check --help
assert_eq "help_rc" "2" "$last_rc"
assert_contains "help_usage" "usage: mlx-vulkan-check.sh" "$last_out"

# --- 10. Large meminfo file (no SIGPIPE under set -euo pipefail) ---
f10="$tmp/f10"
make_base_fixture "$f10"
{
  printf 'MemTotal:       36128016 kB\n'
  for i in $(seq 1 2000); do
    printf 'ExtraField%04d:       %d kB\n' "$i" "$i"
  done
} >"$f10/big-meminfo"
run_check \
  --mlx-info-json "$f10/mlx-fixed.json" \
  --vulkan-probe-json "$f10/vk-ok.json" \
  --proc-meminfo "$f10/big-meminfo" \
  --ttm-pages-limit "$f10/no-ttm" \
  --drm-dir "$f10/drm" \
  --dt-core-mask "$f10/dt/core-mask" \
  --pkg-dir "$f10/pkg"
assert_eq "big_meminfo_no_sigpipe_rc" "0" "$last_rc"

printf 'mlx-vulkan-check-test: %d passed, %d failed\n' "$pass" "$fail"
(( fail == 0 ))
