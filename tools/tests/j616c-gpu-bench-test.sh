#!/usr/bin/env bash
# Host unit tests for tools/j616c-gpu-bench.sh (OMS-57).
# Runs cleanly as a normal user on any Linux without GPU, EGL, or MLX:
#   bash tools/tests/j616c-gpu-bench-test.sh
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd -- "$here/../.." && pwd)
bench=$repo/tools/j616c-gpu-bench.sh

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
    fail "$name (exit $rc, want $want_rc; out=$(head -c 200 "$tmp/out" | tr '\n' ' ') err=$(head -c 200 "$tmp/err" | tr '\n' ' '))"
  fi
}

assert_py() {
  local name=$1 file=$2 expr=$3
  if python3 - "$file" "$expr" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
ok = eval(sys.argv[2], {"__builtins__": {"len": len, "isinstance": isinstance}}, {"d": d})
sys.exit(0 if ok else 1)
PY
  then
    pass "$name"
  else
    fail "$name (assertion failed: $expr)"
  fi
}

assert_grep() {
  local name=$1 pattern=$2 file=$3
  if grep -Eq "$pattern" "$file"; then
    pass "$name"
  else
    fail "$name (pattern '$pattern' missing)"
  fi
}

assert_not_grep() {
  local name=$1 pattern=$2 file=$3
  if ! grep -Eq "$pattern" "$file"; then
    pass "$name"
  else
    fail "$name (unexpected pattern '$pattern' matched)"
  fi
}

make_mock() {
  local dir=$1 mode=${2:-patched31}
  rm -rf "$dir"
  mkdir -p "$dir/bin" "$dir/gpu" "$dir/power_supply/macsmc-ac" "$dir/power_supply/macsmc-battery" "$dir/platform_profile" "$dir/dt_gpu"

  cat >"$dir/bin/uname" <<EOF
#!/usr/bin/env bash
if [[ \${1:-} == "-r" ]]; then
  if [[ "$mode" == "baseline23" ]]; then
    echo "7.3.0-1-2.3-ARCH"
  else
    echo "7.3.0-1-3.1-ARCH"
  fi
else
  /usr/bin/uname "\$@"
fi
EOF
  chmod +x "$dir/bin/uname"

  cat >"$dir/bin/powerprofilesctl" <<EOF
#!/usr/bin/env bash
if [[ \${1:-} == "get" ]]; then
  if [[ "$mode" == "baseline23" ]]; then
    echo "performance"
  else
    echo "balanced"
  fi
fi
EOF
  chmod +x "$dir/bin/powerprofilesctl"

  # 8-byte little-endian apple,core-mask 0x000000f6fdbf6fdb -> popcount 32
  python3 -c 'import sys; open(sys.argv[1], "wb").write(bytes.fromhex("000000f6fdbf6fdb"))' "$dir/dt_gpu/apple,core-mask"

  echo "50" >"$dir/gpu/gpu_mem_limit_pct"
  cat >"$dir/gpu/gpu_memory" <<'EOF'
user_committed 1643236704
user_resident 691061272
kernel_resident 1100496896
limit 24786709217
client_limit 18497544192
refused 0
user_kept 0
EOF

  if [[ $mode == "baseline23" ]]; then
    echo "0" >"$dir/power_supply/macsmc-ac/online"
    echo "Mains" >"$dir/power_supply/macsmc-ac/type"
    echo "Discharging" >"$dir/power_supply/macsmc-battery/status"
    echo "Battery" >"$dir/power_supply/macsmc-battery/type"
    echo "System" >"$dir/power_supply/macsmc-battery/scope"
    echo "-16000000" >"$dir/power_supply/macsmc-battery/power_now"
    # Decoy private hardware fields that must NEVER be read or leaked
    echo "SECRET-BAT-SERIAL-9999" >"$dir/power_supply/macsmc-battery/serial_number"
    echo "SECRET-MFG-NAME" >"$dir/power_supply/macsmc-battery/manufacturer"
    echo "SECRET-MODEL-XYZ" >"$dir/power_supply/macsmc-battery/model_name"
    cat >"$dir/gpu/agx_stats" <<'EOF'
utilisation_status stale
util_tiler_percent unsupported
util_renderer_percent unsupported
util_device_percent unsupported
pstate_status unsupported
pstate unsupported
requested_frequency_hz unsupported
achieved_frequency_hz unsupported
busy_ns unsupported
utilisation_source firmware-statistics-tag-0x13
utilisation_samples 0
utilisation_host_ns 481234560875
EOF
  else
    echo "1" >"$dir/power_supply/macsmc-ac/online"
    echo "Mains" >"$dir/power_supply/macsmc-ac/type"
    echo "Full" >"$dir/power_supply/macsmc-battery/status"
    echo "Battery" >"$dir/power_supply/macsmc-battery/type"
    echo "System" >"$dir/power_supply/macsmc-battery/scope"
    echo "0" >"$dir/power_supply/macsmc-battery/power_now"
    echo "SECRET-BAT-SERIAL-9999" >"$dir/power_supply/macsmc-battery/serial_number"
    mkdir -p "$dir/platform_profile/platform-profile-0"
    echo "apple-clpc" >"$dir/platform_profile/platform-profile-0/name"
    echo "balanced" >"$dir/platform_profile/platform-profile-0/profile"
    echo "low-power balanced performance" >"$dir/platform_profile/platform-profile-0/choices"
    cat >"$dir/gpu/agx_stats" <<'EOF'
utilisation_status valid
util_tiler_percent 15
util_renderer_percent 88
util_device_percent 94
pstate_status valid
pstate 15
requested_frequency_hz 1578000000
achieved_frequency_hz 1578000000
busy_ns 1234567890
utilisation_source firmware-statistics-tag-0x13
utilisation_samples 42
utilisation_host_ns 99000000000
EOF
  fi

  cat >"$dir/gles_bin" <<'EOF'
#!/usr/bin/env bash
agx=""
if [[ -n ${J616C_AGX_STATS_PATH:-} && -r ${J616C_AGX_STATS_PATH:-} ]]; then
  agx=$(python3 -c 'import json,sys; print(json.dumps(open(sys.argv[1]).read().strip()))' "$J616C_AGX_STATS_PATH")
  printf '{"gles3_fp32_tflops": 11.522, "gles3_mem_bw_gbps": 372.14, "renderer": "Apple M4 Max (G16C B1)", "agx_stats_raw": %s}\n' "$agx"
else
  printf '{"gles3_fp32_tflops": 11.522, "gles3_mem_bw_gbps": 372.14, "renderer": "Apple M4 Max (G16C B1)"}\n'
fi
EOF
  chmod +x "$dir/gles_bin"

  if [[ $mode == "baseline23" ]]; then
    cat >"$dir/mlx_python" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
agx_path=${4:-}
agx_json="null"
if [[ -n $agx_path && -r $agx_path ]]; then
  agx_json=$(python3 -c 'import json,sys; print(json.dumps(open(sys.argv[1]).read().strip()))' "$agx_path")
fi
cat <<JSON
{
  "mlx_version": "0.32.4.dev202611101859+7ec53476",
  "mlx_size": ${2:-4096},
  "mlx_iters": ${3:-10},
  "mlx_vk_fp32_gemm_tflops": 10.181,
  "mlx_vk_fp16_gemm_tflops": 10.861,
  "mlx_vk_bf16_gemm_tflops": 10.990,
  "mlx_vk_bf16_nt_gemm_tflops": 6.430,
  "agx_stats_raw": $agx_json,
  "device_info": {
    "device_name": "Apple M4 Max (G16C B1)",
    "marketing_name": "Apple M4 Max",
    "driver": "Borealis",
    "gpu_cores": 40,
    "memory_size": 19814940672,
    "total_memory": 19814940672,
    "icd_path": "/home/secretuser/should-be-filtered.json",
    "serial_number": "SHOULD-NOT-LEAK"
  }
}
JSON
EOF
  else
    cat >"$dir/mlx_python" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
agx_path=${4:-}
agx_json="null"
if [[ -n $agx_path && -r $agx_path ]]; then
  agx_json=$(python3 -c 'import json,sys; print(json.dumps(open(sys.argv[1]).read().strip()))' "$agx_path")
fi
cat <<JSON
{
  "mlx_version": "0.33.0",
  "mlx_size": ${2:-4096},
  "mlx_iters": ${3:-10},
  "mlx_vk_fp32_gemm_tflops": 10.264,
  "mlx_vk_fp16_gemm_tflops": 11.002,
  "mlx_vk_bf16_gemm_tflops": 10.995,
  "mlx_vk_bf16_nt_gemm_tflops": 10.510,
  "agx_stats_raw": $agx_json,
  "device_info": {
    "device_name": "Apple M4 Max (G16C B1)",
    "marketing_name": "Apple M4 Max",
    "driver": "Borealis",
    "gpu_cores": 32,
    "memory_size": 18496880640,
    "total_memory": 18496880640
  }
}
JSON
EOF
  fi
  chmod +x "$dir/mlx_python"
}

# 1. Syntax & CLI validation
expect_rc "bash -n tools/j616c-gpu-bench.sh" 0 bash -n "$bench"
expect_rc "--help exits 0" 0 bash "$bench" --help
expect_rc "unknown option exits 2" 2 bash "$bench" --bogus-flag
expect_rc "missing --out arg exits 2" 2 bash "$bench" --out
expect_rc "invalid --mlx-size exits 2" 2 bash "$bench" --mlx-size 0
expect_rc "non-numeric --mlx-iters exits 2" 2 bash "$bench" --mlx-iters abc
expect_rc "missing --mock-dir exits 2" 2 bash "$bench" --mock-dir "$tmp/does-not-exist"
expect_rc "missing --gles-bin exits 2" 2 bash "$bench" --gles-bin "$tmp/no-bin"
expect_rc "missing --mlx-python exits 2" 2 bash "$bench" --mlx-python "$tmp/no-py"

# 2. Full mock baseline 2.3 run (--json + --out)
mock23=$tmp/mock23
make_mock "$mock23" baseline23
out23=$tmp/sub/report23.json
expect_rc "baseline 2.3 full mock run exits 0" 0 bash "$bench" --mock-dir "$mock23" --json --out "$out23"
if [[ -f $out23 ]]; then pass "--out writes JSON file creating parent dir"; else fail "--out file missing"; fi
assert_py "schema_version is 1" "$out23" 'd["schema_version"] == 1'
assert_py "dry_run is false" "$out23" 'd["dry_run"] is False'
assert_py "baseline kernel captured" "$out23" 'd["system"]["kernel"] == "7.3.0-1-2.3-ARCH"'
assert_py "baseline battery power_w is 16.0" "$out23" 'd["system"]["ac_online"] == 0 and d["system"]["battery_power_w"] == 16.0'
assert_py "baseline platform_profiles empty" "$out23" 'd["system"]["platform_profiles"] == []'
assert_py "dt_gpu_cores popcount is 32" "$out23" 'd["telemetry"]["dt_gpu_cores"] == 32'
assert_py "baseline mlx_gpu_cores mismatch flagged" "$out23" 'd["telemetry"]["mlx_gpu_cores"] == 40 and d["telemetry"]["gpu_cores_match"] is False'
assert_py "baseline memory overpromise is +1257 MiB" "$out23" 'd["telemetry"]["kernel_client_limit_mib"] == 17640 and d["telemetry"]["mlx_memory_size_mib"] == 18897 and d["telemetry"]["gpu_memory_overpromise_mib"] == 1257'
assert_py "baseline agx_stats stale flagged unhealthy" "$out23" 'd["telemetry"]["agx_stats"]["utilisation_status"] == "stale" and d["telemetry"]["agx_stats_healthy"] is False and d["telemetry"]["agx_stats_source"] == "under_load"'
assert_py "gles3 metrics parsed" "$out23" 'd["gles3"]["status"] == "ok" and d["gles3"]["fp32_tflops"] == 11.522 and d["gles3"]["mem_bw_gbps"] == 372.14'
assert_py "mlx_vulkan metrics parsed" "$out23" 'd["mlx_vulkan"]["status"] == "ok" and d["mlx_vulkan"]["fp32_gemm_tflops"] == 10.181 and d["mlx_vulkan"]["fp16_gemm_tflops"] == 10.861 and d["mlx_vulkan"]["bf16_gemm_tflops"] == 10.99 and d["mlx_vulkan"]["bf16_nt_gemm_tflops"] == 6.43'
assert_not_grep "privacy: battery serial_number never leaked" "SECRET-BAT-SERIAL-9999" "$out23"
assert_not_grep "privacy: battery manufacturer never leaked" "SECRET-MFG-NAME" "$out23"
assert_not_grep "privacy: battery model_name never leaked" "SECRET-MODEL-XYZ" "$out23"
assert_not_grep "privacy: non-allowlisted icd_path stripped" "should-be-filtered" "$out23"
assert_not_grep "privacy: non-allowlisted device_info serial stripped" "SHOULD-NOT-LEAK" "$out23"

# 3. Patched 3.1 + fixed MLX mock run (human summary + --out)
mock31=$tmp/mock31
make_mock "$mock31" patched31
out31=$tmp/report31.json
expect_rc "patched 3.1 mock run (human output + --out) exits 0" 0 bash "$bench" --mock-dir "$mock31" --mlx-size 2048 --mlx-iters 5 --out "$out31"
assert_grep "human output shows kernel 3.1" "kernel:.*7\.3\.0-1-3\.1-ARCH" "$tmp/out"
assert_grep "human output shows apple-clpc balanced" "platform_profile:.*apple-clpc=balanced" "$tmp/out"
assert_grep "human output shows gles3 PASS" "gles3:.*PASS.*11\.522 TFLOPS" "$tmp/out"
assert_grep "human output shows mlx_vulkan PASS" "mlx_vulkan:.*PASS N=2048" "$tmp/out"
assert_py "3.1 platform_profile apple-clpc parsed" "$out31" 'len(d["system"]["platform_profiles"]) == 1 and d["system"]["platform_profiles"][0]["name"] == "apple-clpc" and d["system"]["platform_profiles"][0]["choices"] == ["low-power", "balanced", "performance"]'
assert_py "3.1 gpu_cores match is True" "$out31" 'd["telemetry"]["dt_gpu_cores"] == 32 and d["telemetry"]["mlx_gpu_cores"] == 32 and d["telemetry"]["gpu_cores_match"] is True'
assert_py "3.1 memory overpromise is 0 MiB" "$out31" 'd["telemetry"]["gpu_memory_overpromise_mib"] == 0'
assert_py "3.1 agx_stats healthy with samples=42" "$out31" 'd["telemetry"]["agx_stats_healthy"] is True and d["telemetry"]["agx_stats"]["utilisation_samples"] == 42 and d["telemetry"]["agx_stats"]["achieved_frequency_hz"] == 1578000000'
assert_py "custom --mlx-size and --mlx-iters forwarded" "$out31" 'd["mlx_vulkan"]["size"] == 2048 and d["mlx_vulkan"]["iters"] == 5'

# 4. --dry-run must NOT execute gles_bin, gcc, or mlx_python
mockdry=$tmp/mockdry
make_mock "$mockdry" patched31
cat >"$mockdry/gles_bin" <<'EOF'
#!/usr/bin/env bash
echo "SHOULD NEVER RUN IN DRY-RUN" >&2
exit 99
EOF
cat >"$mockdry/mlx_python" <<'EOF'
#!/usr/bin/env bash
echo "SHOULD NEVER RUN IN DRY-RUN" >&2
exit 99
EOF
chmod +x "$mockdry/gles_bin" "$mockdry/mlx_python"
outdry=$tmp/dry.json
expect_rc "--dry-run --json exits 0 without invoking benchmarks" 0 bash "$bench" --mock-dir "$mockdry" --dry-run --json --out "$outdry"
assert_py "dry_run flag is True" "$outdry" 'd["dry_run"] is True'
assert_py "dry-run statuses and availability" "$outdry" 'd["gles3"]["status"] == "dry-run" and d["gles3"]["available"] is True and d["mlx_vulkan"]["status"] == "dry-run" and d["mlx_vulkan"]["available"] is True'
assert_py "dry-run still reads sysfs telemetry" "$outdry" 'd["telemetry"]["dt_gpu_cores"] == 32 and d["telemetry"]["agx_stats_source"] == "sysfs"'

# 5. --skip-gles and --skip-mlx independently and together
out_skip_gles=$tmp/skip_gles.json
expect_rc "--skip-gles exits 0" 0 bash "$bench" --mock-dir "$mock31" --skip-gles --json --out "$out_skip_gles"
assert_py "--skip-gles marks gles3 skipped and runs mlx" "$out_skip_gles" 'd["gles3"]["status"] == "skipped" and d["mlx_vulkan"]["status"] == "ok"'

out_skip_mlx=$tmp/skip_mlx.json
expect_rc "--skip-mlx exits 0" 0 bash "$bench" --mock-dir "$mock31" --skip-mlx --json --out "$out_skip_mlx"
assert_py "--skip-mlx marks mlx skipped and captures hot agx_stats from gles" "$out_skip_mlx" 'd["gles3"]["status"] == "ok" and d["mlx_vulkan"]["status"] == "skipped" and d["telemetry"]["agx_stats_source"] == "under_load"'

out_skip_both=$tmp/skip_both.json
expect_rc "--skip-gles --skip-mlx exits 0" 0 bash "$bench" --mock-dir "$mock31" --skip-gles --skip-mlx --json --out "$out_skip_both"
assert_py "both skipped still collects telemetry" "$out_skip_both" 'd["gles3"]["status"] == "skipped" and d["mlx_vulkan"]["status"] == "skipped" and d["telemetry"]["dt_gpu_cores"] == 32'

# 6. Error handling: failing GLES binary, malformed JSON, failing MLX python, missing MLX python
mockerr=$tmp/mockerr
make_mock "$mockerr" patched31
cat >"$mockerr/gles_bin" <<'EOF'
#!/usr/bin/env bash
echo "simulated EGL failure" >&2
exit 1
EOF
chmod +x "$mockerr/gles_bin"
outerr=$tmp/err_gles.json
expect_rc "failing gles_bin exits 1 while still running mlx and writing --out" 1 bash "$bench" --mock-dir "$mockerr" --json --out "$outerr"
assert_py "failing gles records error while mlx still succeeds" "$outerr" 'd["gles3"]["status"] == "error" and "simulated EGL failure" in d["gles3"]["error"] and d["mlx_vulkan"]["status"] == "ok"'

cat >"$mockerr/gles_bin" <<'EOF'
#!/usr/bin/env bash
echo "not-json"
EOF
chmod +x "$mockerr/gles_bin"
outbadjson=$tmp/err_badjson.json
expect_rc "invalid JSON from gles_bin exits 1" 1 bash "$bench" --mock-dir "$mockerr" --skip-mlx --json --out "$outbadjson"
assert_py "invalid gles JSON recorded as error" "$outbadjson" 'd["gles3"]["status"] == "error" and "invalid JSON" in d["gles3"]["error"]'

rm -f "$mockerr/mlx_python"
outnomlx=$tmp/err_nomlx.json
expect_rc "missing mlx_python (not skipped) exits 1 with unavailable status" 1 bash "$bench" --mock-dir "$mockerr" --skip-gles --json --out "$outnomlx"
assert_py "missing mlx_python marked unavailable" "$outnomlx" 'd["mlx_vulkan"]["status"] == "unavailable" and d["mlx_vulkan"]["available"] is False'

cat >"$mockerr/mlx_python" <<'EOF'
#!/usr/bin/env bash
echo "simulated Vulkan OOM" >&2
exit 1
EOF
chmod +x "$mockerr/mlx_python"
outerrmlx=$tmp/err_mlx.json
expect_rc "failing mlx_python exits 1" 1 bash "$bench" --mock-dir "$mockerr" --skip-gles --json --out "$outerrmlx"
assert_py "failing mlx records stderr reason" "$outerrmlx" 'd["mlx_vulkan"]["status"] == "error" and "simulated Vulkan OOM" in d["mlx_vulkan"]["error"]'

cat >"$mockerr/mlx_python" <<'EOF'
#!/usr/bin/env bash
echo "{not valid json"
EOF
chmod +x "$mockerr/mlx_python"
outbadmlx=$tmp/err_badmlx.json
expect_rc "invalid JSON from mlx_python exits 1" 1 bash "$bench" --mock-dir "$mockerr" --skip-gles --json --out "$outbadmlx"
assert_py "invalid mlx JSON recorded as error" "$outbadmlx" 'd["mlx_vulkan"]["status"] == "error" and "invalid JSON" in d["mlx_vulkan"]["error"]'

# Missing gcc when gles_bin is absent (override PATH with clean dir containing python3 only)
mocknogcc=$tmp/mocknogcc
make_mock "$mocknogcc" patched31
rm -f "$mocknogcc/gles_bin"
ln -s "$(command -v bash)" "$mocknogcc/bin/bash"
ln -s "$(command -v python3)" "$mocknogcc/bin/python3"
ln -s "$(command -v mktemp)" "$mocknogcc/bin/mktemp"
ln -s "$(command -v dirname)" "$mocknogcc/bin/dirname"
ln -s "$(command -v mkdir)" "$mocknogcc/bin/mkdir"
ln -s "$(command -v mv)" "$mocknogcc/bin/mv"
ln -s "$(command -v rm)" "$mocknogcc/bin/rm"
ln -s "$(command -v head)" "$mocknogcc/bin/head"
ln -s "$(command -v tr)" "$mocknogcc/bin/tr"
outnogcc=$tmp/err_nogcc.json
expect_rc "missing gcc without --gles-bin exits 1 with unavailable status" 1 env PATH="$mocknogcc/bin" bash "$bench" --mock-dir "$mocknogcc" --skip-mlx --json --out "$outnogcc"
assert_py "missing gcc marks gles3 unavailable" "$outnogcc" 'd["gles3"]["status"] == "unavailable" and d["gles3"]["available"] is False'

# 7. Temp directory cleanup check
troot=$tmp/tmproot
mkdir -p "$troot"
TMPDIR="$troot" bash "$bench" --mock-dir "$mock31" --json >/dev/null
leftover=$(find "$troot" -mindepth 1 | wc -l)
if [[ $leftover == 0 ]]; then
  pass "no leftover temp directories or files after run"
else
  fail "found $leftover leftover temp entries in TMPDIR"
fi

echo ""
echo "j616c-gpu-bench-test: $((n - fails)) passed, $fails failed (total $n)"
((fails == 0))
