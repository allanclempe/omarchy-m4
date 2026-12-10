#!/bin/bash
# Offline unit tests for tools/j714s-camera-check.sh (OMS-88, JOURNEY-M5 M5.18).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOL="$(cd "$SCRIPT_DIR/.." && pwd)/j714s-camera-check.sh"

TMPDIR_BASE="$(mktemp -d)"
trap 'rm -rf "$TMPDIR_BASE"' EXIT

pass_count=0
fail_count=0

assert_eq() {
  local label=$1 expected=$2 actual=$3
  if [[ $expected == "$actual" ]]; then
    echo "ok   $label"
    pass_count=$((pass_count + 1))
  else
    echo "FAIL $label: expected '$expected', got '$actual'" >&2
    fail_count=$((fail_count + 1))
  fi
}

assert_contains() {
  local label=$1 needle=$2 haystack=$3
  if grep -qF -- "$needle" <<< "$haystack"; then
    echo "ok   $label"
    pass_count=$((pass_count + 1))
  else
    echo "FAIL $label: expected to find '$needle'" >&2
    echo "  in output:" >&2
    sed 's/^/    /' <<< "$haystack" >&2
    fail_count=$((fail_count + 1))
  fi
}

assert_not_contains() {
  local label=$1 needle=$2 haystack=$3
  if ! grep -qF -- "$needle" <<< "$haystack"; then
    echo "ok   $label"
    pass_count=$((pass_count + 1))
  else
    echo "FAIL $label: did not expect to find '$needle'" >&2
    fail_count=$((fail_count + 1))
  fi
}

write_u32s() {
  local path=$1
  shift
  python3 - "$path" "$@" <<'PYEOF'
import pathlib, struct, sys
p = pathlib.Path(sys.argv[1])
vals = [int(x) for x in sys.argv[2:]]
p.write_bytes(struct.pack(f">{len(vals)}I", *vals))
PYEOF
}

make_fixture() {
  local dir=$1
  local mode=$2  # full-mlvnr | full-config6 | v272-baseline | no-ispane-log | setfile-2226-only | zero-byte-fw | missing-dt
  mkdir -p "$dir/root/etc/mpv" \
           "$dir/root/usr/lib/firmware/updates/apple" \
           "$dir/sys/class/video4linux/video0/device" \
           "$dir/dt/soc/isp@580000000/sensor-presets/preset0" \
           "$dir/inputs"

  # Compatible string
  if [[ $mode != "missing-dt" ]]; then
    printf 'apple,j714s\0apple,t6050\0' > "$dir/dt/compatible"
  else
    rm -rf "$dir/dt/soc"
  fi

  # Sysfs video0 -> apple-isp
  echo "apple-isp" > "$dir/sys/class/video4linux/video0/device/driver_name"

  # mpv.conf
  cat > "$dir/root/etc/mpv/mpv.conf" <<'EOF'
vo=gpu-next
gpu-api=opengl
hwdec=vaapi-copy
EOF

  # Default camera.py fixture
  mkdir -p "$dir/root/home/alice/.local/share/omarchy-m-test/omarchy_m_test"
  cat > "$dir/root/home/alice/.local/share/omarchy-m-test/omarchy_m_test/camera.py" <<'EOF'
cmd = ["mpv", "--no-config", "--profile=low-latency", "--untimed", f"av://v4l2:{dev}"]
EOF

  case $mode in
    full-mlvnr)
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,config-index" 8
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,input-size" 1520 1440
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,crop" 254 434 1012 570
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,output-size" 1920 1080
      write_u32s "$dir/dt/soc/isp@580000000/apple,ane" 1
      write_u32s "$dir/dt/soc/isp@580000000/apple,mlvnr-sensor-config" 8 7
      printf 'SETF' > "$dir/root/usr/lib/firmware/updates/apple/isp_2224_01XX.dat"
      printf 'SETF' > "$dir/root/usr/lib/firmware/updates/apple/isp_2226_01XX.dat"
      printf 'SETF' > "$dir/root/usr/lib/firmware/updates/apple/isp_2226_02XX.dat"
      printf 'AFPP' > "$dir/root/usr/lib/firmware/updates/apple/ispane-j714s.afpp"
      cat > "$dir/inputs/v4l2.txt" <<'EOF'
	[0]: 'NV12' (Y/UV 4:2:0)
		Size: Discrete 1920x1080
		Size: Discrete 1280x720
EOF
      cat > "$dir/inputs/ctrls.txt" <<'EOF'
User Controls
                  face_detection 0x009819c0 (bool)   : default=1 value=1
            power_line_frequency 0x00980918 (menu)   : min=0 max=2 default=0 value=0
EOF
      cat > "$dir/inputs/dmesg.txt" <<'EOF'
apple-isp 580000000.isp: loading setfile apple/isp_2224_01XX.dat
apple-isp 580000000.isp: ch 0: per-module LSC 19x17 (8-bit)
apple-isp 580000000.isp: MLVNR sensor config 8 -> 7 (3040x2880)
apple-isp 580000000.isp: ANE endpoint set
EOF
      ;;
    full-config6)
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,config-index" 6
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,input-size" 3040 5760
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,crop" 176 684 2688 1512
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,output-size" 1920 1080
      write_u32s "$dir/dt/soc/isp@580000000/apple,ane" 1
      printf 'SETF' > "$dir/root/usr/lib/firmware/updates/apple/isp_2224_01XX.dat"
      printf 'AFPP' > "$dir/root/usr/lib/firmware/updates/apple/ispane-j714s.afpp"
      cat > "$dir/inputs/v4l2.txt" <<'EOF'
	[0]: 'NV12' (Y/UV 4:2:0)
		Size: Discrete 1920x1080
		Size: Discrete 3040x2880
EOF
      cat > "$dir/inputs/ctrls.txt" <<'EOF'
                  face_detection 0x009819c0 (bool)   : default=1 value=1
EOF
      cat > "$dir/inputs/dmesg.txt" <<'EOF'
apple-isp 580000000.isp: ch 0: per-module LSC 19x17 (8-bit)
apple-isp 580000000.isp: ANE endpoint set
EOF
      ;;
    v272-baseline)
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,config-index" 8
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,input-size" 1520 1440
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,crop" 254 434 1012 570
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,output-size" 1920 1080
      printf 'SETF' > "$dir/root/usr/lib/firmware/updates/apple/isp_2224_01XX.dat"
      printf 'SETF' > "$dir/root/usr/lib/firmware/updates/apple/isp_2226_02XX.dat"
      cat > "$dir/inputs/v4l2.txt" <<'EOF'
	[0]: 'NV12' (Y/UV 4:2:0)
		Size: Discrete 1920x1080
		Size: Discrete 1280x720
EOF
      cat > "$dir/inputs/ctrls.txt" <<'EOF'
User Controls
            power_line_frequency 0x00980918 (menu)   : min=0 max=2 default=0 value=0
EOF
      cat > "$dir/inputs/dmesg.txt" <<'EOF'
apple-isp 580000000.isp: loading setfile apple/isp_2224_01XX.dat
apple-isp 580000000.isp: streaming 1920x1080
EOF
      ;;
    no-ispane-log)
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,config-index" 8
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,input-size" 1520 1440
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,crop" 254 434 1012 570
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,output-size" 1920 1080
      write_u32s "$dir/dt/soc/isp@580000000/apple,ane" 1
      write_u32s "$dir/dt/soc/isp@580000000/apple,mlvnr-sensor-config" 8 7
      printf 'SETF' > "$dir/root/usr/lib/firmware/updates/apple/isp_2224_01XX.dat"
      printf 'AFPP' > "$dir/root/usr/lib/firmware/updates/apple/ispane-j714s.afpp"
      cat > "$dir/inputs/v4l2.txt" <<'EOF'
	[0]: 'NV12' (Y/UV 4:2:0)
		Size: Discrete 1920x1080
EOF
      cat > "$dir/inputs/ctrls.txt" <<'EOF'
                  face_detection 0x009819c0 (bool)   : default=1 value=1
EOF
      cat > "$dir/inputs/dmesg.txt" <<'EOF'
apple-isp 580000000.isp: ch 0: per-module LSC 19x17 (8-bit)
apple-isp 580000000.isp: MLVNR sensor config 8 -> 7 (3040x2880)
apple-isp 580000000.isp: no apple/ispane-j714s.afpp (-2): no ANE endpoint, no MLVNR
EOF
      ;;
    setfile-2226-only)
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,config-index" 8
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,input-size" 1520 1440
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,crop" 254 434 1012 570
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,output-size" 1920 1080
      write_u32s "$dir/dt/soc/isp@580000000/apple,ane" 1
      write_u32s "$dir/dt/soc/isp@580000000/apple,mlvnr-sensor-config" 8 7
      printf 'SETF' > "$dir/root/usr/lib/firmware/updates/apple/isp_2226_02XX.dat"
      printf 'AFPP' > "$dir/root/usr/lib/firmware/updates/apple/ispane-j714s.afpp"
      cat > "$dir/inputs/v4l2.txt" <<'EOF'
	[0]: 'NV12' (Y/UV 4:2:0)
		Size: Discrete 1920x1080
EOF
      cat > "$dir/inputs/ctrls.txt" <<'EOF'
                  face_detection 0x009819c0 (bool)   : default=1 value=1
EOF
      cat > "$dir/inputs/dmesg.txt" <<'EOF'
apple-isp 580000000.isp: ch 0: per-module LSC 19x17 (8-bit)
apple-isp 580000000.isp: ANE endpoint set
EOF
      ;;
    zero-byte-fw)
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,config-index" 8
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,input-size" 1520 1440
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,crop" 254 434 1012 570
      write_u32s "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,output-size" 1920 1080
      write_u32s "$dir/dt/soc/isp@580000000/apple,ane" 1
      write_u32s "$dir/dt/soc/isp@580000000/apple,mlvnr-sensor-config" 8 7
      : > "$dir/root/usr/lib/firmware/updates/apple/isp_2224_01XX.dat"
      : > "$dir/root/usr/lib/firmware/updates/apple/ispane-j714s.afpp"
      cat > "$dir/inputs/v4l2.txt" <<'EOF'
	[0]: 'NV12' (Y/UV 4:2:0)
		Size: Discrete 1920x1080
EOF
      cat > "$dir/inputs/ctrls.txt" <<'EOF'
                  face_detection 0x009819c0 (bool)   : default=1 value=1
EOF
      cat > "$dir/inputs/dmesg.txt" <<'EOF'
apple-isp 580000000.isp: ch 0: per-module LSC 19x17 (8-bit)
apple-isp 580000000.isp: ANE endpoint set
EOF
      ;;
    missing-dt)
      printf 'SETF' > "$dir/root/usr/lib/firmware/updates/apple/isp_2224_01XX.dat"
      cat > "$dir/inputs/v4l2.txt" <<'EOF'
	[0]: 'NV12' (Y/UV 4:2:0)
		Size: Discrete 1920x1080
EOF
      cat > "$dir/inputs/ctrls.txt" <<'EOF'
                  face_detection 0x009819c0 (bool)   : default=1 value=1
EOF
      cat > "$dir/inputs/dmesg.txt" <<'EOF'
apple-isp 580000000.isp: ch 0: per-module LSC 19x17 (8-bit)
apple-isp 580000000.isp: ANE endpoint set
EOF
      ;;
  esac
}

echo "-- Case 1: Full-quality J714s (apple,mlvnr-sensor-config = <8 7> + apple,ane + real driver logs)"
f1="$TMPDIR_BASE/full-mlvnr"
make_fixture "$f1" full-mlvnr
rc=0
out=$(bash "$TOOL" --root "$f1/root" --dt-dir "$f1/dt" --sys-dir "$f1/sys" \
  --v4l2-file "$f1/inputs/v4l2.txt" --ctrls-file "$f1/inputs/ctrls.txt" \
  --dmesg-file "$f1/inputs/dmesg.txt" --require-full-quality) || rc=$?
assert_eq "full-mlvnr exit 0" "0" "$rc"
assert_contains "full-mlvnr result" "RESULT: PASS (0 fail, 0 warn)" "$out"
assert_contains "full-mlvnr dt_preset0" "PASS  dt_preset0" "$out"
assert_contains "full-mlvnr dt_preset0 mlvnr" "apple,mlvnr-sensor-config=<8 7>" "$out"
assert_contains "full-mlvnr dt_isp_ane" "PASS  dt_isp_ane" "$out"
assert_contains "full-mlvnr fw_ispane" "PASS  fw_ispane" "$out"
assert_contains "full-mlvnr nvm_lsc" "PASS  kernel_nvm_lsc" "$out"
assert_contains "full-mlvnr mlvnr" "PASS  kernel_isp_mlvnr" "$out"
assert_contains "full-mlvnr face_detection" "PASS  v4l2_face_detection" "$out"
assert_contains "full-mlvnr camera.py alice" "INFO  omarchy_m_test_camera" "$out"

echo "-- Case 2: Full-quality direct native config 6"
f2="$TMPDIR_BASE/full-config6"
make_fixture "$f2" full-config6
rc=0
out=$(bash "$TOOL" --root "$f2/root" --dt-dir "$f2/dt" --sys-dir "$f2/sys" \
  --v4l2-file "$f2/inputs/v4l2.txt" --ctrls-file "$f2/inputs/ctrls.txt" \
  --dmesg-file "$f2/inputs/dmesg.txt" --require-full-quality) || rc=$?
assert_eq "full-config6 exit 0" "0" "$rc"
assert_contains "full-config6 result" "RESULT: PASS (0 fail, 0 warn)" "$out"
assert_contains "full-config6 downscaled" "downscaled/native" "$out"

echo "-- Case 3: Baseline v272-28 advisory (exit 0 with 6 warnings)"
f3="$TMPDIR_BASE/v272"
make_fixture "$f3" v272-baseline
rc=0
out=$(bash "$TOOL" --root "$f3/root" --dt-dir "$f3/dt" --sys-dir "$f3/sys" \
  --v4l2-file "$f3/inputs/v4l2.txt" --ctrls-file "$f3/inputs/ctrls.txt" \
  --dmesg-file "$f3/inputs/dmesg.txt") || rc=$?
assert_eq "v272 advisory exit 0" "0" "$rc"
assert_contains "v272 advisory warns" "RESULT: PASS (0 fail, 6 warn)" "$out"
assert_contains "v272 warn dt_preset0" "WARN  dt_preset0" "$out"
assert_contains "v272 warn dt_isp_ane" "WARN  dt_isp_ane" "$out"
assert_contains "v272 warn fw_ispane" "WARN  fw_ispane" "$out"
assert_contains "v272 warn face_detection" "WARN  v4l2_face_detection" "$out"
assert_contains "v272 warn nvm_lsc" "WARN  kernel_nvm_lsc" "$out"
assert_contains "v272 warn mlvnr" "WARN  kernel_isp_mlvnr" "$out"

echo "-- Case 4: Baseline v272-28 with --require-full-quality (exit 1, 6 fails)"
rc=0
out=$(bash "$TOOL" --root "$f3/root" --dt-dir "$f3/dt" --sys-dir "$f3/sys" \
  --v4l2-file "$f3/inputs/v4l2.txt" --ctrls-file "$f3/inputs/ctrls.txt" \
  --dmesg-file "$f3/inputs/dmesg.txt" --require-full-quality) || rc=$?
assert_eq "v272 strict exit 1" "1" "$rc"
assert_contains "v272 strict fails" "RESULT: FAIL (6 fail, 0 warn)" "$out"

echo "-- Case 5: Real isp-ane.c 'no ANE endpoint, no MLVNR' must NOT pass"
f5="$TMPDIR_BASE/no-ispane-log"
make_fixture "$f5" no-ispane-log
rc=0
out=$(bash "$TOOL" --root "$f5/root" --dt-dir "$f5/dt" --sys-dir "$f5/sys" \
  --v4l2-file "$f5/inputs/v4l2.txt" --ctrls-file "$f5/inputs/ctrls.txt" \
  --dmesg-file "$f5/inputs/dmesg.txt" --require-full-quality) || rc=$?
assert_eq "no-ispane-log strict exit 1" "1" "$rc"
assert_contains "no-ispane-log fails mlvnr" "FAIL  kernel_isp_mlvnr" "$out"
assert_not_contains "no-ispane-log never passes mlvnr" "PASS  kernel_isp_mlvnr" "$out"

echo "-- Case 6: isp_2226_02XX.dat-only setfile passes; 0-byte firmware fails"
f6="$TMPDIR_BASE/setfile-2226"
make_fixture "$f6" setfile-2226-only
rc=0
out=$(bash "$TOOL" --root "$f6/root" --dt-dir "$f6/dt" --sys-dir "$f6/sys" \
  --v4l2-file "$f6/inputs/v4l2.txt" --ctrls-file "$f6/inputs/ctrls.txt" \
  --dmesg-file "$f6/inputs/dmesg.txt" --require-full-quality) || rc=$?
assert_eq "setfile-2226-only exit 0" "0" "$rc"
assert_contains "setfile-2226-only pass" "PASS  fw_setfile" "$out"
assert_contains "setfile-2226-only lists 2226_02XX" "isp_2226_02XX.dat" "$out"

f6z="$TMPDIR_BASE/zero-byte-fw"
make_fixture "$f6z" zero-byte-fw
rc=0
out=$(bash "$TOOL" --root "$f6z/root" --dt-dir "$f6z/dt" --sys-dir "$f6z/sys" \
  --v4l2-file "$f6z/inputs/v4l2.txt" --ctrls-file "$f6z/inputs/ctrls.txt" \
  --dmesg-file "$f6z/inputs/dmesg.txt" --require-full-quality) || rc=$?
assert_eq "zero-byte-fw exit 1" "1" "$rc"
assert_contains "zero-byte-fw rejects setfile" "FAIL  fw_setfile" "$out"
assert_contains "zero-byte-fw rejects ispane" "FAIL  fw_ispane" "$out"

echo "-- Case 7: --root isolation for camera.py + lab/engine discovery + missing info"
f7="$TMPDIR_BASE/cam-isolation"
make_fixture "$f7" full-mlvnr
rm -rf "$f7/root/home/alice"
fake_host_home="$TMPDIR_BASE/fake-host-home"
mkdir -p "$fake_host_home/.local/share/omarchy-m-test/omarchy_m_test"
echo 'mpv --no-config' > "$fake_host_home/.local/share/omarchy-m-test/omarchy_m_test/camera.py"
rc=0
out=$(HOME="$fake_host_home" bash "$TOOL" --root "$f7/root" --dt-dir "$f7/dt" --sys-dir "$f7/sys" \
  --v4l2-file "$f7/inputs/v4l2.txt" --ctrls-file "$f7/inputs/ctrls.txt" \
  --dmesg-file "$f7/inputs/dmesg.txt" --require-full-quality) || rc=$?
assert_eq "root isolation exit 0" "0" "$rc"
assert_contains "root isolation prints not found" "INFO  omarchy_m_test_camera      omarchy-m-test camera.py not found" "$out"
assert_not_contains "root isolation ignores host HOME" "$fake_host_home" "$out"

mkdir -p "$f7/root/home/labuser/.local/share/lab/engine/2.4.1/omarchy-m-test/omarchy_m_test"
echo 'mpv --profile=low-latency' > "$f7/root/home/labuser/.local/share/lab/engine/2.4.1/omarchy-m-test/omarchy_m_test/camera.py"
rc=0
out=$(HOME="$fake_host_home" bash "$TOOL" --root "$f7/root" --dt-dir "$f7/dt" --sys-dir "$f7/sys" \
  --v4l2-file "$f7/inputs/v4l2.txt" --ctrls-file "$f7/inputs/ctrls.txt" \
  --dmesg-file "$f7/inputs/dmesg.txt" --require-full-quality) || rc=$?
assert_eq "lab/engine discovery exit 0" "0" "$rc"
assert_contains "lab/engine discovery found" "PASS  omarchy_m_test_camera" "$out"
assert_contains "lab/engine path reported" "lab/engine/2.4.1/omarchy-m-test/omarchy_m_test/camera.py" "$out"

echo "-- Case 8: journalctl failure falls back to dmesg; unreadable log fails strict"
bin_dir="$TMPDIR_BASE/stub-bin"
mkdir -p "$bin_dir"
cat > "$bin_dir/journalctl-fail" <<'EOF'
#!/bin/bash
exit 1
EOF
cat > "$bin_dir/dmesg-ok" <<'EOF'
#!/bin/bash
echo "apple-isp 580000000.isp: ch 0: per-module LSC 19x17 (8-bit)"
echo "apple-isp 580000000.isp: ANE endpoint set"
EOF
cat > "$bin_dir/dmesg-fail" <<'EOF'
#!/bin/bash
exit 1
EOF
chmod +x "$bin_dir/journalctl-fail" "$bin_dir/dmesg-ok" "$bin_dir/dmesg-fail"

rc=0
out=$(JOURNALCTL_CMD="$bin_dir/journalctl-fail" DMESG_CMD="$bin_dir/dmesg-ok" \
  bash "$TOOL" --root "$f1/root" --dt-dir "$f1/dt" --sys-dir "$f1/sys" \
  --v4l2-file "$f1/inputs/v4l2.txt" --ctrls-file "$f1/inputs/ctrls.txt" --require-full-quality) || rc=$?
assert_eq "journalctl->dmesg fallback exit 0" "0" "$rc"
assert_contains "journalctl->dmesg found LSC" "PASS  kernel_nvm_lsc" "$out"
assert_contains "journalctl->dmesg found ANE" "PASS  kernel_isp_mlvnr" "$out"

rc=0
out=$(JOURNALCTL_CMD="$bin_dir/journalctl-fail" DMESG_CMD="$bin_dir/dmesg-fail" \
  bash "$TOOL" --root "$f1/root" --dt-dir "$f1/dt" --sys-dir "$f1/sys" \
  --v4l2-file "$f1/inputs/v4l2.txt" --ctrls-file "$f1/inputs/ctrls.txt" --require-full-quality) || rc=$?
assert_eq "unreadable logs strict exit 1" "1" "$rc"
assert_contains "unreadable logs strict fail" "FAIL  kernel_isp_log" "$out"

echo "-- Case 9: v4l2-ctl error is reported directly, not misdiagnosed"
cat > "$bin_dir/v4l2-fail" <<'EOF'
#!/bin/bash
echo "Cannot open device /dev/video0, exiting." >&2
exit 1
EOF
chmod +x "$bin_dir/v4l2-fail"
rc=0
out=$(V4L2_CMD="$bin_dir/v4l2-fail" \
  bash "$TOOL" --root "$f1/root" --dt-dir "$f1/dt" --sys-dir "$f1/sys" \
  --dmesg-file "$f1/inputs/dmesg.txt") || rc=$?
assert_eq "v4l2-ctl error exit 1" "1" "$rc"
assert_contains "v4l2-ctl error reports actual error" "v4l2-ctl --list-formats-ext failed (rc=1): Cannot open device /dev/video0" "$out"
assert_contains "v4l2-ctl ctrls error reports actual error" "v4l2-ctl --list-ctrls-menus failed (rc=1): Cannot open device /dev/video0" "$out"

echo "-- Case 10: --require-full-quality fails closed when DT ISP node or board missing"
f10="$TMPDIR_BASE/missing-dt"
make_fixture "$f10" missing-dt
rc=0
out=$(bash "$TOOL" --root "$f10/root" --dt-dir "$f10/dt" --sys-dir "$f10/sys" \
  --v4l2-file "$f10/inputs/v4l2.txt" --ctrls-file "$f10/inputs/ctrls.txt" \
  --dmesg-file "$f10/inputs/dmesg.txt" --require-full-quality) || rc=$?
assert_eq "missing-dt strict exit 1" "1" "$rc"
assert_contains "missing-dt fails board" "FAIL  board" "$out"
assert_contains "missing-dt fails dt_isp_node" "FAIL  dt_isp_node" "$out"
assert_contains "missing-dt fails fw_ispane" "FAIL  fw_ispane" "$out"

echo "-- Case 11: --probe-frames offline tests (textured, flat wall, ffmpeg error)"
cat > "$bin_dir/ffmpeg-textured" <<'EOF'
#!/usr/bin/env python3
import sys, time
W, H = 1920, 1080
# Simulate cold ISP / ffmpeg startup delay before frame 1, then 30 fps pacing
time.sleep(0.35)
row_a = bytes(([100, 160] * (W // 2)))
row_b = bytes(([160, 100] * (W // 2)))
y0 = (row_a + row_b) * (H // 2)
row_a1 = bytes(([102, 160] * (W // 2)))
row_b1 = bytes(([160, 102] * (W // 2)))
y1 = (row_a1 + row_b1) * (H // 2)
uv = bytes([128] * (W * H // 2))
frames = [y0 + uv, y1 + uv, y0 + uv, y1 + uv]
for idx, frame in enumerate(frames):
    if idx > 0:
        time.sleep(0.033)
    sys.stdout.buffer.write(frame)
    sys.stdout.buffer.flush()
EOF
cat > "$bin_dir/ffmpeg-flat" <<'EOF'
#!/usr/bin/env python3
import sys
W, H = 1920, 1080
y = bytes([128] * (W * H))
uv = bytes([128] * (W * H // 2))
sys.stdout.buffer.write(y + uv + y + uv)
EOF
cat > "$bin_dir/ffmpeg-err" <<'EOF'
#!/bin/bash
echo "Device or resource busy" >&2
exit 1
EOF
chmod +x "$bin_dir/ffmpeg-textured" "$bin_dir/ffmpeg-flat" "$bin_dir/ffmpeg-err"

rc=0
out=$(FFMPEG_CMD="$bin_dir/ffmpeg-textured" \
  bash "$TOOL" --root "$f1/root" --dt-dir "$f1/dt" --sys-dir "$f1/sys" \
  --v4l2-file "$f1/inputs/v4l2.txt" --ctrls-file "$f1/inputs/ctrls.txt" \
  --dmesg-file "$f1/inputs/dmesg.txt" --probe-frames --require-full-quality) || rc=$?
assert_eq "probe-frames textured exit 0" "0" "$rc"
assert_contains "probe-frames pass" "PASS  frame_probe" "$out"
assert_contains "probe-frames has fps" "fps=" "$out"
probe_fps=$(awk '/PASS[[:space:]]+frame_probe/{for(i=1;i<=NF;i++) if($i ~ /^fps=/){sub(/^fps=/,"",$i); print $i}}' <<< "$out")
fps_ok=$(python3 -c "import sys; f=float(sys.argv[1]); print('yes' if 15.0 <= f <= 45.0 else f'no({f})')" "$probe_fps")
assert_eq "probe-frames fps excludes startup delay" "yes" "$fps_ok"
assert_contains "probe-frames has sharp_lap" "sharp_lap=" "$out"
assert_contains "probe-frames has hf62_100" "hf62_100=" "$out"
assert_contains "probe-frames has corner rgb" "bl_rg=" "$out"
assert_contains "probe-frames note" "INFO  frame_probe_note" "$out"

rc=0
out=$(FFMPEG_CMD="$bin_dir/ffmpeg-flat" \
  bash "$TOOL" --root "$f1/root" --dt-dir "$f1/dt" --sys-dir "$f1/sys" \
  --v4l2-file "$f1/inputs/v4l2.txt" --ctrls-file "$f1/inputs/ctrls.txt" \
  --dmesg-file "$f1/inputs/dmesg.txt" --probe-frames --require-full-quality) || rc=$?
assert_eq "probe-frames flat wall does not false-fail" "0" "$rc"
assert_contains "probe-frames flat reports hf62_100=0" "hf62_100=0.00000" "$out"

rc=0
out=$(FFMPEG_CMD="$bin_dir/ffmpeg-err" \
  bash "$TOOL" --root "$f1/root" --dt-dir "$f1/dt" --sys-dir "$f1/sys" \
  --v4l2-file "$f1/inputs/v4l2.txt" --ctrls-file "$f1/inputs/ctrls.txt" \
  --dmesg-file "$f1/inputs/dmesg.txt" --probe-frames) || rc=$?
assert_eq "probe-frames ffmpeg error exit 1" "1" "$rc"
assert_contains "probe-frames ffmpeg error fail" "FAIL  frame_probe" "$out"

echo "-- Case 12: Unreadable explicit input & unknown flag exit 2"
rc=0
out=$(bash "$TOOL" --dmesg-file "$TMPDIR_BASE/does-not-exist" 2>&1) || rc=$?
assert_eq "unreadable dmesg-file exit 2" "2" "$rc"
assert_contains "unreadable dmesg-file msg" "dmesg file unreadable" "$out"

rc=0
out=$(bash "$TOOL" --unknown-flag 2>&1) || rc=$?
assert_eq "unknown flag exit 2" "2" "$rc"

echo "---"
echo "Summary: $pass_count passed, $fail_count failed"
if ((fail_count > 0)); then
  exit 1
fi
exit 0
