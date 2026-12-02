#!/bin/bash
# Host unit tests for tools/mtp-trackpad-check.sh and
# patches/linux-t6041-j616c-mtp-touch-states.patch (OMS-70).
# Runs as a normal user on any Linux:
#   bash tools/tests/mtp-trackpad-check-test.sh
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd -- "$here/../.." && pwd)
checker=$repo/tools/mtp-trackpad-check.sh
patch=$repo/patches/linux-t6041-j616c-mtp-touch-states.patch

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

expect_output_absent() {
  local name=$1 forbidden=$2
  if grep -qF -- "$forbidden" "$tmp/out" || grep -qF -- "$forbidden" "$tmp/err"; then
    fail "$name (forbidden secret '$forbidden' leaked into output)"
  else
    pass "$name"
  fi
}

# --- Fixtures ---

# 1. Healthy J616c /proc/bus/input/devices (with fake serial in U: Uniq=).
cat >"$tmp/dev-healthy" <<'EOF'
I: Bus=0019 Vendor=05ac Product=035a Version=0510
N: Name="Apple MTP multi-touch Force Click"
P: Phys=514b28000.input.1 (multi-touch)
S: Sysfs=/devices/platform/514b14000.fifo/514b28000.input/0019:05AC:035A.0002/input/input3
U: Uniq=SN-REDACTED-UNITTEST-001
H: Handlers=event2
B: PROP=0
B: EV=3
B: KEY=4000000000 0 0 0 0 0

I: Bus=0019 Vendor=05ac Product=035a Version=0510
N: Name="Apple MTP multi-touch"
P: Phys=514b28000.input.1 (multi-touch)
S: Sysfs=/devices/platform/514b14000.fifo/514b28000.input/0019:05AC:035A.0002/input/input2
U: Uniq=SN-REDACTED-UNITTEST-001
H: Handlers=mouse0 event3
B: PROP=85
B: EV=20000b
B: KEY=e520 10000 0 0 0 0
B: ABS=6ff800001000003
B: FF=8000 0

I: Bus=0019 Vendor=05ac Product=035a Version=0510
N: Name="Apple MTP keyboard"
P: Phys=514b28000.input.2 (keyboard)
S: Sysfs=/devices/platform/514b14000.fifo/514b28000.input/0019:05AC:035A.0003/input/input4
U: Uniq=SN-REDACTED-UNITTEST-001
H: Handlers=sysrq kbd leds event4
B: PROP=0
B: EV=120013
EOF

# 2. 3.1-style hyphenated Phys and 32-bit two-word ABS mask.
cat >"$tmp/dev-31-32bit" <<'EOF'
I: Bus=0019 Vendor=05ac Product=035a Version=0510
N: Name="Apple MTP multi-touch"
P: Phys=514b28000.input-1 (multi-touch)
U: Uniq=
H: Handlers=mouse0 event3
B: PROP=85
B: EV=20000b
B: ABS=6ff8000 1000003
EOF

# 3. Missing main MTP touchpad (only Force Click and keyboard).
cat >"$tmp/dev-missing-tp" <<'EOF'
I: Bus=0019 Vendor=05ac Product=035a Version=0510
N: Name="Apple MTP multi-touch Force Click"
P: Phys=514b28000.input.1 (multi-touch)
U: Uniq=
H: Handlers=event2
B: PROP=0
B: EV=3

I: Bus=0019 Vendor=05ac Product=035a Version=0510
N: Name="Apple MTP keyboard"
P: Phys=514b28000.input.2 (keyboard)
U: Uniq=
H: Handlers=kbd event4
B: PROP=0
B: EV=120013
EOF

# 4. Misclassified touchscreen (INPUT_PROP_DIRECT = bit 1 set -> PROP=87).
cat >"$tmp/dev-direct" <<'EOF'
I: Bus=0019 Vendor=05ac Product=035a Version=0510
N: Name="Apple MTP multi-touch"
P: Phys=514b28000.input.1 (multi-touch)
H: Handlers=event3
B: PROP=87
B: EV=20000b
B: ABS=6ff800001000003
EOF

# 5. Missing BUTTONPAD prop (PROP=1).
cat >"$tmp/dev-no-buttonpad" <<'EOF'
I: Bus=0019 Vendor=05ac Product=035a Version=0510
N: Name="Apple MTP multi-touch"
P: Phys=514b28000.input.1 (multi-touch)
H: Handlers=event3
B: PROP=1
B: EV=20000b
B: ABS=6ff800001000003
EOF

# 6. Missing ABS_MT_* axes (ABS=3 -> only ABS_X/ABS_Y).
cat >"$tmp/dev-no-mt-axes" <<'EOF'
I: Bus=0019 Vendor=05ac Product=035a Version=0510
N: Name="Apple MTP multi-touch"
P: Phys=514b28000.input.1 (multi-touch)
H: Handlers=event3
B: PROP=85
B: EV=20000b
B: ABS=3
EOF

# Sysfs mock directories.
mkdir -p "$tmp/sysfs-ok/event3/device"
printf 'Apple MTP multi-touch\n' >"$tmp/sysfs-ok/event3/device/name"
printf 'SN-REDACTED-UNITTEST-002\n' >"$tmp/sysfs-ok/event3/device/uniq"

mkdir -p "$tmp/sysfs-mismatch/event3/device"
printf 'Wrong Device Name\n' >"$tmp/sysfs-mismatch/event3/device/name"

mkdir -p "$tmp/sysfs-empty"

# Udev mock files.
cat >"$tmp/udev-ok" <<'EOF'
P: /devices/platform/514b14000.fifo/514b28000.input/0019:05AC:035A.0002/input/input2/event3
E: ID_INPUT=1
E: ID_INPUT_TOUCHPAD=1
E: ID_INPUT_WIDTH_MM=157
E: ID_INPUT_HEIGHT_MM=96
E: ID_BUS=platform
E: ID_INPUT_TOUCHPAD_INTEGRATION=internal
E: ID_SERIAL=SN-REDACTED-UNITTEST-003
E: ID_SERIAL_SHORT=SN-REDACTED-UNITTEST-003
EOF

cat >"$tmp/udev-not-touchpad" <<'EOF'
E: ID_INPUT=1
E: ID_INPUT_MOUSE=1
E: ID_BUS=platform
EOF

# Device-tree multi-touch mock directories.
mkdir -p "$tmp/dt-with-states"
: >"$tmp/dt-with-states/apple,touch-states"
: >"$tmp/dt-with-states/apple,palm-classes"
: >"$tmp/dt-with-states/apple,palm-class-tool-major"
: >"$tmp/dt-with-states/apple,palm-tool-major"
printf 'apple/tpmtfw-j616c.bin\0' >"$tmp/dt-with-states/firmware-name"

mkdir -p "$tmp/dt-without-states"
: >"$tmp/dt-without-states/apple,palm-classes"
: >"$tmp/dt-without-states/apple,palm-class-tool-major"
: >"$tmp/dt-without-states/apple,palm-tool-major"
printf 'apple/tpmtfw-j616c.bin\0' >"$tmp/dt-without-states/firmware-name"

# libinput quirks mock directories.
mkdir -p "$tmp/quirks-ok"
cat >"$tmp/quirks-ok/50-system-apple.quirks" <<'EOF'
[Apple Touchpads USB]
MatchVendor=0x05AC
MatchBus=usb
MatchUdevType=touchpad
ModelAppleTouchpad=1
AttrSizeHint=104x75

[Apple Laptop Touchpad (SPI)]
MatchUdevType=touchpad
MatchBus=spi
MatchVendor=0x05AC
ModelAppleTouchpad=1

[Apple Laptop Touchpad (MTP)]
MatchUdevType=touchpad
MatchName=Apple*MTP*
MatchVendor=0x05AC
ModelAppleTouchpad=1
AttrSizeHint=104x75
AttrTouchSizeRange=150:130
AttrPalmSizeThreshold=1600

[Apple Laptop Keyboard (MTP)]
MatchUdevType=keyboard
MatchName=Apple*MTP*
MatchVendor=0x05AC
AttrKeyboardIntegration=internal
EOF

mkdir -p "$tmp/quirks-extra"
cat >"$tmp/quirks-extra/local-overrides.quirks" <<'EOF'
[Local J616c Override]
MatchUdevType=touchpad
MatchName=Apple*MTP*
MatchVendor=0x05AC
AttrTouchSizeRange=40:20
EOF

mkdir -p "$tmp/quirks-nomatch"
cat >"$tmp/quirks-nomatch/50-system-apple.quirks" <<'EOF'
[Apple Touchpads USB]
MatchVendor=0x05AC
MatchBus=usb
MatchUdevType=touchpad
ModelAppleTouchpad=1
EOF

mkdir -p "$tmp/quirks-no-model"
cat >"$tmp/quirks-no-model/50-system-apple.quirks" <<'EOF'
[Apple Laptop Touchpad (MTP)]
MatchUdevType=touchpad
MatchName=Apple*MTP*
MatchVendor=0x05AC
AttrTouchSizeRange=150:130
EOF

mkdir -p "$tmp/quirks-empty"

# Log fixtures.
cat >"$tmp/log-clean" <<'EOF'
Dec 02 21:21:14 archlinux kernel: rtkit-helper 514600000.mtp: RTKit: syslog message: main.c:199: Version: AppleMTPFirmwareMac-6310.85.7~38
Dec 02 21:21:15 archlinux kernel: magicmouse 0019:05AC:035A.0002: initialised MTP haptics
Dec 02 21:21:15 archlinux kernel: magicmouse 0019:05AC:035A.0002: input,hidraw1: HOST HID v5.10 Mouse [Apple MTP multi-touch] on 514b28000.input.1 (multi-touch)
Dec 02 21:21:15 archlinux kernel: dockchannel-hid 514b28000.input: Interface multi-touch is now ready
DEBUG from aquamarine ]: [libinput] event3  - using size-based touch detection (150:130)
DEBUG from aquamarine ]: [libinput] event3  - Apple MTP multi-touch: device is a touchpad
EOF

cat >"$tmp/log-j616c-jumps" <<'EOF'
Dec 02 21:21:14 archlinux kernel: rtkit-helper 514600000.mtp: RTKit: syslog message: main.c:199: Version: AppleMTPFirmwareMac-6310.85.7~38
Dec 02 21:21:15 archlinux kernel: magicmouse 0019:05AC:035A.0002: initialised MTP haptics
Dec 02 21:21:15 archlinux kernel: magicmouse 0019:05AC:035A.0002: input,hidraw1: HOST HID v5.10 Mouse [Apple MTP multi-touch] on 514b28000.input.1 (multi-touch)
Dec 02 21:21:15 archlinux kernel: dockchannel-hid 514b28000.input: Interface multi-touch is now ready
Dec 02 22:15:22 host kernel: rtkit-helper 514600000.mtp: RTKit: syslog message: z2spi_host.c:1174: z2_sts_err|rid:0xF3|(0x0) != Z2_SPI_STATUS_CMD
DEBUG from aquamarine ]: [libinput] event3  - using size-based touch detection (150:130)
DEBUG from aquamarine ]: [libinput] event3  - palm: touch 0 (TOUCH_HOVERING), palm detected (tool-palm)
DEBUG from aquamarine ]: [libinput] event3  - palm: touch 1 (TOUCH_END), palm detected (tool-palm)
ERR from aquamarine ]: [libinput] event3  - Apple MTP multi-touch: kernel bug: Touch jump detected and discarded.
ERR from aquamarine ]: [libinput] event3  - Apple MTP multi-touch: kernel bug: Touch jump detected and discarded.
ERR from aquamarine ]: [libinput] event3  - Apple MTP multi-touch: kernel bug: Touch jump detected and discarded.
ERR from aquamarine ]: [libinput] event3  - Apple MTP multi-touch: kernel bug: Touch jump detected and discarded.
ERR from aquamarine ]: [libinput] event3  - Apple MTP multi-touch: kernel bug: Touch jump detected and discarded.
ERR from aquamarine ]: [libinput] event3  - Apple MTP multi-touch: WARNING: log rate limit exceeded (5 msgs per 24h). Discarding future messages.
ERR from aquamarine ]: [libinput] event3  - Apple MTP multi-touch: client bug: event processing lagging behind by 27ms, your system is too slow
EOF

cat >"$tmp/log-dchid-errs" <<'EOF'
Dec 02 21:21:15 archlinux kernel: dockchannel-hid 514b28000.input: Checksum mismatch (iface 1): 0xdeadbeef != 0xffffffff
Dec 02 21:21:15 archlinux kernel: dockchannel-hid 514b28000.input: Receive ring failed: -71
Dec 02 21:21:15 archlinux kernel: dockchannel-hid 514b28000.input: output report 0xd9 to iface  1 (multi-touch) timed out
Dec 02 21:21:15 archlinux kernel: dockchannel-hid 514b28000.input: Received ACK with bad seq (expected 3, got 2)
EOF

cat >"$tmp/log-mm-errs" <<'EOF'
Dec 02 21:21:15 archlinux kernel: magicmouse 0019:05AC:035A.0002: invalid touchpad dimensions
Dec 02 21:21:15 archlinux kernel: magicmouse 0019:05AC:035A.0002: unexpected number of touches (19) for report
Dec 02 21:21:15 archlinux kernel: magicmouse 0019:05AC:035A.0002: cannot switch haptic mode 1 (-110)
EOF

cat >"$tmp/comp-jump" <<'EOF'
ERR from aquamarine ]: [libinput] event3  - Apple MTP multi-touch: kernel bug: Touch jump detected and discarded.
EOF

# Large log (>300 KiB) for SIGPIPE testing.
{
  cat "$tmp/log-clean"
  for ((i = 0; i < 4500; i++)); do
    printf 'DEBUG from aquamarine ]: [libinput] event3 - padding line %04d for large-log sigpipe test 0123456789abcdef\n' "$i"
  done
} >"$tmp/log-large-clean"

{
  cat "$tmp/log-large-clean"
  printf 'ERR from aquamarine ]: [libinput] event3  - Apple MTP multi-touch: kernel bug: Touch jump detected and discarded.\n'
} >"$tmp/log-large-jump"

# --- Test cases ---

# 1. Clean patched J616c fixture (all checks enabled + redaction check).
expect_rc "clean patched J616c fixture exits 0" 0 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --sysfs-input "$tmp/sysfs-ok" \
    --udev-info "$tmp/udev-ok" \
    --dt-node "$tmp/dt-with-states" \
    --require-touch-states \
    --log "$tmp/log-clean" \
    --quirks-dir "$tmp/quirks-ok"
expect_stdout_contains "clean reports device present" "mtp_device_present: yes"
expect_stdout_contains "clean reports device identity" 'mtp_device: name="Apple MTP multi-touch" bus=0x0019 vendor=0x05ac product=0x035a version=0x0510 event=event3'
expect_stdout_contains "clean reports props" "mtp_props: pointer=1 buttonpad=1 pressurepad=1 direct=0 ev_key=1 ev_abs=1 ev_ff=1"
expect_stdout_contains "clean reports MT axes" "mtp_mt_axes: slot=1 pos_x=1 pos_y=1 tracking_id=1 touch_major=1 pressure=1 tool_type=1"
expect_stdout_contains "clean reports companions" "mtp_companions: force_click=1 keyboard=1"
expect_stdout_contains "clean reports sysfs match" "mtp_sysfs_check: status=checked match=yes"
expect_stdout_contains "clean reports udev geometry 157x96" "mtp_udev_geometry: status=file touchpad=1 width_mm=157 height_mm=96 integration=internal bus=platform"
expect_stdout_contains "clean reports dt touch_states=present" "mtp_dt_node: status=present touch_states=present firmware_name=apple/tpmtfw-j616c.bin"
expect_stdout_contains "clean reports firmware & magicmouse bound" "mtp_firmware: version=AppleMTPFirmwareMac-6310.85.7~38 iface_ready=1 magicmouse_bound=1 haptics_init=1"
expect_stdout_contains "clean reports zero driver errors" "kernel_driver_errors: total=0 dockchannel_hid=0(none) magicmouse=0(none)"
expect_stdout_contains "clean reports zero touch jumps" "libinput_touch_jumps: total=0 mtp=0 max_allowed=0 rate_limited=no"
expect_stdout_contains "clean reports matched MTP quirk" 'libinput_quirks: status=checked matched=yes sections="Apple Laptop Touchpad (MTP)" ModelAppleTouchpad=1 AttrSizeHint=104x75 AttrTouchSizeRange=150:130 AttrPalmSizeThreshold=1600'
expect_output_absent "U: Uniq serial never leaks" "SN-REDACTED-UNITTEST-001"
expect_output_absent "sysfs uniq never leaks" "SN-REDACTED-UNITTEST-002"
expect_output_absent "udev ID_SERIAL never leaks" "SN-REDACTED-UNITTEST-003"

# 2. Unpatched J616c fixture (5 jumps + rate limit + z2_sts_err + absent touch-states).
expect_rc "unpatched J616c jumps fixture exits 1" 1 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --dt-node "$tmp/dt-without-states" \
    --log "$tmp/log-j616c-jumps" \
    --quirks-dir "$tmp/quirks-ok"
expect_stdout_contains "unpatched reports touch_states=absent" "touch_states=absent"
expect_stdout_contains "unpatched reports 5 jumps and rate_limited=yes" "libinput_touch_jumps: total=5 mtp=5 max_allowed=0 rate_limited=yes"
expect_stdout_contains "unpatched reports z2_sts_err=1" "mtp_fw_z2_sts_err: 1"
expect_stdout_contains "unpatched reports tool_palm=2 hovering=1 client_lag=1" "libinput_activity: tool_palm=2 hovering=1 client_lag=1 touch_size=150:130"
expect_stderr_contains "unpatched stderr mentions rate limit" "libinput log rate limit hit"

expect_rc "--require-touch-states flags absent apple,touch-states" 1 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --dt-node "$tmp/dt-without-states" \
    --require-touch-states \
    --log "$tmp/log-clean" \
    --quirks-dir "$tmp/quirks-ok"
expect_stderr_contains "missing touch-states stderr message" "lacks apple,touch-states"

expect_rc "--max-jumps 5 tolerates 5 jumps without --fail-on-fw-err" 0 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --dt-node "$tmp/dt-without-states" \
    --log "$tmp/log-j616c-jumps" \
    --quirks-dir "$tmp/quirks-ok" \
    --max-jumps 5

expect_rc "--fail-on-fw-err fails on z2_sts_err even with --max-jumps 5" 1 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --dt-node "$tmp/dt-without-states" \
    --log "$tmp/log-j616c-jumps" \
    --quirks-dir "$tmp/quirks-ok" \
    --max-jumps 5 \
    --fail-on-fw-err
expect_stderr_contains "z2_sts_err stderr reported" "MTP firmware z2_sts_err count=1"

# 3. Separate --log and --compositor-log combination.
expect_rc "separate --log (clean) + --compositor-log (jump) exits 1" 1 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --log "$tmp/log-clean" \
    --compositor-log "$tmp/comp-jump" \
    --quirks-dir "$tmp/quirks-ok"
expect_stdout_contains "combined logs count 1 jump" "libinput_touch_jumps: total=1 mtp=1 max_allowed=0 rate_limited=no"

# 4. Kernel dockchannel-hid and hid-magicmouse errors.
expect_rc "dockchannel-hid kernel errors exit 1" 1 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --log "$tmp/log-dchid-errs" \
    --quirks-dir "$tmp/quirks-ok"
expect_stdout_contains "dockchannel-hid counts all 4 errors" \
  "kernel_driver_errors: total=4 dockchannel_hid=4(checksum-mismatch(x1),ring-failed(x1),cmd-timeout(x1),ack-bad-seq(x1)) magicmouse=0(none)"

expect_rc "hid-magicmouse kernel errors exit 1" 1 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --log "$tmp/log-mm-errs" \
    --quirks-dir "$tmp/quirks-ok"
expect_stdout_contains "hid-magicmouse counts all 3 errors" \
  "kernel_driver_errors: total=3 dockchannel_hid=0(none) magicmouse=3(invalid-dimensions(x1),unexpected-touches(x1),haptic-failed(x1))"

# 5. Input device & capability edge cases.
expect_rc "3.1 hyphenated phys + 32-bit two-word ABS mask passes" 0 \
  bash "$checker" \
    --devices "$tmp/dev-31-32bit" \
    --log "$tmp/log-clean" \
    --quirks-dir "$tmp/quirks-ok"
expect_stdout_contains "32-bit ABS mask decodes MT axes" "mtp_mt_axes: slot=1 pos_x=1 pos_y=1 tracking_id=1 touch_major=1 pressure=1 tool_type=1"
expect_stdout_contains "3.1 phys preserved" 'phys="514b28000.input-1 (multi-touch)"'

expect_rc "missing main MTP touchpad (Force Click only) exits 1" 1 \
  bash "$checker" \
    --devices "$tmp/dev-missing-tp" \
    --log "$tmp/log-clean" \
    --quirks-dir "$tmp/quirks-ok"
expect_stdout_contains "missing device reported" "mtp_device_present: no"

expect_rc "INPUT_PROP_DIRECT touchscreen misclassification exits 1" 1 \
  bash "$checker" \
    --devices "$tmp/dev-direct" \
    --log "$tmp/log-clean" \
    --quirks-dir "$tmp/quirks-ok"
expect_stderr_contains "DIRECT error reported" "INPUT_PROP_DIRECT"

expect_rc "missing INPUT_PROP_BUTTONPAD exits 1" 1 \
  bash "$checker" \
    --devices "$tmp/dev-no-buttonpad" \
    --log "$tmp/log-clean" \
    --quirks-dir "$tmp/quirks-ok"
expect_stderr_contains "missing buttonpad reported" "INPUT_PROP_BUTTONPAD"

expect_rc "missing ABS_MT axes exits 1" 1 \
  bash "$checker" \
    --devices "$tmp/dev-no-mt-axes" \
    --log "$tmp/log-clean" \
    --quirks-dir "$tmp/quirks-ok"
expect_stderr_contains "missing MT axes reported" "missing required ABS_MT"

# 6. Sysfs and udev failure modes.
expect_rc "sysfs device name mismatch exits 1" 1 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --sysfs-input "$tmp/sysfs-mismatch" \
    --log "$tmp/log-clean" \
    --quirks-dir "$tmp/quirks-ok"
expect_stderr_contains "sysfs mismatch stderr" "sysfs event3 device name mismatch"

expect_rc "missing sysfs event directory exits 1" 1 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --sysfs-input "$tmp/sysfs-empty" \
    --log "$tmp/log-clean" \
    --quirks-dir "$tmp/quirks-ok"

expect_rc "udev missing ID_INPUT_TOUCHPAD=1 exits 1" 1 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --udev-info "$tmp/udev-not-touchpad" \
    --log "$tmp/log-clean" \
    --quirks-dir "$tmp/quirks-ok"
expect_stderr_contains "udev missing touchpad tag stderr" "ID_INPUT_TOUCHPAD=1"

# 7. libinput quirks edge cases & local overrides.
expect_rc "extra quirks override AttrTouchSizeRange cleanly" 0 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --log "$tmp/log-clean" \
    --quirks-dir "$tmp/quirks-ok" \
    --extra-quirks-dir "$tmp/quirks-extra"
expect_stdout_contains "override AttrTouchSizeRange applied" "AttrTouchSizeRange=40:20"
expect_stdout_contains "both quirk sections listed" 'sections="Apple Laptop Touchpad (MTP),Local J616c Override"'

expect_rc "no matching MTP quirk exits 1" 1 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --log "$tmp/log-clean" \
    --quirks-dir "$tmp/quirks-nomatch"
expect_stderr_contains "no matching quirk stderr" "no libinput quirk matched"

expect_rc "matching quirk without ModelAppleTouchpad=1 exits 1" 1 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --log "$tmp/log-clean" \
    --quirks-dir "$tmp/quirks-no-model"
expect_stderr_contains "missing ModelAppleTouchpad stderr" "ModelAppleTouchpad=1"

expect_rc "empty quirks directory exits 1" 1 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --log "$tmp/log-clean" \
    --quirks-dir "$tmp/quirks-empty"

expect_rc "--skip-quirks skips quirks cleanly" 0 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --log "$tmp/log-clean" \
    --skip-quirks
expect_stdout_contains "skipped quirks reported" "libinput_quirks: status=skipped"

# 8. Large log (>300 KiB) SIGPIPE regression tests.
expect_rc "large clean log (>300 KiB) exits 0 without SIGPIPE" 0 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --log "$tmp/log-large-clean" \
    --quirks-dir "$tmp/quirks-ok"

expect_rc "large jump log (>300 KiB) exits 1 without SIGPIPE" 1 \
  bash "$checker" \
    --devices "$tmp/dev-healthy" \
    --log "$tmp/log-large-jump" \
    --quirks-dir "$tmp/quirks-ok"
expect_stdout_contains "large jump log detects tail jump" "libinput_touch_jumps: total=1 mtp=1"

# 9. dmesg fallback when journalctl is unavailable.
mkdir -p "$tmp/stub-bin"
for cmd in awk cat find grep id stat tr; do
  if p=$(command -v "$cmd" 2>/dev/null); then
    ln -s "$p" "$tmp/stub-bin/$cmd"
  fi
done
cat >"$tmp/stub-bin/dmesg" <<EOF
#!/bin/sh
cat "$tmp/log-clean"
EOF
chmod +x "$tmp/stub-bin/dmesg"
bash_bin=$(command -v bash)
expect_rc "dmesg fallback without journalctl exits 0" 0 \
  env PATH="$tmp/stub-bin" "$bash_bin" "$checker" \
    --devices "$tmp/dev-healthy" \
    --skip-compositor-log \
    --quirks-dir "$tmp/quirks-ok"
expect_stdout_contains "dmesg fallback reports source=dmesg" "log_sources: dmesg"

# 10. Usage and argument error paths (exit 2).
expect_rc "unknown flag exits 2" 2 bash "$checker" --bogus
expect_rc "--devices missing arg exits 2" 2 bash "$checker" --devices
expect_rc "--log + --boot conflict exits 2" 2 bash "$checker" --log "$tmp/log-clean" --boot 0
expect_rc "--dt-node + --skip-dt conflict exits 2" 2 bash "$checker" --dt-node "$tmp/dt-with-states" --skip-dt
expect_rc "--require-touch-states + --skip-dt exits 2" 2 bash "$checker" --require-touch-states --skip-dt
expect_rc "--require-touch-states with --devices and no --dt-node exits 2" 2 \
  bash "$checker" --devices "$tmp/dev-healthy" --require-touch-states --log "$tmp/log-clean" --skip-quirks
expect_rc "non-numeric --max-jumps exits 2" 2 bash "$checker" --max-jumps abc
expect_rc "unreadable --devices exits 2" 2 bash "$checker" --devices "$tmp/nonexistent" --log "$tmp/log-clean" --skip-quirks
expect_rc "unreadable --log exits 2" 2 bash "$checker" --devices "$tmp/dev-healthy" --log "$tmp/nonexistent" --skip-quirks
expect_rc "unreadable --quirks-dir exits 2" 2 bash "$checker" --devices "$tmp/dev-healthy" --log "$tmp/log-clean" --quirks-dir "$tmp/no-such-dir"

# 11. Patch fixture integrity & git apply --check.
if [[ -f $patch ]]; then
  pass "linux-t6041-j616c-mtp-touch-states.patch exists"
  if grep -q '^Signed-off-by: Allan Clempe <allan\.clempe@gmail\.com>$' "$patch"; then
    pass "patch carries human Signed-off-by"
  else
    fail "patch missing expected Signed-off-by"
  fi
  if grep -q '^+		apple,touch-states;$' "$patch"; then
    pass "patch adds apple,touch-states; to t6041-j616c.dts"
  else
    fail "patch missing +apple,touch-states; hunk"
  fi

  # Verify git apply --check on a self-contained pre-patch fixture of t6041-j616c.dts.
  mkdir -p "$tmp/patch-base/arch/arm64/boot/dts/apple"
  cat >"$tmp/patch-base/arch/arm64/boot/dts/apple/t6041-j616c.dts" <<'EOF'
// SPDX-License-Identifier: GPL-2.0+ OR MIT
/*
 * Apple MacBook Pro (16-inch, M4 Max, 2024)
 *
 * target-type: J616c
 *
 * Copyright The Asahi Linux Contributors
 */

/dts-v1/;

#include "t6041.dtsi"
#include "t6041-j614-j616-j575-scaler.dtsi"
#include "t6041-j614c-j616c.dtsi"

/ {
	compatible = "apple,j616c", "apple,t6041", "apple,arm-platform";
	model = "Apple MacBook Pro (16-inch, M4 Max)";
};

&mtp_hid {
	multi-touch {
		firmware-name = "apple/tpmtfw-j616c.bin";
	};
};

&wifi0 {
EOF
  expect_rc "git apply --check on linux-t6041-j616c-mtp-touch-states.patch passes" 0 \
    git -C "$tmp/patch-base" apply --check "$patch"
else
  fail "linux-t6041-j616c-mtp-touch-states.patch missing"
fi

echo "passed $((n - fails))/$n"
((fails == 0))
