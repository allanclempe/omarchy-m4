#!/bin/bash
# Host unit tests for tools/ave-encode-check.sh (OMS-63, JOURNEY 9.114).
# Plain Bash, runs on Linux without root or host writes.
set -euo pipefail

REPO_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
CHECK="$REPO_ROOT/tools/ave-encode-check.sh"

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

make_v4l2_ctl_stub() {
  local path=$1 out_mode=$2 cap_mode=${3:-normal}
  cat >"$path" <<SH
#!/bin/bash
for arg in "\$@"; do
  case \$arg in
    --list-formats-out)
      case '$out_mode' in
        normal)
          printf "ioctl: VIDIOC_ENUM_FMT\n\tType: Video Output Multiplanar\n\n\t[0]: 'NV12' (Y/UV 4:2:0)\n\t[1]: 'P010' (10-bit Y/UV 4:2:0)\n"
          exit 0
          ;;
        no_nv12)
          printf "ioctl: VIDIOC_ENUM_FMT\n\tType: Video Output Multiplanar\n\n\t[0]: 'YU12' (Planar YUV 4:2:0)\n"
          exit 0
          ;;
      esac
      ;;
    --list-formats)
      case '$cap_mode' in
        normal)
          printf "ioctl: VIDIOC_ENUM_FMT\n\tType: Video Capture Multiplanar\n\n\t[0]: 'H264' (H.264, compressed)\n\t[1]: 'HEVC' (HEVC, compressed)\n"
          exit 0
          ;;
      esac
      ;;
  esac
done
exit 0
SH
  chmod +x "$path"
}

make_ffmpeg_stub() {
  local path=$1 mode=$2 frames=${3:-30} rtime=${4:-0.150}
  cat >"$path" <<SH
#!/bin/bash
if [[ \${1:-} == "-version" ]]; then
  printf 'ffmpeg version n9.1 Copyright (c) 2000-2026 the FFmpeg developers\n'
  exit 0
fi
for arg in "\$@"; do
  if [[ \$arg == "encoder=h264_v4l2m2m" ]]; then
    if [[ '$mode' == "no_encoder" ]]; then
      printf "Codec 'h264_v4l2m2m' is not recognized by FFmpeg.\n" >&2
      exit 1
    fi
    printf 'Encoder h264_v4l2m2m [V4L2 mem2mem H.264 encoder wrapper]:\n    General capabilities: delay hardware\n'
    exit 0
  fi
done
# Decode verification pass (-v error -i FILE -f null -)
if [[ " \$* " == *" -v error "* ]]; then
  if [[ '$mode' == "decode_error" ]]; then
    printf '[h264 @ 0x1] non-existing PPS 0 referenced\n' >&2
    exit 1
  fi
  exit 0
fi
# Encode pass: check that -pix_fmt nv12 and -c:v h264_v4l2m2m were passed
if [[ " \$* " != *" -pix_fmt nv12 "* || " \$* " != *" -c:v h264_v4l2m2m "* ]]; then
  printf '[h264_v4l2m2m @ 0x1] Encoder requires nv12 pixel format.\nConversion failed!\n' >&2
  exit 234
fi
case '$mode' in
  ok|decode_error)
    # Write a dummy payload if outputting to a real file
    out_path="\${@: -1}"
    if [[ \$out_path != "-" ]]; then
      printf '\x00\x00\x00\x01\x67fakeh264' >"\$out_path"
    fi
    printf '[h264_v4l2m2m @ 0x1] Using device /dev/video12\n' >&2
    printf '[h264_v4l2m2m @ 0x1] requesting formats: output=NV12/nv12 capture=H264/none\n' >&2
    printf 'frame=  %s fps=0.0 q=-0.0 Lsize=N/A time=00:00:01.00 speed=6.5x\r' '$frames' >&2
    printf 'bench: utime=0.020s stime=0.005s rtime=%ss\n' '$rtime' >&2
    exit 0
    ;;
  fail_234)
    printf '[h264_v4l2m2m @ 0x1] Using device /dev/video12\n' >&2
    printf '[h264_v4l2m2m @ 0x1] requesting formats: output=NV12/yuv420p capture=H264/none\n' >&2
    printf '[h264_v4l2m2m @ 0x1] Encoder requires nv12 pixel format.\n' >&2
    printf 'frame=    0 fps=0.0\n' >&2
    printf 'Conversion failed!\n' >&2
    exit 234
    ;;
  short_frames)
    printf '[h264_v4l2m2m @ 0x1] Using device /dev/video12\n' >&2
    printf 'frame=   10 fps=0.0\n' >&2
    printf 'bench: utime=0.010s stime=0.001s rtime=0.050s\n' >&2
    exit 0
    ;;
esac
exit 1
SH
  chmod +x "$path"
}

make_ffprobe_stub() {
  local path=$1 codec=${2:-h264} width=${3:-1920} height=${4:-1080} frames=${5:-150}
  cat >"$path" <<SH
#!/bin/bash
printf 'codec_name=%s\nprofile=Main\nwidth=%s\nheight=%s\nnb_read_frames=%s\n' \
  '$codec' '$width' '$height' '$frames'
exit 0
SH
  chmod +x "$path"
}

make_v4l2_fixture() {
  local root=$1
  mkdir -p "$root/v4l2/video0/device" "$root/v4l2/video12/device" "$root/v4l2/video13/device" "$root/dev"
  printf 'apple-isp\n' >"$root/v4l2/video0/name"
  printf 'apple-ave\n' >"$root/v4l2/video12/name"
  printf 'DRIVER=apple-ave\nOF_COMPATIBLE_0=apple,t6041-ave\n' >"$root/v4l2/video12/device/uevent"
  printf 'avd\n' >"$root/v4l2/video13/name"
  : >"$root/dev/video12"
}

write_patched_engines_py() {
  cat >"$1" <<'PY'
# apple-ave's V4L2 OUTPUT queue takes NV12 for H.264.
ENCODE_ARGV = ["ffmpeg", "-nostdin", "-hide_banner", "-benchmark", "-f", "lavfi", "-i", CLIP_SOURCE, "-t", str(CLIP_SECONDS),
               "-c:v", "h264_v4l2m2m", "-pix_fmt", "nv12", "-f", "null", "-"]
PY
}

write_unpatched_engines_py() {
  cat >"$1" <<'PY'
ENCODE_ARGV = ["ffmpeg", "-nostdin", "-hide_banner", "-benchmark", "-f", "lavfi", "-i", CLIP_SOURCE, "-t", str(CLIP_SECONDS),
               "-c:v", "h264_v4l2m2m", "-f", "null", "-"]
PY
}

# --- Fixture 1: Healthy patched J616c (null muxer) ---
f1="$tmp/f1"
mkdir -p "$f1/bin"
make_v4l2_fixture "$f1"
make_v4l2_ctl_stub "$f1/bin/v4l2-ctl" normal
make_ffmpeg_stub "$f1/bin/ffmpeg" ok 30 0.150
write_patched_engines_py "$f1/engines.py"

run_check \
  --v4l2-dir "$f1/v4l2" \
  --dev-dir "$f1/dev" \
  --v4l2-ctl-bin "$f1/bin/v4l2-ctl" \
  --ffmpeg-bin "$f1/bin/ffmpeg" \
  --engines-py "$f1/engines.py" \
  --require-engines-fix

assert_eq "healthy patched J616c exit 0" "0" "$last_rc"
assert_contains "healthy detects apple-ave node and formats" \
  "ave_device: PASS (node=video12 name=apple-ave driver=apple-ave compatible=apple,t6041-ave raw_fmts=NV12,P010 coded_fmts=H264,HEVC)" "$last_out"
assert_contains "healthy confirms h264_v4l2m2m encoder" "ffmpeg_encoder: PASS (encoder=h264_v4l2m2m version=n9.1)" "$last_out"
assert_contains "healthy live nv12 encode passes with fps" "nv12_encode: PASS (frames=30/30 pix_fmt=nv12 device=/dev/video12 rtime=0.150s fps=200)" "$last_out"
assert_contains "healthy patched engines.py passes" "engines_py: PASS (path=$f1/engines.py pix_fmt=nv12)" "$last_out"
assert_contains "healthy result summary" "result: PASS (0 issues)" "$last_out"

# --- Fixture 2: Bitstream verification (--verify-bitstream --seconds 5) ---
f2="$tmp/f2"
mkdir -p "$f2/bin"
make_v4l2_fixture "$f2"
make_v4l2_ctl_stub "$f2/bin/v4l2-ctl" normal
make_ffmpeg_stub "$f2/bin/ffmpeg" ok 150 0.750
make_ffprobe_stub "$f2/bin/ffprobe" h264 1920 1080 150
write_patched_engines_py "$f2/engines.py"

run_check \
  --v4l2-dir "$f2/v4l2" \
  --dev-dir "$f2/dev" \
  --v4l2-ctl-bin "$f2/bin/v4l2-ctl" \
  --ffmpeg-bin "$f2/bin/ffmpeg" \
  --ffprobe-bin "$f2/bin/ffprobe" \
  --engines-py "$f2/engines.py" \
  --seconds 5 \
  --verify-bitstream

assert_eq "bitstream verify exit 0" "0" "$last_rc"
assert_contains "bitstream verify reports 150 frames and 0 decode errors" \
  "nv12_encode: PASS (frames=150/150 pix_fmt=nv12 device=/dev/video12 rtime=0.750s fps=200 bitstream=h264:Main:1920x1080:150frames:0err)" "$last_out"

# --- Fixture 3: Unpatched engines.py (default vs --hardware-only vs --require-engines-fix) ---
f3="$tmp/f3"
mkdir -p "$f3/bin"
make_v4l2_fixture "$f3"
make_v4l2_ctl_stub "$f3/bin/v4l2-ctl" normal
make_ffmpeg_stub "$f3/bin/ffmpeg" ok 30 0.150
write_unpatched_engines_py "$f3/engines.py"

run_check \
  --v4l2-dir "$f3/v4l2" \
  --dev-dir "$f3/dev" \
  --v4l2-ctl-bin "$f3/bin/v4l2-ctl" \
  --ffmpeg-bin "$f3/bin/ffmpeg" \
  --engines-py "$f3/engines.py"

assert_eq "unpatched engines.py fails by default" "1" "$last_rc"
assert_contains "unpatched engines.py reports missing nv12" \
  "engines_py: FAIL (path=$f3/engines.py pix_fmt=missing reason=omits_-pix_fmt_nv12)" "$last_out"
assert_contains "unpatched engines.py counts 1 issue" "result: FAIL (1 issues)" "$last_out"

run_check \
  --v4l2-dir "$f3/v4l2" \
  --dev-dir "$f3/dev" \
  --v4l2-ctl-bin "$f3/bin/v4l2-ctl" \
  --ffmpeg-bin "$f3/bin/ffmpeg" \
  --engines-py "$f3/engines.py" \
  --hardware-only

assert_eq "unpatched engines.py passes with --hardware-only" "0" "$last_rc"
assert_contains "hardware-only marks unpatched engines.py INFO" \
  "engines_py: INFO (path=$f3/engines.py pix_fmt=missing hardware_only=yes)" "$last_out"

run_check \
  --v4l2-dir "$f3/v4l2" \
  --dev-dir "$f3/dev" \
  --v4l2-ctl-bin "$f3/bin/v4l2-ctl" \
  --ffmpeg-bin "$f3/bin/ffmpeg" \
  --engines-py "$f3/engines.py" \
  --hardware-only \
  --require-engines-fix

assert_eq "--require-engines-fix overrides --hardware-only" "1" "$last_rc"
assert_contains "--require-engines-fix fails unpatched engines.py" "engines_py: FAIL" "$last_out"

# --- Fixture 4: Missing engines.py (optional by default, required with --require-engines-fix) ---
run_check \
  --v4l2-dir "$f3/v4l2" \
  --dev-dir "$f3/dev" \
  --v4l2-ctl-bin "$f3/bin/v4l2-ctl" \
  --ffmpeg-bin "$f3/bin/ffmpeg" \
  --engines-py "$f3/nonexistent-engines.py"

assert_eq "missing engines.py is INFO by default" "0" "$last_rc"
assert_contains "missing engines.py prints INFO" "engines_py: INFO (missing=$f3/nonexistent-engines.py)" "$last_out"

run_check \
  --v4l2-dir "$f3/v4l2" \
  --dev-dir "$f3/dev" \
  --v4l2-ctl-bin "$f3/bin/v4l2-ctl" \
  --ffmpeg-bin "$f3/bin/ffmpeg" \
  --engines-py "$f3/nonexistent-engines.py" \
  --require-engines-fix

assert_eq "missing engines.py fails with --require-engines-fix" "1" "$last_rc"
assert_contains "missing engines.py prints FAIL when required" "engines_py: FAIL (missing=$f3/nonexistent-engines.py)" "$last_out"

# --- Fixture 5: engines.py syntax edge cases ---
cat >"$f3/engines-single-quotes.py" <<'PY'
ENCODE_ARGV = [
    'ffmpeg', '-i', CLIP_SOURCE,
    '-pix_fmt',
    'nv12',
    '-c:v', 'h264_v4l2m2m',
    '-f', 'null', '-',
]
PY

run_check \
  --v4l2-dir "$f3/v4l2" --dev-dir "$f3/dev" --v4l2-ctl-bin "$f3/bin/v4l2-ctl" \
  --ffmpeg-bin "$f3/bin/ffmpeg" --engines-py "$f3/engines-single-quotes.py" --no-live-encode

assert_eq "single-quoted multiline -pix_fmt nv12 passes" "0" "$last_rc"
assert_contains "single-quoted engines.py PASS" "engines_py: PASS (path=$f3/engines-single-quotes.py pix_fmt=nv12)" "$last_out"

cat >"$f3/engines-commented.py" <<'PY'
ENCODE_ARGV = [
    "ffmpeg", "-i", CLIP_SOURCE,
    # "-pix_fmt", "nv12",
    "-c:v", "h264_v4l2m2m", "-f", "null", "-",
]
PY

run_check \
  --v4l2-dir "$f3/v4l2" --dev-dir "$f3/dev" --v4l2-ctl-bin "$f3/bin/v4l2-ctl" \
  --ffmpeg-bin "$f3/bin/ffmpeg" --engines-py "$f3/engines-commented.py" --no-live-encode

assert_eq "commented-out -pix_fmt nv12 fails" "1" "$last_rc"
assert_contains "commented-out -pix_fmt nv12 reports missing" "reason=omits_-pix_fmt_nv12" "$last_out"

printf 'OTHER_VAR = 1\n' >"$f3/engines-missing-var.py"
run_check \
  --v4l2-dir "$f3/v4l2" --dev-dir "$f3/dev" --v4l2-ctl-bin "$f3/bin/v4l2-ctl" \
  --ffmpeg-bin "$f3/bin/ffmpeg" --engines-py "$f3/engines-missing-var.py" --no-live-encode

assert_eq "missing ENCODE_ARGV fails" "1" "$last_rc"
assert_contains "missing ENCODE_ARGV reports state" "engines_py: FAIL (path=$f3/engines-missing-var.py state=no_encode_argv)" "$last_out"

# --- Fixture 6: Missing apple-ave V4L2 device ---
f6="$tmp/f6"
mkdir -p "$f6/v4l2/video0" "$f6/v4l2/video13"
printf 'apple-isp\n' >"$f6/v4l2/video0/name"
printf 'avd\n' >"$f6/v4l2/video13/name"

run_check \
  --v4l2-dir "$f6/v4l2" --dev-dir "$f6" \
  --ffmpeg-bin "$f1/bin/ffmpeg" --engines-py "$f1/engines.py"

assert_eq "missing apple-ave exits 1" "1" "$last_rc"
assert_contains "missing apple-ave fails ave_device" "ave_device: FAIL (no apple-ave V4L2 device under $f6/v4l2)" "$last_out"
assert_contains "missing apple-ave skips live encode" "nv12_encode: INFO (skipped=missing_prerequisite)" "$last_out"

# --- Fixture 7: apple-ave lacks NV12 output format ---
make_v4l2_ctl_stub "$f1/bin/v4l2-ctl-no-nv12" no_nv12
run_check \
  --v4l2-dir "$f1/v4l2" --dev-dir "$f1/dev" \
  --v4l2-ctl-bin "$f1/bin/v4l2-ctl-no-nv12" \
  --ffmpeg-bin "$f1/bin/ffmpeg" --engines-py "$f1/engines.py" --no-live-encode

assert_eq "missing NV12 output format exits 1" "1" "$last_rc"
assert_contains "missing NV12 output format fails ave_device" "reason=missing_NV12_output_format" "$last_out"

# --- Fixture 8: Missing ffmpeg and ffmpeg without h264_v4l2m2m ---
run_check \
  --v4l2-dir "$f1/v4l2" --dev-dir "$f1/dev" --v4l2-ctl-bin "$f1/bin/v4l2-ctl" \
  --ffmpeg-bin "$f1/bin/no-such-ffmpeg" --engines-py "$f1/engines.py"

assert_eq "missing ffmpeg exits 1" "1" "$last_rc"
assert_contains "missing ffmpeg fails ffmpeg_encoder" "ffmpeg_encoder: FAIL (missing=$f1/bin/no-such-ffmpeg)" "$last_out"
assert_contains "missing ffmpeg skips live encode" "nv12_encode: INFO (skipped=missing_prerequisite)" "$last_out"

make_ffmpeg_stub "$f1/bin/ffmpeg-no-v4l2" no_encoder
run_check \
  --v4l2-dir "$f1/v4l2" --dev-dir "$f1/dev" --v4l2-ctl-bin "$f1/bin/v4l2-ctl" \
  --ffmpeg-bin "$f1/bin/ffmpeg-no-v4l2" --engines-py "$f1/engines.py"

assert_eq "ffmpeg without h264_v4l2m2m exits 1" "1" "$last_rc"
assert_contains "ffmpeg without h264_v4l2m2m reports unavailable" "reason=encoder_unavailable" "$last_out"

# --- Fixture 9: Live encode failure (exit 234, short frames, bitstream decode error) ---
make_ffmpeg_stub "$f1/bin/ffmpeg-234" fail_234
run_check \
  --v4l2-dir "$f1/v4l2" --dev-dir "$f1/dev" --v4l2-ctl-bin "$f1/bin/v4l2-ctl" \
  --ffmpeg-bin "$f1/bin/ffmpeg-234" --engines-py "$f1/engines.py"

assert_eq "exit 234 encode failure exits 1" "1" "$last_rc"
assert_contains "exit 234 reports rc=234 and pixel format reason" "nv12_encode: FAIL (rc=234 frames=0/30" "$last_out"
assert_contains "exit 234 surfaces Encoder requires nv12 pixel format" "Encoder_requires_nv12_pixel_format." "$last_out"

make_ffmpeg_stub "$f1/bin/ffmpeg-short" short_frames
run_check \
  --v4l2-dir "$f1/v4l2" --dev-dir "$f1/dev" --v4l2-ctl-bin "$f1/bin/v4l2-ctl" \
  --ffmpeg-bin "$f1/bin/ffmpeg-short" --engines-py "$f1/engines.py"

assert_eq "short frames exits 1" "1" "$last_rc"
assert_contains "short frames reports 10/30" "nv12_encode: FAIL (rc=0 frames=10/30" "$last_out"

make_ffmpeg_stub "$f2/bin/ffmpeg-dec-err" decode_error 30 0.150
make_ffprobe_stub "$f2/bin/ffprobe-30" h264 1920 1080 30
run_check \
  --v4l2-dir "$f2/v4l2" --dev-dir "$f2/dev" --v4l2-ctl-bin "$f2/bin/v4l2-ctl" \
  --ffmpeg-bin "$f2/bin/ffmpeg-dec-err" --ffprobe-bin "$f2/bin/ffprobe-30" \
  --engines-py "$f2/engines.py" --verify-bitstream

assert_eq "bitstream decode error exits 1" "1" "$last_rc"
assert_contains "bitstream decode error fails nv12_encode" "nv12_encode: FAIL (frames=30/30 pix_fmt=nv12" "$last_out"
assert_contains "bitstream decode error reports dec_rc=1" "dec_rc=1,dec_err=1" "$last_out"

# --- Fixture 10: --no-live-encode dry run and CLI validation ---
run_check \
  --v4l2-dir "$f1/v4l2" --dev-dir "$f1/dev" --v4l2-ctl-bin "$f1/bin/v4l2-ctl" \
  --ffmpeg-bin "$f1/bin/ffmpeg" --engines-py "$f1/engines.py" --no-live-encode

assert_eq "--no-live-encode exits 0" "0" "$last_rc"
assert_contains "--no-live-encode marks nv12_encode INFO" "nv12_encode: INFO (skipped=no_live_encode seconds=1)" "$last_out"
assert_not_contains "--no-live-encode does not fail" "FAIL" "$last_out"

run_check --seconds 0
assert_eq "--seconds 0 exits 2" "2" "$last_rc"

run_check --unknown-flag
assert_eq "unknown option exits 2" "2" "$last_rc"

printf 'ave-encode-check-test: %d passed, %d failed\n' "$pass" "$fail"
(( fail == 0 ))
