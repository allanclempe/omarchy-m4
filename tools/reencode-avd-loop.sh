#!/usr/bin/env bash
# Re-encode an H.264 background loop for omacom/omarchy-themes-loops so Apple's
# AVD hardware H.264 decoder (which enforces Level <=5.2 motion-vector bounds:
# +/-2048 H, +/-512 V) decodes every frame bit-identically to software decode.
#
# Preserves resolution, frame count, frame rate, timebase, High profile,
# Level 6.0, yuv420p, colour tags, -an, -movflags +faststart, single keyframe,
# and zero B-frames (as enforced by omarchy-themes-loops's bin/check), while
# capping motion vectors via x264 mvrange=512.
#
# Usage:
#   tools/reencode-avd-loop.sh [options] <input.mp4> <output.mp4>
#   tools/reencode-avd-loop.sh --verify-avd <file.mp4>
#
# Options:
#   --crf <num>       x264 CRF value (default: 17)
#   --preset <name>   x264 preset (default: slow)
#   --mvrange <int>   x264 maximum motion vector range in full-pel (default: 512)
#   --refs <int>      override x264 reference frame count (default: preset's)
#   --dry-run         print probed metadata and ffmpeg command without encoding
#   --verify-avd      run strict VA-API (v4l2_request / AVD) framemd5 check
#                     against software decode; alone takes 1 file, or with
#                     <input> <output> verifies <output> after encoding
#   -h, --help        show this help message

set -euo pipefail

VERIFY_TMPDIR=""
cleanup() {
  if [[ -n "${VERIFY_TMPDIR:-}" ]]; then
    rm -rf -- "$VERIFY_TMPDIR"
    VERIFY_TMPDIR=""
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

usage() {
  sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'
}

die() {
  echo "reencode-avd-loop: $*" >&2
  exit 1
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "missing required command: $1"
}

probe_field() {
  local entry="$1"
  local file="$2"
  ffprobe -v error -select_streams v:0 \
    -show_entries "$entry" \
    -of default=noprint_wrappers=1:nokey=1 "$file" 2>/dev/null | head -n 1 || true
}

verify_avd() {
  local file="$1"
  [[ -f "$file" ]] || die "file not found: $file"
  need_cmd ffmpeg
  need_cmd cmp
  need_cmd diff

  VERIFY_TMPDIR=$(mktemp -d "${TMPDIR:-/tmp}/reencode-avd-verify.XXXXXX")
  local tmpdir="$VERIFY_TMPDIR"

  local sw_md5="$tmpdir/sw.md5"
  local sw_log="$tmpdir/sw.log"
  local hw_md5="$tmpdir/hw.md5"
  local hw_log="$tmpdir/hw.log"

  local sw_rc=0
  ffmpeg -nostdin -y -v error -i "$file" \
    -map 0:v:0 -fps_mode passthrough -pix_fmt nv12 \
    -f framemd5 "$sw_md5" 2>"$sw_log" || sw_rc=$?
  if ((sw_rc != 0)); then
    echo "FAIL: $file: software decode failed (exit $sw_rc)" >&2
    tail -n 10 "$sw_log" >&2 || true
    return 1
  fi

  local hw_rc=0
  LIBVA_DRIVER_NAME=v4l2_request ffmpeg -nostdin -y -v verbose \
    -hwaccel vaapi -hwaccel_output_format vaapi \
    -i "$file" -map 0:v:0 -fps_mode passthrough \
    -vf hwdownload,format=nv12 \
    -f framemd5 "$hw_md5" 2>"$hw_log" || hw_rc=$?

  if ! grep -Eq 'libva-v4l2request:.*\[avd\]|VAAPI driver: v4l2-request' "$hw_log"; then
    echo "FAIL: $file: VA-API v4l2_request/AVD hardware decode was not active (refusing software fallback)" >&2
    tail -n 20 "$hw_log" >&2
    return 1
  fi

  local avd_line
  avd_line=$(grep -m1 -E 'libva-v4l2request: decoding .* \[avd\]' "$hw_log" || \
             grep -m1 -E 'VAAPI driver: v4l2-request' "$hw_log" || true)

  if ((hw_rc != 0)); then
    echo "FAIL: $file: VA-API decode exited with status $hw_rc ($avd_line)" >&2
    grep -E 'failed to allocate|hardware accelerator failed|Decoding error|Decode error rate' "$hw_log" | head -n 5 >&2 || true
    return 1
  fi

  local sw_frames_file="$tmpdir/sw.frames"
  local hw_frames_file="$tmpdir/hw.frames"
  grep -v '^#' "$sw_md5" >"$sw_frames_file" || true
  grep -v '^#' "$hw_md5" >"$hw_frames_file" || true

  local sw_frames hw_frames
  sw_frames=$(( $(wc -l <"$sw_frames_file") ))
  hw_frames=$(( $(wc -l <"$hw_frames_file") ))
  if ((sw_frames == 0 || sw_frames != hw_frames)); then
    echo "FAIL: $file: frame count mismatch (sw=$sw_frames hw=$hw_frames, $avd_line)" >&2
    return 1
  fi

  if cmp -s "$sw_frames_file" "$hw_frames_file"; then
    echo "PASS: $file: 0/$sw_frames mismatches ($avd_line)"
    return 0
  else
    local mismatches
    mismatches=$(diff -u "$sw_frames_file" "$hw_frames_file" | grep -c '^-[0-9]' || true)
    if ((mismatches > 0)); then
      echo "FAIL: $file: $mismatches/$sw_frames frame mismatches ($avd_line)" >&2
    else
      echo "FAIL: $file: framemd5 output differs ($avd_line)" >&2
    fi
    return 1
  fi
}

CRF="17"
PRESET="slow"
MVRANGE="512"
REFS=""
DRY_RUN=0
VERIFY_AVD=0
POSITIONAL=()

while (($# > 0)); do
  case "$1" in
    --crf)
      (($# >= 2)) || die "--crf requires a value"
      CRF="$2"
      shift 2
      ;;
    --preset)
      (($# >= 2)) || die "--preset requires a value"
      PRESET="$2"
      shift 2
      ;;
    --mvrange)
      (($# >= 2)) || die "--mvrange requires a value"
      MVRANGE="$2"
      shift 2
      ;;
    --refs)
      (($# >= 2)) || die "--refs requires a value"
      REFS="$2"
      shift 2
      ;;
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --verify-avd)
      VERIFY_AVD=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      POSITIONAL+=("$@")
      break
      ;;
    -*)
      die "unknown option: $1"
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

[[ "$CRF" =~ ^[0-9]+(\.[0-9]+)?$ ]] || die "invalid --crf value: $CRF"
[[ "$MVRANGE" =~ ^[1-9][0-9]*$ ]] || die "invalid --mvrange value: $MVRANGE"
if [[ -n "$REFS" ]]; then
  [[ "$REFS" =~ ^[1-9][0-9]*$ ]] || die "invalid --refs value: $REFS"
fi

if ((VERIFY_AVD == 1 && ${#POSITIONAL[@]} == 1)); then
  ((DRY_RUN == 0)) || die "--dry-run cannot be used with standalone --verify-avd"
  verify_avd "${POSITIONAL[0]}"
  exit $?
fi

if ((${#POSITIONAL[@]} != 2)); then
  usage >&2
  die "expected <input.mp4> <output.mp4> (or --verify-avd <file.mp4>)"
fi

INPUT="${POSITIONAL[0]}"
OUTPUT="${POSITIONAL[1]}"

[[ -f "$INPUT" ]] || die "input file not found: $INPUT"
[[ -e "$OUTPUT" && "$INPUT" -ef "$OUTPUT" ]] && die "input and output refer to the same file: $OUTPUT"
need_cmd ffmpeg
need_cmd ffprobe

color_range=$(probe_field stream=color_range "$INPUT")
color_space=$(probe_field stream=color_space "$INPUT")
color_trc=$(probe_field stream=color_transfer "$INPUT")
color_primaries=$(probe_field stream=color_primaries "$INPUT")
time_base=$(probe_field stream=time_base "$INPUT")
in_frames=$(probe_field stream=nb_frames "$INPUT")

timescale=""
if [[ "$time_base" =~ ^1/([1-9][0-9]*)$ ]]; then
  timescale="${BASH_REMATCH[1]}"
elif [[ -n "$time_base" && "$time_base" != "unknown" ]]; then
  echo "reencode-avd-loop: warning: non-1/N input time_base ($time_base) cannot be passed to -video_track_timescale" >&2
fi

x264_params="bframes=0:keyint=infinite:scenecut=0:mvrange=${MVRANGE}"
if [[ -n "$REFS" ]]; then
  x264_params="${x264_params}:ref=${REFS}"
fi

cmd=(
  ffmpeg -nostdin -y -v warning
  -i "$INPUT"
  -map 0:v:0 -an
  -c:v libx264 -preset "$PRESET" -crf "$CRF"
  -profile:v high -level:v 6.0 -pix_fmt yuv420p
)

[[ -n "$color_range" && "$color_range" != "unknown" ]] && cmd+=(-color_range "$color_range")
[[ -n "$color_space" && "$color_space" != "unknown" ]] && cmd+=(-colorspace "$color_space")
[[ -n "$color_trc" && "$color_trc" != "unknown" ]] && cmd+=(-color_trc "$color_trc")
[[ -n "$color_primaries" && "$color_primaries" != "unknown" ]] && cmd+=(-color_primaries "$color_primaries")
[[ -n "$timescale" ]] && cmd+=(-video_track_timescale "$timescale")

cmd+=(
  -x264-params "$x264_params"
  -movflags +faststart
  "$OUTPUT"
)

if ((DRY_RUN == 1)); then
  printf 'input: %s (frames=%s time_base=%s color=%s/%s/%s/%s)\n' \
    "$INPUT" "${in_frames:-unknown}" "${time_base:-unknown}" \
    "${color_range:-unset}" "${color_space:-unset}" "${color_trc:-unset}" "${color_primaries:-unset}"
  printf 'cmd:'
  printf ' %q' "${cmd[@]}"
  printf '\n'
  exit 0
fi

mkdir -p "$(dirname "$OUTPUT")"
"${cmd[@]}"

# Verify omarchy-themes-loops bin/check structural invariants on the output.
out_frames=$(probe_field stream=nb_frames "$OUTPUT")
if [[ -n "$in_frames" && "$in_frames" =~ ^[1-9][0-9]*$ && "$out_frames" != "$in_frames" ]]; then
  die "output frame count ($out_frames) != input frame count ($in_frames)"
fi

out_codec=$(probe_field stream=codec_name "$OUTPUT")
out_profile=$(probe_field stream=profile "$OUTPUT")
out_level=$(probe_field stream=level "$OUTPUT")
out_pix_fmt=$(probe_field stream=pix_fmt "$OUTPUT")
[[ "$out_codec" == "h264" ]] || die "expected h264 codec, got ${out_codec:-unset}"
case "$out_profile" in
  High|Main|Baseline|"Constrained Baseline") ;;
  *) die "expected H.264 8-bit profile (<=High), got ${out_profile:-unset}" ;;
esac
[[ "$out_level" == "60" ]] || die "expected H.264 level 6.0 (60), got ${out_level:-unset}"
[[ "$out_pix_fmt" == "yuv420p" ]] || die "expected yuv420p, got ${out_pix_fmt:-unset}"

if [[ -n "$timescale" ]]; then
  out_time_base=$(probe_field stream=time_base "$OUTPUT")
  [[ "$out_time_base" == "1/${timescale}" ]] || die "output time_base ($out_time_base) != expected 1/${timescale}"
fi
if [[ -n "$color_range" && "$color_range" != "unknown" ]]; then
  out_color_range=$(probe_field stream=color_range "$OUTPUT")
  [[ "$out_color_range" == "$color_range" ]] || die "output color_range ($out_color_range) != input ($color_range)"
fi
if [[ -n "$color_space" && "$color_space" != "unknown" ]]; then
  out_color_space=$(probe_field stream=color_space "$OUTPUT")
  [[ "$out_color_space" == "$color_space" ]] || die "output color_space ($out_color_space) != input ($color_space)"
fi
if [[ -n "$color_trc" && "$color_trc" != "unknown" ]]; then
  out_color_trc=$(probe_field stream=color_transfer "$OUTPUT")
  [[ "$out_color_trc" == "$color_trc" ]] || die "output color_transfer ($out_color_trc) != input ($color_trc)"
fi
if [[ -n "$color_primaries" && "$color_primaries" != "unknown" ]]; then
  out_color_primaries=$(probe_field stream=color_primaries "$OUTPUT")
  [[ "$out_color_primaries" == "$color_primaries" ]] || die "output color_primaries ($out_color_primaries) != input ($color_primaries)"
fi

pictures=$(ffprobe -v error -select_streams v:0 \
  -show_entries frame=key_frame,pict_type \
  -of default=noprint_wrappers=1 "$OUTPUT")
keyframes=$(grep -c '^key_frame=1$' <<<"$pictures" || true)
((keyframes == 1)) || die "expected 1 keyframe, got $keyframes"
! grep -q '^pict_type=B$' <<<"$pictures" || die "output contains B-frames"

in_size=$(stat -L -c %s "$INPUT")
out_size=$(stat -L -c %s "$OUTPUT")
ratio=$(awk -v o="$in_size" -v c="$out_size" 'BEGIN { printf "%.3f", c/o }')
sha=$(sha256sum "$OUTPUT" | awk '{print $1}')
printf 'OK: %s -> %s (frames=%s size=%d->%d ratio=%sx sha256=%s)\n' \
  "$INPUT" "$OUTPUT" "${out_frames:-?}" "$in_size" "$out_size" "$ratio" "$sha"

if ((VERIFY_AVD == 1)); then
  verify_avd "$OUTPUT"
fi
