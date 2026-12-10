#!/bin/bash
# Offline unit tests for tools/j714s-camera-check.sh (OMS-88).
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
script="$here/../j714s-camera-check.sh"

pass_count=0
fail_count=0

assert_eq() {
  local label=$1 expected=$2 actual=$3
  if [[ $expected == "$actual" ]]; then
    pass_count=$((pass_count + 1))
  else
    printf 'FAIL: %s: expected=%q actual=%q\n' "$label" "$expected" "$actual" >&2
    fail_count=$((fail_count + 1))
  fi
}

assert_contains() {
  local label=$1 needle=$2 haystack=$3
  if grep -Fq -- "$needle" <<< "$haystack"; then
    pass_count=$((pass_count + 1))
  else
    printf 'FAIL: %s: missing %q in:\n%s\n' "$label" "$needle" "$haystack" >&2
    fail_count=$((fail_count + 1))
  fi
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

write_u32_be() {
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
  local dir=$1 mode=$2
  mkdir -p "$dir/root/usr/lib/firmware/updates/apple" \
           "$dir/root/etc/mpv" \
           "$dir/dt/soc/isp@580000000/sensor-presets/preset0" \
           "$dir/sys/class/video4linux/video0/device" \
           "$dir/drivers/apple-isp"

  printf 'apple,j714s\0apple,t6050\0apple,arm-platform\0' > "$dir/dt/compatible"
  ln -s "$dir/drivers/apple-isp" "$dir/sys/class/video4linux/video0/device/driver"

  # Setfile
  dd if=/dev/zero bs=1024 count=28 status=none > "$dir/root/usr/lib/firmware/updates/apple/isp_2224_01XX.dat"
  dd if=/dev/zero bs=1024 count=28 status=none > "$dir/root/usr/lib/firmware/updates/apple/isp_2226_02XX.dat"

  cat > "$dir/root/etc/mpv/mpv.conf" <<'EOF'
hwdec=vaapi-copy
vo=gpu-next
gpu-api=opengl
EOF

  cat > "$dir/camera.py" <<'EOF'
def preview_argv(node):
    return ["timeout", "10", "mpv", "--really-quiet", "--no-config", f"av://v4l2:/dev/{node}"]
EOF

  if [[ $mode == "v272_28" ]]; then
    write_u32_be "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,config-index" 8
    write_u32_be "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,input-size" 1520 1440
    write_u32_be "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,crop" 254 434 1012 570
    write_u32_be "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,output-size" 1920 1080
    cat > "$dir/v4l2.txt" <<'EOF'
ioctl: VIDIOC_ENUM_FMT
	[0]: 'NV12' (Y/UV 4:2:0)
		Size: Discrete 1920x1080
		Size: Discrete 1280x720
EOF
    cat > "$dir/ctrls.txt" <<'EOF'
User Controls
           power_line_frequency 0x00980918 (menu) : min=0 max=2 default=1 value=1
Camera Controls
     exposure_dynamic_framerate 0x009a0903 (bool) : default=1 value=1
EOF
    cat > "$dir/dmesg.txt" <<'EOF'
Dec 10 20:25:25 lab-m5-pro kernel: apple-isp 580000000.isp: ch 0: sensor 0x958, 13 configs, platform 0x74, setfile apple/isp_2224_01XX.dat
EOF
  elif [[ $mode == "full_quality" ]]; then
    write_u32_be "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,config-index" 6
    write_u32_be "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,input-size" 3040 5760
    write_u32_be "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,crop" 176 684 2688 1512
    write_u32_be "$dir/dt/soc/isp@580000000/sensor-presets/preset0/apple,output-size" 1920 1080
    write_u32_be "$dir/dt/soc/isp@580000000/apple,ane" 123
    dd if=/dev/zero bs=1024 count=16 status=none > "$dir/root/usr/lib/firmware/updates/apple/ispane-j714s.afpp"
    dd if=/dev/zero bs=1024 count=28 status=none > "$dir/root/usr/lib/firmware/updates/apple/isp_2226_01XX.dat"
    cat > "$dir/v4l2.txt" <<'EOF'
ioctl: VIDIOC_ENUM_FMT
	[0]: 'NV12' (Y/UV 4:2:0)
		Size: Discrete 1920x1080
		Size: Discrete 2688x2688
		Size: Discrete 3040x2880
EOF
    cat > "$dir/ctrls.txt" <<'EOF'
User Controls
           power_line_frequency 0x00980918 (menu) : min=0 max=2 default=1 value=1
Camera Controls
     exposure_dynamic_framerate 0x009a0903 (bool) : default=1 value=1
                 face_detection 0x009a2000 (bool) : default=1 value=1
EOF
    cat > "$dir/dmesg.txt" <<'EOF'
Dec 11 07:50:00 lab-m5-pro kernel: apple-isp 580000000.isp: ch 0: sensor 0x958, 13 configs, platform 0x74, setfile apple/isp_2224_01XX.dat
Dec 11 07:50:00 lab-m5-pro kernel: apple-isp 580000000.isp: per-module LSC 19x17 (8-bit)
Dec 11 07:50:00 lab-m5-pro kernel: apple-isp 580000000.isp: MLVNR active on ANE endpoint
EOF
  fi
}

# Case 1: v272-28 baseline (advisory mode -> PASS with 5 warnings)
f1="$tmp/v272"
make_fixture "$f1" v272_28
rc=0
out=$(bash "$script" --root "$f1/root" --dt-dir "$f1/dt" --sys-dir "$f1/sys" \
  --v4l2-file "$f1/v4l2.txt" --ctrls-file "$f1/ctrls.txt" --dmesg-file "$f1/dmesg.txt" \
  --camera-py "$f1/camera.py" 2>&1) || rc=$?
assert_eq "v272 advisory exit 0" "0" "$rc"
assert_contains "v272 isp_device pass" "PASS  isp_device" "$out"
assert_contains "v272 preset0 warn upscaled" "WARN  dt_preset0" "$out"
assert_contains "v272 ane missing warn" "WARN  dt_isp_ane" "$out"
assert_contains "v272 ispane missing warn" "WARN  fw_ispane" "$out"
assert_contains "v272 face_detection warn" "WARN  v4l2_face_detection" "$out"
assert_contains "v272 nvm lsc warn" "WARN  kernel_nvm_lsc" "$out"
assert_contains "v272 camera.py --no-config info" "INFO  omarchy_m_test_camera" "$out"
assert_contains "v272 summary 5 warn" "RESULT: PASS (0 fail, 5 warn)" "$out"

# Case 2: v272-28 with --require-full-quality -> FAIL (5 fail)
rc=0
out=$(bash "$script" --root "$f1/root" --dt-dir "$f1/dt" --sys-dir "$f1/sys" \
  --v4l2-file "$f1/v4l2.txt" --ctrls-file "$f1/ctrls.txt" --dmesg-file "$f1/dmesg.txt" \
  --camera-py "$f1/camera.py" --require-full-quality 2>&1) || rc=$?
assert_eq "v272 strict exit 1" "1" "$rc"
assert_contains "v272 strict dt_preset0 fail" "FAIL  dt_preset0" "$out"
assert_contains "v272 strict dt_isp_ane fail" "FAIL  dt_isp_ane" "$out"
assert_contains "v272 strict fw_ispane fail" "FAIL  fw_ispane" "$out"
assert_contains "v272 strict face_detection fail" "FAIL  v4l2_face_detection" "$out"
assert_contains "v272 strict nvm lsc fail" "FAIL  kernel_nvm_lsc" "$out"
assert_contains "v272 strict summary" "RESULT: FAIL (5 fail, 0 warn)" "$out"

# Case 3: full-quality patched kernel + ispane-j714s.afpp -> PASS 0 warn even under --require-full-quality
f2="$tmp/full"
make_fixture "$f2" full_quality
rc=0
out=$(bash "$script" --root "$f2/root" --dt-dir "$f2/dt" --sys-dir "$f2/sys" \
  --v4l2-file "$f2/v4l2.txt" --ctrls-file "$f2/ctrls.txt" --dmesg-file "$f2/dmesg.txt" \
  --camera-py "$f2/camera.py" --require-full-quality 2>&1) || rc=$?
assert_eq "full_quality strict exit 0" "0" "$rc"
assert_contains "full_quality preset0 pass" "PASS  dt_preset0" "$out"
assert_contains "full_quality ane pass" "PASS  dt_isp_ane" "$out"
assert_contains "full_quality ispane pass" "PASS  fw_ispane" "$out"
assert_contains "full_quality v4l2 full-sensor pass" "full-sensor preset(s) advertised" "$out"
assert_contains "full_quality face_detection pass" "PASS  v4l2_face_detection" "$out"
assert_contains "full_quality nvm lsc pass" "PASS  kernel_nvm_lsc" "$out"
assert_contains "full_quality mlvnr pass" "PASS  kernel_isp_mlvnr" "$out"
assert_contains "full_quality summary" "RESULT: PASS (0 fail, 0 warn)" "$out"

# Case 4: missing isp_2224_01XX.dat & kernel error line -> FAIL
f3="$tmp/broken"
make_fixture "$f3" full_quality
rm -f "$f3/root/usr/lib/firmware/updates/apple/isp_2224_01XX.dat"
printf 'apple-isp 580000000.isp: setfile apple/isp_2224_01XX.dat missing, streaming without sensor tuning\n' > "$f3/dmesg.txt"
rc=0
out=$(bash "$script" --root "$f3/root" --dt-dir "$f3/dt" --sys-dir "$f3/sys" \
  --v4l2-file "$f3/v4l2.txt" --ctrls-file "$f3/ctrls.txt" --dmesg-file "$f3/dmesg.txt" \
  --camera-py "$f3/camera.py" 2>&1) || rc=$?
assert_eq "broken setfile exit 1" "1" "$rc"
assert_contains "broken fw_setfile fail" "FAIL  fw_setfile" "$out"
assert_contains "broken kernel_isp_errors fail" "FAIL  kernel_isp_errors" "$out"

# Case 5: no apple-isp video device -> FAIL
f4="$tmp/nodev"
make_fixture "$f4" full_quality
rm -rf "$f4/sys/class/video4linux/video0"
rc=0
out=$(bash "$script" --root "$f4/root" --dt-dir "$f4/dt" --sys-dir "$f4/sys" \
  --v4l2-file "$f4/v4l2.txt" --ctrls-file "$f4/ctrls.txt" --skip-dmesg 2>&1) || rc=$?
assert_eq "nodev exit 1" "1" "$rc"
assert_contains "nodev isp_device fail" "FAIL  isp_device" "$out"

# Case 6: unreadable explicit file -> exit 2
rc=0
bash "$script" --dmesg-file "$tmp/nonexistent" >/dev/null 2>&1 || rc=$?
assert_eq "unreadable explicit file exit 2" "2" "$rc"

# Case 7: invalid option -> exit 2
rc=0
bash "$script" --bogus-flag >/dev/null 2>&1 || rc=$?
assert_eq "invalid flag exit 2" "2" "$rc"

printf 'j714s-camera-check-test: %d passed, %d failed\n' "$pass_count" "$fail_count"
((fail_count == 0))
