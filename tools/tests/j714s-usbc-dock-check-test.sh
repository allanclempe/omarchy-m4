#!/bin/bash
# Offline unit tests for tools/j714s-usbc-dock-check.sh (OMS-94, JOURNEY-M5 M5.24).
set -euo pipefail

repo_root=$(cd "$(dirname "$0")/../.." && pwd)
script="$repo_root/tools/j714s-usbc-dock-check.sh"

pass=0
fail=0

ok() {
  echo "  PASS: $1"
  pass=$((pass + 1))
}

bad() {
  echo "  FAIL: $1"
  fail=$((fail + 1))
}

assert_eq() {
  local label=$1 expected=$2 actual=$3
  if [[ $expected == "$actual" ]]; then
    ok "$label"
  else
    bad "$label (expected '$expected', got '$actual')"
  fi
}

assert_contains() {
  local label=$1 needle=$2 haystack=$3
  if [[ $haystack == *"$needle"* ]]; then
    ok "$label"
  else
    bad "$label (missing '$needle')"
  fi
}

assert_not_contains() {
  local label=$1 needle=$2 haystack=$3
  if [[ $haystack != *"$needle"* ]]; then
    ok "$label"
  else
    bad "$label (unexpectedly contained '$needle')"
  fi
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Helper: build a realistic J714s v272-28 fixture with Dell WD19 on port2.
make_j714s_fixture() {
  local dir=$1
  mkdir -p \
    "$dir/dt/soc@200000000/spmi@28a188000/usb-pd@8" \
    "$dir/dt/soc@200000000/spmi@28a188000/usb-pd@a/connector" \
    "$dir/dt/soc@200000000/spmi@28a188000/usb-pd@c/connector" \
    "$dir/dt/soc/spmi@28a1a8000/usb-pd@c/connector" \
    "$dir/dt/firmware/atc0-handoff" \
    "$dir/dt/soc@200000000/acio@2a1ac0000" \
    "$dir/dt/soc@200000000/acio@2a9ac0000" \
    "$dir/dt/soc@200000000/acio@381ac0000" \
    "$dir/dt/soc@200000000/acio@389ac0000" \
    "$dir/sys/power" \
    "$dir/sys/class/typec/port0/device" \
    "$dir/sys/class/typec/port1/device" \
    "$dir/sys/class/typec/port2/device" \
    "$dir/sys/class/typec/port2-partner/identity" \
    "$dir/sys/class/typec/port2-partner/port2-partner.0" \
    "$dir/sys/bus/platform/drivers/thunderbolt-apple-acio" \
    "$dir/sys/bus/thunderbolt/devices" \
    "$dir/sys/bus/usb/devices/usb1" \
    "$dir/sys/bus/usb/devices/2-1" \
    "$dir/sys/bus/usb/devices/2-1.2" \
    "$dir/sys/bus/usb/devices/2-1.3" \
    "$dir/sys/bus/usb/devices/2-1.4" \
    "$dir/sys/class/drm/card2-DP-1" \
    "$dir/sys/class/drm/card2-DP-2" \
    "$dir/sys/class/drm/card2-HDMI-A-1" \
    "$dir/fw"

  printf 'apple,j714s\0apple,t6050\0apple,arm-platform\0' >"$dir/dt/compatible"
  printf 'okay\0' >"$dir/dt/soc@200000000/spmi@28a188000/usb-pd@8/status"
  : >"$dir/dt/soc@200000000/spmi@28a188000/usb-pd@8/apple,no-liquid-detection"
  printf 'okay\0' >"$dir/dt/soc@200000000/spmi@28a188000/usb-pd@a/status"
  printf 'USB-C Left-front\0' >"$dir/dt/soc@200000000/spmi@28a188000/usb-pd@a/connector/label"
  printf 'disabled\0' >"$dir/dt/soc@200000000/spmi@28a188000/usb-pd@c/status"
  printf 'USB-C Left-back\0' >"$dir/dt/soc@200000000/spmi@28a188000/usb-pd@c/connector/label"
  printf 'okay\0' >"$dir/dt/soc/spmi@28a1a8000/usb-pd@c/status"
  printf 'USB-C Right\0' >"$dir/dt/soc/spmi@28a1a8000/usb-pd@c/connector/label"

  printf 'disabled\0' >"$dir/dt/soc@200000000/acio@2a1ac0000/status"
  printf 'okay\0' >"$dir/dt/soc@200000000/acio@2a9ac0000/status"
  printf 'okay\0' >"$dir/dt/soc@200000000/acio@381ac0000/status"
  printf 'disabled\0' >"$dir/dt/soc@200000000/acio@389ac0000/status"

  echo '[s2idle] deep' >"$dir/sys/power/mem_sleep"

  ln -s "$dir/dt/soc@200000000/spmi@28a188000/usb-pd@8" "$dir/sys/class/typec/port0/device/of_node"
  echo '[sink]' >"$dir/sys/class/typec/port0/power_role"
  echo '[device]' >"$dir/sys/class/typec/port0/data_role"

  ln -s "$dir/dt/soc@200000000/spmi@28a188000/usb-pd@a" "$dir/sys/class/typec/port1/device/of_node"
  echo 'source [sink]' >"$dir/sys/class/typec/port1/power_role"
  echo 'host [device]' >"$dir/sys/class/typec/port1/data_role"

  ln -s "$dir/dt/soc/spmi@28a1a8000/usb-pd@c" "$dir/sys/class/typec/port2/device/of_node"
  echo 'source [sink]' >"$dir/sys/class/typec/port2/power_role"
  echo '[host] device' >"$dir/sys/class/typec/port2/data_role"

  echo '0x4c00413c' >"$dir/sys/class/typec/port2-partner/identity/id_header"
  echo '0xb0700712' >"$dir/sys/class/typec/port2-partner/identity/product"
  echo 'usb2 [usb3]' >"$dir/sys/class/typec/port2-partner/usb_mode"
  echo 'ff01' >"$dir/sys/class/typec/port2-partner/port2-partner.0/svid"

  : >"$dir/sys/bus/platform/drivers/thunderbolt-apple-acio/2a9ac0000.acio"
  : >"$dir/sys/bus/platform/drivers/thunderbolt-apple-acio/381ac0000.acio"

  # USB devices with sensitive sentinel fields that must never leak.
  echo '0bda' >"$dir/sys/bus/usb/devices/2-1/idVendor"
  echo '0487' >"$dir/sys/bus/usb/devices/2-1/idProduct"
  echo 'SECRET-SERIAL-999' >"$dir/sys/bus/usb/devices/2-1/serial"
  echo 'SECRET-PROD-NAME' >"$dir/sys/bus/usb/devices/2-1/product"
  echo 'SECRET-MFG-NAME' >"$dir/sys/bus/usb/devices/2-1/manufacturer"

  echo '413c' >"$dir/sys/bus/usb/devices/2-1.2/idVendor"
  echo 'b06e' >"$dir/sys/bus/usb/devices/2-1.2/idProduct"
  echo '413c' >"$dir/sys/bus/usb/devices/2-1.3/idVendor"
  echo 'b06f' >"$dir/sys/bus/usb/devices/2-1.3/idProduct"
  echo '0bda' >"$dir/sys/bus/usb/devices/2-1.4/idVendor"
  echo '8153' >"$dir/sys/bus/usb/devices/2-1.4/idProduct"
  echo 'SECRET-MAC-AA:BB:CC:DD:EE:FF' >"$dir/sys/bus/usb/devices/2-1.4/serial"

  echo 'connected' >"$dir/sys/class/drm/card2-DP-1/status"
  echo 'enabled' >"$dir/sys/class/drm/card2-DP-1/enabled"
  printf '3840x2160\n2560x1440\n' >"$dir/sys/class/drm/card2-DP-1/modes"
  echo 'SECRET-EDID-BLOB' >"$dir/sys/class/drm/card2-DP-1/edid"

  echo 'disconnected' >"$dir/sys/class/drm/card2-DP-2/status"
  echo 'disabled' >"$dir/sys/class/drm/card2-DP-2/enabled"
  : >"$dir/sys/class/drm/card2-DP-2/modes"

  echo 'disconnected' >"$dir/sys/class/drm/card2-HDMI-A-1/status"
  echo 'disabled' >"$dir/sys/class/drm/card2-HDMI-A-1/enabled"
  : >"$dir/sys/class/drm/card2-HDMI-A-1/modes"

  # Fake v272-28 appledrm.ko (has dcp_dptx_disconnect_oob, lacks dcp_typec_probe_dropped).
  printf '\x7fELF...dcp_dptx_disconnect_oob...\0' >"$dir/appledrm-v272.ko"
  # Fake main appledrm.ko (carries dcp_typec_probe_dropped).
  printf '\x7fELF...dcp_dptx_disconnect_oob...dcp_typec_probe_dropped...\0' >"$dir/appledrm-main.ko"

  # Fake m1n1.bin carrying aura#574 and route-writer.
  printf 'M1N1...FDT: T6050 ATC0 kept for the debug link: no tunables...%%s/typec-routes/%%s...port-type...\0' >"$dir/m1n1.bin"

  # Fake journal containing sensitive lines alongside known signatures.
  cat >"$dir/journal.log" <<'JEOF'
Dec 11 11:14:50 host kernel: apple-dcp 2b2e00000.dcp: /soc@200000000/dcp@2b2e00000/typec-routes/route@2: its DP PHY is disabled, route skipped
Dec 11 11:14:50 host kernel: apple-dcp 392e00000.dcp: /soc/dcp@392e00000/typec-routes/route@2: its DP PHY is disabled, route skipped
Dec 11 11:14:50 host kernel: apple-dcp 302e00000.dcp: /soc/dcp@302e00000/typec-routes/route@2: its DP PHY is disabled, route skipped
Dec 11 11:14:54 host kernel: apple-dcp 2b2e00000.dcp: allocated Type-C DPTX PHY 2
Dec 11 11:14:54 host kernel: apple-dcp 2b2e00000.dcp: RTKit: syslog message: eoInterfaceIOAV.cpp:910: plug_gated: display HPD asserted.
Dec 11 11:14:55 host kernel: r8152 2-1.4:1.0: Direct firmware load for rtl_nic/rtl8153b-2.fw failed with error -2
Dec 11 11:14:55 host kernel: wlan0: associated SECRET-SSID-HOME 198.51.100.42 SECRET-MAC-AA:BB:CC:DD:EE:FF
JEOF
}

echo "=== Test 1: J714s v272-28 baseline with Dell WD19 attached (privacy + warnings) ==="
f1="$tmp/t1"
make_j714s_fixture "$f1"
rc=0
out=$(bash "$script" \
  --dt-dir "$f1/dt" \
  --sys-dir "$f1/sys" \
  --module-file "$f1/appledrm-v272.ko" \
  --fw-dir "$f1/fw" \
  --m1n1-file "$f1/m1n1.bin" \
  --journal-file "$f1/journal.log" \
  --uname-r "7.3.0-17.v272-28-ARCH" 2>&1) || rc=$?
assert_eq "baseline exit 0" "0" "$rc"
assert_contains "board pass" "board: PASS - apple,j714s (apple,t6050), kernel 7.3.0-17.v272-28-ARCH, mem_sleep=s2idle" "$out"
assert_contains "typec_ports warn" "typec_ports: WARN - 2 enabled USB-C; 1 MagSafe 3 power-only (port0); 1 disabled USB-C in DT (USB-C Left-back); /firmware/atc0-handoff active; m1n1 aura#574=yes; route-writer=yes" "$out"
assert_contains "Dell WD19 partner identified" "port2 (USB-C Right): partner 413c:b070 [Dell WD19/WD19S DP-alt]" "$out"
assert_contains "usb4_thunderbolt pass by design" "usb4_thunderbolt: PASS - 0 domains (attached partner is DP Alt Mode only" "$out"
assert_contains "external_displays pass with MST note" "external_displays: PASS - 2 USB-C DP connector(s); card2-DP-1=connected/enabled, 3840x2160 preferred; Dell MST hub 413c:b06f attached" "$out"
assert_contains "kernel_dock_fixes warn on v272-28" "kernel_dock_fixes: WARN - dcp_typec_probe_dropped absent" "$out"
assert_contains "s2idle note on missing fixes" "mem_sleep=s2idle amplifies missing #4264" "$out"
assert_contains "realtek_firmware warn" "realtek_firmware: WARN - rtl_nic/rtl8153b-2.fw missing" "$out"
assert_contains "journal_health warn on rtl8153b fw" "journal_health: WARN - source=file, route@2-skipped=3, dptx-null-logic-err=0, rtl8153b-fw-err=1, dptx-phy-alloc=1, hpd-asserted=1, afk-dptx-nomatch=0" "$out"
assert_contains "summary 0 fail 4 warn 3 pass" "SUMMARY: PASS (0 fail, 4 warn, 3 pass)" "$out"
assert_not_contains "no serial leak" "SECRET-SERIAL-999" "$out"
assert_not_contains "no product leak" "SECRET-PROD-NAME" "$out"
assert_not_contains "no mfg leak" "SECRET-MFG-NAME" "$out"
assert_not_contains "no EDID leak" "SECRET-EDID-BLOB" "$out"
assert_not_contains "no MAC leak" "SECRET-MAC-AA:BB:CC:DD:EE:FF" "$out"
assert_not_contains "no SSID leak" "SECRET-SSID-HOME" "$out"
assert_not_contains "no IP leak" "198.51.100.42" "$out"

echo "=== Test 2: Strict flags fail on v272-28 baseline ==="
rc=0
out=$(bash "$script" \
  --dt-dir "$f1/dt" \
  --sys-dir "$f1/sys" \
  --module-file "$f1/appledrm-v272.ko" \
  --fw-dir "$f1/fw" \
  --m1n1-file "$f1/m1n1.bin" \
  --journal-file "$f1/journal.log" \
  --uname-r "7.3.0-17.v272-28-ARCH" \
  --require-all-ports \
  --require-dock-fixes \
  --require-realtek-fw \
  --require-dock-display 2>&1) || rc=$?
assert_eq "strict flags exit 1" "1" "$rc"
assert_contains "typec_ports fails under --require-all-ports" "typec_ports: FAIL -" "$out"
assert_contains "kernel_dock_fixes fails under --require-dock-fixes" "kernel_dock_fixes: FAIL -" "$out"
assert_contains "realtek_firmware fails under --require-realtek-fw" "realtek_firmware: FAIL -" "$out"
assert_contains "external_displays still passes with active DP-1" "external_displays: PASS -" "$out"
assert_contains "summary 3 fail" "SUMMARY: FAIL (3 fail, 1 warn, 3 pass)" "$out"

echo "=== Test 3: Fully upgraded J714s (all 3 ports, main kernel, realtek fw, clean log) ==="
f3="$tmp/t3"
make_j714s_fixture "$f3"
printf 'okay\0' >"$f3/dt/soc@200000000/spmi@28a188000/usb-pd@c/status"
rmdir "$f3/dt/firmware/atc0-handoff"
mkdir -p "$f3/sys/class/typec/port3/device"
ln -s "$f3/dt/soc@200000000/spmi@28a188000/usb-pd@c" "$f3/sys/class/typec/port3/device/of_node"
echo 'source [sink]' >"$f3/sys/class/typec/port3/power_role"
echo 'host [device]' >"$f3/sys/class/typec/port3/data_role"
mkdir -p "$f3/fw/rtl_nic"
: >"$f3/fw/rtl_nic/rtl8153b-2.fw.zst"
cat >"$f3/journal-clean.log" <<'JEOF'
Dec 11 12:00:01 host kernel: apple-dcp 2b2e00000.dcp: allocated Type-C DPTX PHY 2
Dec 11 12:00:01 host kernel: apple-dcp 2b2e00000.dcp: RTKit: syslog message: eoInterfaceIOAV.cpp:910: plug_gated: display HPD asserted.
JEOF
rc=0
out=$(bash "$script" \
  --dt-dir "$f3/dt" \
  --sys-dir "$f3/sys" \
  --module-file "$f3/appledrm-main.ko" \
  --fw-dir "$f3/fw" \
  --m1n1-file "$f3/m1n1.bin" \
  --journal-file "$f3/journal-clean.log" \
  --uname-r "7.3.0-main-ARCH" \
  --require-all-ports \
  --require-dock-fixes \
  --require-realtek-fw \
  --require-dock-display 2>&1) || rc=$?
assert_eq "upgraded strict exit 0" "0" "$rc"
assert_contains "all 7 pass" "SUMMARY: PASS (0 fail, 0 warn, 7 pass)" "$out"
assert_contains "3 enabled USB-C" "typec_ports: PASS - 3 enabled USB-C; 1 MagSafe 3 power-only (port0)" "$out"
assert_contains "realtek .fw.zst detected" "realtek_firmware: PASS - rtl8153b-2.fw.zst present" "$out"

echo "=== Test 4: Compressed module formats (.gz, .xz, .zst) and corrupt archive ==="
gzip -c "$f3/appledrm-main.ko" >"$f3/appledrm-main.ko.gz"
rc=0
out=$(bash "$script" --dt-dir "$f3/dt" --sys-dir "$f3/sys" --module-file "$f3/appledrm-main.ko.gz" \
  --fw-dir "$f3/fw" --m1n1-file "$f3/m1n1.bin" --journal-file "$f3/journal-clean.log" --require-dock-fixes 2>&1) || rc=$?
assert_eq "gzip module passes" "0" "$rc"
assert_contains "gzip module marker" "kernel_dock_fixes: PASS - dcp_typec_probe_dropped present in appledrm-main.ko.gz" "$out"

if command -v xz >/dev/null 2>&1; then
  xz -c "$f3/appledrm-main.ko" >"$f3/appledrm-main.ko.xz"
  rc=0
  out=$(bash "$script" --dt-dir "$f3/dt" --sys-dir "$f3/sys" --module-file "$f3/appledrm-main.ko.xz" \
    --fw-dir "$f3/fw" --m1n1-file "$f3/m1n1.bin" --journal-file "$f3/journal-clean.log" --require-dock-fixes 2>&1) || rc=$?
  assert_eq "xz module passes" "0" "$rc"
fi

if command -v zstd >/dev/null 2>&1; then
  zstd -q -c "$f3/appledrm-main.ko" >"$f3/appledrm-main.ko.zst"
  rc=0
  out=$(bash "$script" --dt-dir "$f3/dt" --sys-dir "$f3/sys" --module-file "$f3/appledrm-main.ko.zst" \
    --fw-dir "$f3/fw" --m1n1-file "$f3/m1n1.bin" --journal-file "$f3/journal-clean.log" --require-dock-fixes 2>&1) || rc=$?
  assert_eq "zst module passes" "0" "$rc"
fi

printf 'not-a-valid-gzip-stream' >"$f3/corrupt.ko.gz"
rc=0
out=$(bash "$script" --dt-dir "$f3/dt" --sys-dir "$f3/sys" --module-file "$f3/corrupt.ko.gz" \
  --fw-dir "$f3/fw" --m1n1-file "$f3/m1n1.bin" --journal-file "$f3/journal-clean.log" --require-dock-fixes 2>&1) || rc=$?
assert_eq "corrupt gzip fails under --require-dock-fixes" "1" "$rc"
assert_contains "corrupt gzip reported" "kernel_dock_fixes: FAIL - failed to decompress corrupt.ko.gz" "$out"

echo "=== Test 5: Dark-screen / no-HPD dock attach and unlit connected display ==="
f5="$tmp/t5"
make_j714s_fixture "$f5"
echo 'disconnected' >"$f5/sys/class/drm/card2-DP-1/status"
echo 'disabled' >"$f5/sys/class/drm/card2-DP-1/enabled"
cat >"$f5/journal-dark.log" <<'JEOF'
Dec 11 07:58:01 host kernel: apple-dcp 2b2e00000.dcp: allocated Type-C DPTX PHY 2
Dec 11 08:10:05 host kernel: apple-dcp 2b2e00000.dcp: RTKit: syslog message: DPTXController.cpp:4728: logic error: called with device == NULL
JEOF
rc=0
out=$(bash "$script" --dt-dir "$f5/dt" --sys-dir "$f5/sys" --module-file "$f5/appledrm-v272.ko" \
  --fw-dir "$f5/fw" --m1n1-file "$f5/m1n1.bin" --journal-file "$f5/journal-dark.log" 2>&1) || rc=$?
assert_eq "DP-alt with 0 connected warns by default" "0" "$rc"
assert_contains "dark-screen warning on external_displays" "external_displays: WARN - DP Alt Mode partner attached but 0 USB-C DRM displays connected" "$out"
assert_contains "dark-screen signature in journal" "dptx-null-logic-err=1" "$out"
assert_contains "dark-screen alloc without HPD" "allocated DPTX PHY with 0 HPD assertions (dark-screen signature)" "$out"

rc=0
out=$(bash "$script" --dt-dir "$f5/dt" --sys-dir "$f5/sys" --module-file "$f5/appledrm-v272.ko" \
  --fw-dir "$f5/fw" --m1n1-file "$f5/m1n1.bin" --journal-file "$f5/journal-dark.log" --require-dock-display 2>&1) || rc=$?
assert_eq "DP-alt with 0 connected fails under --require-dock-display" "1" "$rc"
assert_contains "external_displays FAIL" "external_displays: FAIL -" "$out"

# Connected but disabled always fails
echo 'connected' >"$f5/sys/class/drm/card2-DP-1/status"
echo 'disabled' >"$f5/sys/class/drm/card2-DP-1/enabled"
rc=0
out=$(bash "$script" --dt-dir "$f5/dt" --sys-dir "$f5/sys" --module-file "$f5/appledrm-v272.ko" \
  --fw-dir "$f5/fw" --m1n1-file "$f5/m1n1.bin" --journal-file "$f5/journal-dark.log" 2>&1) || rc=$?
assert_eq "connected-but-disabled display always fails" "1" "$rc"
assert_contains "unlit display reported" "external_displays: FAIL - connected USB-C display not enabled" "$out"

echo "=== Test 6: Thunderbolt/USB4 partner with 0 domains fails; with domain passes ==="
f6="$tmp/t6"
make_j714s_fixture "$f6"
mkdir -p "$f6/sys/class/typec/port2-partner/port2-partner.1"
echo '8087' >"$f6/sys/class/typec/port2-partner/port2-partner.1/svid"
rc=0
out=$(bash "$script" --dt-dir "$f6/dt" --sys-dir "$f6/sys" --module-file "$f6/appledrm-v272.ko" \
  --fw-dir "$f6/fw" --m1n1-file "$f6/m1n1.bin" --journal-file "$f6/journal.log" 2>&1) || rc=$?
assert_eq "TB partner with 0 domains fails" "1" "$rc"
assert_contains "TB failure detail" "usb4_thunderbolt: FAIL - Thunderbolt/USB4 partner attached on port2 but 0 domains registered" "$out"

mkdir -p "$f6/sys/bus/thunderbolt/devices/domain0" "$f6/sys/bus/thunderbolt/devices/0-1"
echo 'DEVTYPE=thunderbolt_domain' >"$f6/sys/bus/thunderbolt/devices/domain0/uevent"
echo 'DEVTYPE=thunderbolt_device' >"$f6/sys/bus/thunderbolt/devices/0-1/uevent"
echo 'SECRET-TB-UUID' >"$f6/sys/bus/thunderbolt/devices/0-1/unique_id"
rc=0
out=$(bash "$script" --dt-dir "$f6/dt" --sys-dir "$f6/sys" --module-file "$f6/appledrm-v272.ko" \
  --fw-dir "$f6/fw" --m1n1-file "$f6/m1n1.bin" --journal-file "$f6/journal.log" 2>&1) || rc=$?
assert_eq "TB partner with domain0 passes" "0" "$rc"
assert_contains "TB pass detail" "usb4_thunderbolt: PASS - 1 Thunderbolt/USB4 domain(s), 1 linked device(s)" "$out"
assert_not_contains "no TB unique_id leak" "SECRET-TB-UUID" "$out"

rm -rf "$f6/sys/bus/thunderbolt/devices"
rc=0
out=$(bash "$script" --dt-dir "$f6/dt" --sys-dir "$f6/sys" --module-file "$f6/appledrm-v272.ko" \
  --fw-dir "$f6/fw" --m1n1-file "$f6/m1n1.bin" --journal-file "$f6/journal.log" 2>&1) || rc=$?
assert_eq "missing TB bus fails" "1" "$rc"
assert_contains "missing TB bus detail" "usb4_thunderbolt: FAIL - no /sys/bus/thunderbolt/devices bus" "$out"

echo "=== Test 7: CLI usage and unreadable explicit paths exit 2 ==="
for args in \
  "--bogus" \
  "--dt-dir" \
  "--dt-dir $tmp/nope" \
  "--sys-dir $tmp/nope" \
  "--module-file $tmp/nope" \
  "--fw-dir $tmp/nope" \
  "--m1n1-file $tmp/nope" \
  "--journal-file $tmp/nope"; do
  rc=0
  # shellcheck disable=SC2086
  bash "$script" $args >/dev/null 2>&1 || rc=$?
  assert_eq "bad args ($args) exit 2" "2" "$rc"
done

echo ""
echo "Total: $pass passed, $fail failed"
((fail == 0))
