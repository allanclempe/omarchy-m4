#!/bin/bash
# Offline tests for tools/j714s-wifi-check.sh (OMS-93, JOURNEY-M5 M5.23).
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/../.." && pwd)
script="$repo_root/tools/j714s-wifi-check.sh"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0

assert_eq() {
  local label=$1 expected=$2 actual=$3
  if [[ $actual == "$expected" ]]; then
    pass=$((pass + 1))
  else
    echo "FAIL [$label]: expected '$expected', got '$actual'" >&2
    fail=$((fail + 1))
  fi
}

assert_contains() {
  local label=$1 needle=$2 haystack=$3
  if grep -Fq -- "$needle" <<<"$haystack"; then
    pass=$((pass + 1))
  else
    echo "FAIL [$label]: expected to find '$needle'" >&2
    echo "--- output ---" >&2
    echo "$haystack" >&2
    fail=$((fail + 1))
  fi
}

assert_not_contains() {
  local label=$1 needle=$2 haystack=$3
  if ! grep -Fq -- "$needle" <<<"$haystack"; then
    pass=$((pass + 1))
  else
    echo "FAIL [$label]: expected NOT to find '$needle'" >&2
    echo "--- output ---" >&2
    echo "$haystack" >&2
    fail=$((fail + 1))
  fi
}

make_fixture() {
  local dir=$1 driver=${2:-apple_centauri_t6050} pci_id=${3:-106B:1900}
  mkdir -p "$dir/dt" \
    "$dir/sys/devices/pci0000:00/0000:00:00.0/of_node" \
    "$dir/sys/devices/pci0000:00/0000:00:00.0/0000:01:00.0" \
    "$dir/sys/class/net/wlan0/wireless" \
    "$dir/sys/module/$driver/holders" \
    "$dir/iwd" "$dir/omt"

  printf 'apple,j714s\0apple,t6050\0apple,arm-platform\0' >"$dir/dt/compatible"
  printf 'DRIVER=%s\nPCI_ID=%s\n' "$driver" "$pci_id" >"$dir/sys/devices/pci0000:00/0000:00:00.0/0000:01:00.0/uevent"
  ln -s "../../../devices/pci0000:00/0000:00:00.0/0000:01:00.0" "$dir/sys/class/net/wlan0/device"
  printf 'up\n' >"$dir/sys/class/net/wlan0/operstate"

  printf 'live\n' >"$dir/sys/module/$driver/initstate"
  if [[ $driver == "apple_centauri_t6050" ]]; then
    mkdir -p "$dir/sys/module/btcentauri_t6050"
    printf 'live\n' >"$dir/sys/module/btcentauri_t6050/initstate"
    ln -s "../../btcentauri_t6050" "$dir/sys/module/$driver/holders/btcentauri_t6050"
    : >"$dir/sys/devices/pci0000:00/0000:00:00.0/of_node/apple,function-warm-reset"
    : >"$dir/sys/devices/pci0000:00/0000:00:00.0/of_node/apple,warm-reset-writes"
  fi

  printf '\x00\x01N1 not in its ROM (stage %%#x); warm reset\x00' >"$dir/apple_centauri_t6050.ko"
  printf '[Rank]\nBandModifier6GHz=0.0\n' >"$dir/iwd/usr-main.conf"
  printf '# N1 override\n' >"$dir/iwd/run-main.conf"
  cat >"$dir/iw-link.txt" <<'EOF'
Connected to aa:bb:cc:dd:ee:ff (on wlan0)
	SSID: SecretTestNetworkSSID
	freq: 5180.0
	signal: -48 dBm
EOF

  cat >"$dir/omt/changes.py" <<'PY'
CENTAURI_T6050_DRIVER = "apple_centauri_t6050"
CENTAURI_DRIVER = "apple_centauri"
CENTAURI_WARM_RESET_PROPERTIES = ("apple,function-warm-reset", "apple,warm-reset-writes")
WIFI_DRIVERS = {"brcmfmac": ("brcmfmac_wcc", "brcmfmac"), CENTAURI_T6050_DRIVER: ("btcentauri_t6050", CENTAURI_T6050_DRIVER)}
CENTAURI_T6050_RELOAD_CHECK_SCRIPT = 'grep -aFq "N1 not in its ROM"'
PY
  cat >"$dir/omt/network.py" <<'PY'
def first_join(ctx):
    return f"reloaded ({link.driver})"
PY
}

# 1. Fully ready J714s T6050 (plain .ko, 5 GHz, #101 override, patched omarchy-m-test)
f1="$tmp/f1"
make_fixture "$f1"
rc=0
out=$(bash "$script" \
  --dt-dir "$f1/dt" \
  --sys-dir "$f1/sys" \
  --module-file "$f1/apple_centauri_t6050.ko" \
  --iwd-etc-file "$f1/iwd/run-main.conf" \
  --iwd-run-file "$f1/iwd/run-main.conf" \
  --iwd-usr-file "$f1/iwd/usr-main.conf" \
  --iw-link-file "$f1/iw-link.txt" \
  --changes-py "$f1/omt/changes.py" \
  --require-reload-ready --require-patched-test) || rc=$?
assert_eq "f1 exit" "0" "$rc"
assert_contains "f1 summary" "result: PASS (0 fail, 0 warn, 7 pass)" "$out"
assert_contains "f1 driver" "wifi_driver:           PASS (iface=wlan0 driver=apple_centauri_t6050" "$out"
assert_contains "f1 reload" "kernel_reload_support: PASS (aurora-silicon/linux#3955" "$out"
assert_contains "f1 band" "band=5GHz(5180MHz)" "$out"
assert_not_contains "f1 no SSID leak" "SecretTestNetworkSSID" "$out"
assert_not_contains "f1 no BSSID leak" "aa:bb:cc:dd:ee:ff" "$out"

# 2. Large (>1 MiB) plain .ko and compressed .ko.zst (verifies zero SIGPIPE under pipefail) + corrupt .ko.zst
python3 - "$f1/large-supported.ko" <<'PY'
import sys
with open(sys.argv[1], "wb") as f:
    f.write(b"\x00\x01N1 not in its ROM (stage %#x); warm reset\n\x00")
    f.write((b"0123456789abcdef\n" * 80000))  # ~1.36 MiB trailing lines
PY
rc=0
out=$(bash "$script" \
  --dt-dir "$f1/dt" --sys-dir "$f1/sys" \
  --module-file "$f1/large-supported.ko" \
  --iwd-etc-file "$f1/iwd/run-main.conf" \
  --iwd-run-file "$f1/iwd/run-main.conf" \
  --iwd-usr-file "$f1/iwd/usr-main.conf" \
  --iw-link-file "$f1/iw-link.txt" \
  --changes-py "$f1/omt/changes.py" \
  --require-reload-ready --require-patched-test) || rc=$?
assert_eq "f1 large plain exit" "0" "$rc"
assert_contains "f1 large plain pass" "kernel_reload_support: PASS" "$out"

if command -v zstd >/dev/null 2>&1; then
  zstd -q -o "$f1/large-supported.ko.zst" "$f1/large-supported.ko"
  rc=0
  out=$(bash "$script" \
    --dt-dir "$f1/dt" --sys-dir "$f1/sys" \
    --module-file "$f1/large-supported.ko.zst" \
    --iwd-etc-file "$f1/iwd/run-main.conf" \
    --iwd-run-file "$f1/iwd/run-main.conf" \
    --iwd-usr-file "$f1/iwd/usr-main.conf" \
    --iw-link-file "$f1/iw-link.txt" \
    --changes-py "$f1/omt/changes.py" \
    --require-reload-ready --require-patched-test) || rc=$?
  assert_eq "f1 large zst exit" "0" "$rc"
  assert_contains "f1 large zst pass" "kernel_reload_support: PASS" "$out"

  printf 'not-valid-zstd-data\n' >"$f1/corrupt.ko.zst"
  rc=0
  out=$(bash "$script" \
    --dt-dir "$f1/dt" --sys-dir "$f1/sys" \
    --module-file "$f1/corrupt.ko.zst" \
    --iwd-etc-file "$f1/iwd/run-main.conf" \
    --iw-link-file "$f1/iw-link.txt" \
    --changes-py "$f1/omt/changes.py" \
    --require-reload-ready) || rc=$?
  assert_eq "f1 corrupt zst exit" "1" "$rc"
  assert_contains "f1 corrupt zst msg" "failed to decompress apple_centauri_t6050 module" "$out"
fi

# 3. Pre-#3955 v272-28 kernel + unpatched omarchy-m-test + global BandModifier6GHz=0.0
f2="$tmp/f2"
make_fixture "$f2"
printf '\x00\x01centauri_t6050_rewake\x00' >"$f2/apple_centauri_t6050.ko"
cat >"$f2/omt/changes.py" <<'PY'
WIFI_DRIVER = "brcmfmac"
PY
cat >"$f2/omt/network.py" <<'PY'
def first_join(ctx):
    return f"reloaded ({changes.WIFI_DRIVER})"
PY
rc=0
out=$(IWD_ETC_FILE="$f2/iwd/absent" IWD_RUN_FILE="$f2/iwd/absent" bash "$script" \
  --dt-dir "$f2/dt" --sys-dir "$f2/sys" \
  --module-file "$f2/apple_centauri_t6050.ko" \
  --iwd-usr-file "$f2/iwd/usr-main.conf" \
  --iw-link-file "$f2/iw-link.txt" \
  --changes-py "$f2/omt/changes.py") || rc=$?
assert_eq "f2 default exit" "0" "$rc"
assert_contains "f2 kernel warn" "kernel_reload_support: WARN" "$out"
assert_contains "f2 iwd warn" "wifi_band_and_iwd:     WARN" "$out"
assert_contains "f2 omt warn" "omarchy_m_test:        WARN" "$out"

rc=0
out=$(IWD_ETC_FILE="$f2/iwd/absent" IWD_RUN_FILE="$f2/iwd/absent" bash "$script" \
  --dt-dir "$f2/dt" --sys-dir "$f2/sys" \
  --module-file "$f2/apple_centauri_t6050.ko" \
  --iwd-usr-file "$f2/iwd/usr-main.conf" \
  --iw-link-file "$f2/iw-link.txt" \
  --changes-py "$f2/omt/changes.py" \
  --require-reload-ready --require-patched-test) || rc=$?
assert_eq "f2 strict exit" "1" "$rc"
assert_contains "f2 strict kernel fail" "kernel_reload_support: FAIL" "$out"
assert_contains "f2 strict omt fail" "omarchy_m_test:        FAIL" "$out"

# 4. Missing root-port DT warm-reset property
f3="$tmp/f3"
make_fixture "$f3"
rm -f "$f3/sys/devices/pci0000:00/0000:00:00.0/of_node/apple,warm-reset-writes"
rc=0
out=$(bash "$script" \
  --dt-dir "$f3/dt" --sys-dir "$f3/sys" \
  --module-file "$f3/apple_centauri_t6050.ko" \
  --iwd-etc-file "$f3/iwd/run-main.conf" \
  --iw-link-file "$f3/iw-link.txt" \
  --changes-py "$f3/omt/changes.py" \
  --require-reload-ready) || rc=$?
assert_eq "f3 dt fail exit" "1" "$rc"
assert_contains "f3 dt fail" "dt_warm_reset:         FAIL (missing root-port DT properties: apple,warm-reset-writes" "$out"

# 5. Unexpected holder on apple_centauri_t6050
f4="$tmp/f4"
make_fixture "$f4"
touch "$f4/sys/module/apple_centauri_t6050/holders/stray_mod"
rc=0
out=$(bash "$script" \
  --dt-dir "$f4/dt" --sys-dir "$f4/sys" \
  --module-file "$f4/apple_centauri_t6050.ko" \
  --iwd-etc-file "$f4/iwd/run-main.conf" \
  --iw-link-file "$f4/iw-link.txt" \
  --changes-py "$f4/omt/changes.py") || rc=$?
assert_eq "f4 holder fail exit" "1" "$rc"
assert_contains "f4 holder fail" "module_state:          FAIL" "$out"
assert_contains "f4 holder name" "unexpected_holders=stray_mod" "$out"

# 6. Built-in apple_centauri_t6050 (no initstate)
f5="$tmp/f5"
make_fixture "$f5"
rm -f "$f5/sys/module/apple_centauri_t6050/initstate"
rc=0
out=$(bash "$script" \
  --dt-dir "$f5/dt" --sys-dir "$f5/sys" \
  --module-file "$f5/apple_centauri_t6050.ko" \
  --iwd-etc-file "$f5/iwd/run-main.conf" \
  --iw-link-file "$f5/iw-link.txt" \
  --changes-py "$f5/omt/changes.py" \
  --require-reload-ready) || rc=$?
assert_eq "f5 builtin fail exit" "1" "$rc"
assert_contains "f5 builtin fail" "module_state:          FAIL" "$out"

# 7. Non-T6050 apple_centauri
f6="$tmp/f6"
make_fixture "$f6" "apple_centauri" "106B:1902"
rc=0
out=$(bash "$script" \
  --dt-dir "$f6/dt" --sys-dir "$f6/sys" \
  --iwd-etc-file "$f6/iwd/run-main.conf" \
  --iw-link-file "$f6/iw-link.txt" \
  --changes-py "$f6/omt/changes.py") || rc=$?
assert_eq "f6 centauri default exit" "0" "$rc"
assert_contains "f6 centauri driver warn" "wifi_driver:           WARN" "$out"
assert_contains "f6 centauri reload warn" "kernel_reload_support: WARN" "$out"

rc=0
out=$(bash "$script" \
  --dt-dir "$f6/dt" --sys-dir "$f6/sys" \
  --iwd-etc-file "$f6/iwd/run-main.conf" \
  --iw-link-file "$f6/iw-link.txt" \
  --changes-py "$f6/omt/changes.py" \
  --require-reload-ready) || rc=$?
assert_eq "f6 centauri strict exit" "1" "$rc"
assert_contains "f6 centauri strict fail" "kernel_reload_support: FAIL" "$out"

# 8. Broadcom brcmfmac (BandModifier6GHz=0.0 is normal on Broadcom -> PASS!)
f7="$tmp/f7"
make_fixture "$f7" "brcmfmac" "14E4:4433"
rc=0
out=$(IWD_ETC_FILE="$f7/iwd/absent" IWD_RUN_FILE="$f7/iwd/absent" bash "$script" \
  --dt-dir "$f7/dt" --sys-dir "$f7/sys" \
  --iwd-usr-file "$f7/iwd/usr-main.conf" \
  --iw-link-file "$f7/iw-link.txt" \
  --changes-py "$f7/omt/changes.py" \
  --require-reload-ready --require-patched-test) || rc=$?
assert_eq "f7 brcmfmac exit" "0" "$rc"
assert_contains "f7 brcmfmac all pass" "result: PASS (0 fail, 0 warn, 7 pass)" "$out"

# 9. 2.4 GHz, 6 GHz, and SSID containing "freq:" (must not confuse freq parser)
f8="$tmp/f8"
make_fixture "$f8"
printf 'Connected to 00:11:22:33:44:55 (on wlan0)\n\tfreq: 2437\n' >"$f8/iw-24.txt"
printf 'Connected to 00:11:22:33:44:55 (on wlan0)\n\tfreq: 6135\n' >"$f8/iw-6.txt"
printf 'Connected to 00:11:22:33:44:55 (on wlan0)\n\tSSID: Home_freq:5g\n\tfreq: 5180.0\n' >"$f8/iw-ssid-freq.txt"
rc=0
out=$(bash "$script" \
  --dt-dir "$f8/dt" --sys-dir "$f8/sys" \
  --module-file "$f8/apple_centauri_t6050.ko" \
  --iwd-etc-file "$f8/iwd/run-main.conf" \
  --iw-link-file "$f8/iw-24.txt" \
  --changes-py "$f8/omt/changes.py") || rc=$?
assert_eq "f8 2.4GHz exit" "0" "$rc"
assert_contains "f8 2.4GHz warn" "wifi_band_and_iwd:     WARN (band=2.4GHz(2437MHz)" "$out"

rc=0
out=$(bash "$script" \
  --dt-dir "$f8/dt" --sys-dir "$f8/sys" \
  --module-file "$f8/apple_centauri_t6050.ko" \
  --iwd-etc-file "$f8/iwd/run-main.conf" \
  --iw-link-file "$f8/iw-6.txt" \
  --changes-py "$f8/omt/changes.py") || rc=$?
assert_eq "f8 6GHz exit" "0" "$rc"
assert_contains "f8 6GHz pass" "wifi_band_and_iwd:     PASS (band=6GHz(6135MHz)" "$out"

rc=0
out=$(bash "$script" \
  --dt-dir "$f8/dt" --sys-dir "$f8/sys" \
  --module-file "$f8/apple_centauri_t6050.ko" \
  --iwd-etc-file "$f8/iwd/run-main.conf" \
  --iw-link-file "$f8/iw-ssid-freq.txt" \
  --changes-py "$f8/omt/changes.py") || rc=$?
assert_eq "f8 ssid-with-freq exit" "0" "$rc"
assert_contains "f8 ssid-with-freq pass" "wifi_band_and_iwd:     PASS (band=5GHz(5180MHz)" "$out"
assert_not_contains "f8 ssid-with-freq no leak" "Home_freq:5g" "$out"

# 10. Patched changes.py with unpatched sibling network.py, and syntax-broken changes.py -> FAIL even without --require-patched-test
f9="$tmp/f9"
make_fixture "$f9"
cat >"$f9/omt/network.py" <<'PY'
def first_join(ctx):
    return f"reloaded ({changes.WIFI_DRIVER})"
PY
rc=0
out=$(bash "$script" \
  --dt-dir "$f9/dt" --sys-dir "$f9/sys" \
  --module-file "$f9/apple_centauri_t6050.ko" \
  --iwd-etc-file "$f9/iwd/run-main.conf" \
  --iw-link-file "$f9/iw-link.txt" \
  --changes-py "$f9/omt/changes.py" \
  --require-patched-test) || rc=$?
assert_eq "f9 unpatched network.py exit" "1" "$rc"
assert_contains "f9 network_link_driver" "network_link_driver" "$out"

printf 'def broken(:\n' >"$f9/omt/broken_changes.py"
rc=0
out=$(bash "$script" \
  --dt-dir "$f9/dt" --sys-dir "$f9/sys" \
  --module-file "$f9/apple_centauri_t6050.ko" \
  --iwd-etc-file "$f9/iwd/run-main.conf" \
  --iw-link-file "$f9/iw-link.txt" \
  --changes-py "$f9/omt/broken_changes.py") || rc=$?
assert_eq "f9 broken changes.py exit" "1" "$rc"
assert_contains "f9 broken changes.py fail" "omarchy_m_test:        FAIL" "$out"
assert_contains "f9 broken changes.py reason" "unreadable changes.py:" "$out"

# 11. Explicit bad arguments exit 2; non-explicit missing env var falls back gracefully
for bad_arg in "--dt-dir $tmp/nope" "--sys-dir $tmp/nope" "--module-file $tmp/nope" "--changes-py $tmp/nope" "--unknown-flag"; do
  rc=0
  # shellcheck disable=SC2086
  bash "$script" $bad_arg >/dev/null 2>&1 || rc=$?
  assert_eq "bad arg ($bad_arg) exit 2" "2" "$rc"
done

rc=0
out=$(MODULE_FILE="$tmp/nonexistent.ko" MODINFO_CMD=false bash "$script" \
  --dt-dir "$f1/dt" --sys-dir "$f1/sys" \
  --iwd-etc-file "$f1/iwd/run-main.conf" \
  --iw-link-file "$f1/iw-link.txt" \
  --changes-py "$f1/omt/changes.py") || rc=$?
assert_eq "non-explicit MODULE_FILE missing warns" "0" "$rc"
assert_contains "non-explicit MODULE_FILE verdict" "kernel_reload_support: WARN (apple_centauri_t6050 module file unreadable or missing" "$out"

# 12. Missing wireless interface -> FAIL
f10="$tmp/f10"
mkdir -p "$f10/dt" "$f10/sys/class/net/lo"
printf 'apple,j714s\0apple,t6050\0' >"$f10/dt/compatible"
rc=0
out=$(IWD_ETC_FILE="$tmp/none" IWD_RUN_FILE="$tmp/none" IWD_USR_FILE="$tmp/none" CHANGES_PY="$tmp/none" bash "$script" \
  --dt-dir "$f10/dt" --sys-dir "$f10/sys") || rc=$?
assert_eq "f10 no wifi exit" "1" "$rc"
assert_contains "f10 no wifi fail" "wifi_driver:           FAIL" "$out"

echo "j714s-wifi-check-test: $pass passed, $fail failed"
((fail == 0))
