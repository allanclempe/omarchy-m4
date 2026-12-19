#!/bin/bash
# Host unit tests for tools/gpu-bench-ac-check.sh (OMS-64, JOURNEY 9.115).
# Plain Bash, runs on Linux without root or host writes.
set -euo pipefail

REPO_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
CHECK="$REPO_ROOT/tools/gpu-bench-ac-check.sh"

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

write_supply() {
  local root=$1 name=$2
  shift 2
  mkdir -p "$root/$name"
  while (($# >= 2)); do
    printf '%s\n' "$2" >"$root/$name/$1"
    shift 2
  done
}

write_patched_pkg() {
  local dir=$1
  mkdir -p "$dir/gpu_native"
  cat >"$dir/gpu_native/report.schema.json" <<'JSON'
{
  "properties": {
    "tool": {
      "type": "object",
      "properties": {
        "name": {
          "enum": [
            "omarchy-m-test",
            "lab"
          ]
        }
      }
    }
  }
}
JSON
  cat >"$dir/gpu_benchmark.py" <<'PY'
def cli(args, host):
    start = snapshot(host)
    ac = start.get('ac')
    if ac == 'offline':
        host.show('GPU benchmarks require AC power, but this Mac is on battery. Plug in AC power and run again. Nothing ran.')
        return 2
    if ac == 'unknown':
        host.show('GPU benchmarks require confirmed AC power, but AC status could not be determined. Plug in AC power and run again. Nothing ran.')
        return 2
    document = execute(host, machine=machine, start=start)
    problems = gpu_schema.errors(schema, document)
    if problems:
        for problem in problems[:5]:
            host.show('  - ' + problem)
        return 4
PY
  cat >"$dir/gpu_native/launcher.py" <<'PY'
DESKTOP_MODELS = ("Apple Mac mini", "Apple Mac Studio", "Apple iMac", "Apple Mac Pro")
def read_ac(power_supply=None, model_path=None):
    scope = 'Device'
    return 'online'
PY
}

write_unpatched_pkg() {
  local dir=$1
  mkdir -p "$dir/gpu_native"
  cat >"$dir/gpu_native/report.schema.json" <<'JSON'
{
  "properties": {
    "tool": {
      "type": "object",
      "properties": {
        "name": {
          "const": "omarchy-m-test"
        }
      }
    }
  }
}
JSON
  cat >"$dir/gpu_benchmark.py" <<'PY'
def cli(args, host):
    document = execute(host)
    if gpu_schema.errors(schema, document):
        host.show('Benchmark result failed its privacy/schema boundary; nothing was signed, written or uploaded.')
        return 4
PY
  cat >"$dir/gpu_native/launcher.py" <<'PY'
def snapshot():
    return {'ac': 'unknown'}
PY
}

patched_pkg="$tmp/pkg-patched"
unpatched_pkg="$tmp/pkg-unpatched"
write_patched_pkg "$patched_pkg"
write_unpatched_pkg "$unpatched_pkg"

laptop_model="$tmp/model-laptop"
printf 'Apple MacBook Pro (16-inch, M4 Max)\0' >"$laptop_model"

# --- Fixture 1: Laptop on AC + patched package (and verify zero serial leakage) ---
f1="$tmp/f1"
write_supply "$f1" macsmc-ac type Mains online 1
write_supply "$f1" macsmc-battery type Battery scope System present 1 status Full \
  serial_number FAKE-BATTERY-SERIAL-99999 manufacturer "Secret Battery Corp" model_name "SecretModel"
write_supply "$f1" tps6598x-source-psy-1-08 type USB online 1
write_supply "$f1" tps6598x-source-psy-1-0a type USB online 0

run_check --power-supply-dir "$f1" --dt-model "$laptop_model" --pkg-dir "$patched_pkg" --require-cli-fix

assert_eq "laptop on AC patched exits 0" "0" "$last_rc"
assert_contains "laptop on AC passes ac_power" \
  "ac_power: PASS (ac=online form_factor=laptop mains=1/1 ext_online=2/3 system_battery=yes)" "$last_out"
assert_contains "patched report_schema passes" "report_schema: PASS (path=$patched_pkg/gpu_native/report.schema.json tool_name=omarchy-m-test,lab)" "$last_out"
assert_contains "patched gpu_benchmark_py passes" "gpu_benchmark_py: PASS (path=$patched_pkg/gpu_benchmark.py ac_preflight=yes schema_errors=concrete)" "$last_out"
assert_contains "patched launcher_py passes" "launcher_py: PASS (path=$patched_pkg/gpu_native/launcher.py desktop_ac=yes)" "$last_out"
assert_contains "laptop on AC patched result PASS" "result: PASS (0 issues)" "$last_out"
assert_not_contains "never leaks battery serial_number" "FAKE-BATTERY-SERIAL-99999" "$last_out"
assert_not_contains "never leaks battery manufacturer" "Secret Battery Corp" "$last_out"
assert_not_contains "never leaks battery model_name" "SecretModel" "$last_out"

# --- Fixture 2: Laptop on battery (macsmc-ac online=0, even if USB port reports online=1) ---
f2="$tmp/f2"
write_supply "$f2" macsmc-ac type Mains online 0
write_supply "$f2" macsmc-battery type Battery scope System present 1 status Discharging serial_number SECRET-BAT-2
write_supply "$f2" tps6598x-source-psy-1-08 type USB online 1

run_check --power-supply-dir "$f2" --dt-model "$laptop_model" --pkg-dir "$patched_pkg"

assert_eq "laptop on battery exits 1" "1" "$last_rc"
assert_contains "laptop on battery fails ac_power with plug-in hint" \
  "ac_power: FAIL (ac=offline form_factor=laptop mains=0/1 ext_online=1/2 system_battery=yes reason=on_battery_plug_in_ac)" "$last_out"
assert_contains "laptop on battery reports 1 issue" "result: FAIL (1 issues)" "$last_out"
assert_not_contains "battery fixture leaks no serial" "SECRET-BAT-2" "$last_out"

# --- Fixture 3: Laptop charging over USB-PD only (no Mains supply) ---
f3="$tmp/f3"
write_supply "$f3" macsmc-battery type Battery scope System present 1
write_supply "$f3" tps6598x-source-psy-1-08 type USB online 1

run_check --power-supply-dir "$f3" --dt-model "$laptop_model" --pkg-dir "$patched_pkg"

assert_eq "laptop USB-PD online exits 0" "0" "$last_rc"
assert_contains "laptop USB-PD online passes ac_power" \
  "ac_power: PASS (ac=online form_factor=laptop mains=0/0 ext_online=1/1 system_battery=yes)" "$last_out"

# --- Fixture 4: Laptop with only macsmc-battery (no online files) -> unknown (fail closed) ---
f4="$tmp/f4"
write_supply "$f4" macsmc-battery type Battery scope System present 1

run_check --power-supply-dir "$f4" --dt-model "$laptop_model" --pkg-dir "$patched_pkg"

assert_eq "laptop unknown AC exits 1" "1" "$last_rc"
assert_contains "laptop unknown AC fails closed" \
  "ac_power: FAIL (ac=unknown form_factor=laptop mains=0/0 ext_online=0/0 system_battery=yes reason=ac_not_confirmed)" "$last_out"

# --- Fixture 5: Bring-up MacBook without battery driver yet -> must NOT be classified as desktop ---
f5="$tmp/f5"
mkdir -p "$f5"
run_check --power-supply-dir "$f5" --dt-model "$laptop_model" --pkg-dir "$patched_pkg"

assert_eq "bring-up MacBook with empty power_supply exits 1" "1" "$last_rc"
assert_contains "bring-up MacBook stays laptop and fails closed" \
  "ac_power: FAIL (ac=unknown form_factor=laptop mains=0/0 ext_online=0/0 system_battery=no reason=ac_not_confirmed)" "$last_out"

write_supply "$f5" tps6598x-source-psy-1-0a type USB online 0
run_check --power-supply-dir "$f5" --dt-model "$laptop_model" --pkg-dir "$patched_pkg"

assert_eq "bring-up MacBook with offline USB exits 1" "1" "$last_rc"
assert_contains "bring-up MacBook offline USB reports offline" \
  "ac_power: FAIL (ac=offline form_factor=laptop mains=0/0 ext_online=0/1 system_battery=no reason=on_battery_plug_in_ac)" "$last_out"

# --- Fixture 6: Desktop Macs (Mac Studio, Mac mini, iMac, Mac Pro) ---
f6="$tmp/f6"
mkdir -p "$f6"
for model in "Apple Mac Studio (M4 Max, 2025)" "Apple Mac mini (M2, 2023)" "Apple iMac (24-inch (4-port), M4, 2024)" "Apple Mac Pro (2023)"; do
  mfile="$tmp/model-desktop"
  printf '%s\0' "$model" >"$mfile"
  run_check --power-supply-dir "$f6" --dt-model "$mfile" --pkg-dir "$patched_pkg"
  assert_eq "desktop $model empty power_supply exits 0" "0" "$last_rc"
  assert_contains "desktop $model passes as desktop_no_battery" \
    "ac_power: PASS (ac=online form_factor=desktop mains=0/0 ext_online=0/0 system_battery=no reason=desktop_no_battery)" "$last_out"
done

# Desktop Mac mini with wireless mouse battery (scope=Device) and idle USB-C ports (online=0)
f6p="$tmp/f6-peripherals"
write_supply "$f6p" hidpp_battery_0 type Battery scope Device present 1 serial_number MOUSE-SERIAL-777
write_supply "$f6p" tps6598x-source-psy-1-0a type USB online 0
mfile="$tmp/model-mini"
printf 'Apple Mac mini (M4 Pro, 2024)\0' >"$mfile"

run_check --power-supply-dir "$f6p" --dt-model "$mfile" --pkg-dir "$patched_pkg"

assert_eq "desktop with Device mouse battery and idle USB-C exits 0" "0" "$last_rc"
assert_contains "desktop ignores Device battery and passes" \
  "ac_power: PASS (ac=online form_factor=desktop mains=0/0 ext_online=0/1 system_battery=no ignored_device_supplies=1 reason=desktop_no_battery)" "$last_out"
assert_not_contains "desktop ignores mouse serial" "MOUSE-SERIAL-777" "$last_out"

# Desktop with a system-scoped UPS battery and no online mains -> fails closed
f6u="$tmp/f6-ups"
write_supply "$f6u" hid-ups type Battery scope System present 1
run_check --power-supply-dir "$f6u" --dt-model "$mfile" --pkg-dir "$patched_pkg"

assert_eq "desktop with system UPS fails closed" "1" "$last_rc"
assert_contains "desktop with system UPS reports ac_not_confirmed" "reason=ac_not_confirmed" "$last_out"

# --- Fixture 7: Unreadable/missing power_supply dir fails closed ---
run_check --power-supply-dir "$tmp/no-such-ps" --dt-model "$mfile" --pkg-dir "$patched_pkg"

assert_eq "missing power_supply dir exits 1" "1" "$last_rc"
assert_contains "missing power_supply reports power_supply_unreadable" "reason=power_supply_unreadable" "$last_out"

# --- Fixture 8: Unpatched omarchy_m_test package (default vs --power-only vs --require-cli-fix) ---
run_check --power-supply-dir "$f1" --dt-model "$laptop_model" --pkg-dir "$unpatched_pkg"

assert_eq "unpatched pkg fails by default" "1" "$last_rc"
assert_contains "unpatched pkg flags stale schema const" "report_schema: FAIL (path=$unpatched_pkg/gpu_native/report.schema.json reason=stale_const_omarchy_m_test)" "$last_out"
assert_contains "unpatched pkg flags missing AC preflight" "gpu_benchmark_py: FAIL (path=$unpatched_pkg/gpu_benchmark.py reason=missing_ac_preflight)" "$last_out"
assert_contains "unpatched pkg flags missing desktop AC detection" "launcher_py: FAIL (path=$unpatched_pkg/gpu_native/launcher.py reason=missing_desktop_ac_detection)" "$last_out"
assert_contains "unpatched pkg counts 3 issues" "result: FAIL (3 issues)" "$last_out"

run_check --power-supply-dir "$f1" --dt-model "$laptop_model" --pkg-dir "$unpatched_pkg" --power-only

assert_eq "unpatched pkg passes with --power-only" "0" "$last_rc"
assert_contains "--power-only reports schema as INFO" "report_schema: INFO (path=$unpatched_pkg/gpu_native/report.schema.json reason=stale_const_omarchy_m_test power_only=yes)" "$last_out"
assert_contains "--power-only reports gpu_benchmark_py as INFO" "gpu_benchmark_py: INFO (path=$unpatched_pkg/gpu_benchmark.py reason=missing_ac_preflight power_only=yes)" "$last_out"
assert_contains "--power-only reports launcher_py as INFO" "launcher_py: INFO (path=$unpatched_pkg/gpu_native/launcher.py reason=missing_desktop_ac_detection power_only=yes)" "$last_out"

run_check --power-supply-dir "$f1" --dt-model "$laptop_model" --pkg-dir "$unpatched_pkg" --power-only --require-cli-fix

assert_eq "--require-cli-fix overrides --power-only" "1" "$last_rc"
assert_contains "--require-cli-fix fails unpatched schema" "report_schema: FAIL" "$last_out"

# --- Fixture 9: Missing package dir (HOME isolated) ---
HOME="$tmp/empty-home" OMARCHY_M_TEST_PKG_DIR="" run_check --power-supply-dir "$f1" --dt-model "$laptop_model"
assert_eq "missing pkg dir is INFO by default" "0" "$last_rc"
assert_contains "missing pkg dir prints INFO" "omarchy_m_test: INFO (missing=no_installed_package_dir_found)" "$last_out"

HOME="$tmp/empty-home" OMARCHY_M_TEST_PKG_DIR="" run_check --power-supply-dir "$f1" --dt-model "$laptop_model" --require-cli-fix
assert_eq "missing pkg dir fails with --require-cli-fix" "1" "$last_rc"
assert_contains "missing pkg dir prints FAIL when required" "omarchy_m_test: FAIL (missing=no_installed_package_dir_found)" "$last_out"

# --- Fixture 10: CLI argument validation ---
run_check --unknown-flag
assert_eq "unknown option exits 2" "2" "$last_rc"

run_check --pkg-dir
assert_eq "missing --pkg-dir value exits 2" "2" "$last_rc"

printf 'gpu-bench-ac-check-test: %d passed, %d failed\n' "$pass" "$fail"
(( fail == 0 ))
