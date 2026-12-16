#!/usr/bin/env bash
# Offline tests for tools/reencode-avd-loop.sh (no Apple Silicon hardware needed).

set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SCRIPT="$ROOT/tools/reencode-avd-loop.sh"

pass=0
fail=0

ok() {
  echo "PASS: $1"
  pass=$((pass + 1))
}

ng() {
  echo "FAIL: $1" >&2
  fail=$((fail + 1))
}

TMP=$(mktemp -d "${TMPDIR:-/tmp}/reencode-avd-loop-test.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

# 1. Syntax check
if bash -n "$SCRIPT"; then
  ok "bash -n syntax check"
else
  ng "bash -n syntax check"
fi

# 2. --help exits 0 and prints usage
if help_out=$(bash "$SCRIPT" --help 2>&1) && grep -q -- '--mvrange' <<<"$help_out" && grep -q -- '--verify-avd' <<<"$help_out"; then
  ok "--help prints usage"
else
  ng "--help prints usage"
fi

# 3. Argument validation rejects bad flags / missing args / non-numeric mvrange
if ! bash "$SCRIPT" >/dev/null 2>&1; then
  ok "rejects missing positional args"
else
  ng "rejects missing positional args"
fi

if ! bash "$SCRIPT" --unknown-flag foo bar >/dev/null 2>&1; then
  ok "rejects unknown option"
else
  ng "rejects unknown option"
fi

if ! bash "$SCRIPT" --mvrange abc foo bar >/dev/null 2>&1; then
  ok "rejects non-numeric --mvrange"
else
  ng "rejects non-numeric --mvrange"
fi

if ! bash "$SCRIPT" --crf nope foo bar >/dev/null 2>&1; then
  ok "rejects non-numeric --crf"
else
  ng "rejects non-numeric --crf"
fi

if ! bash "$SCRIPT" --refs 0 foo bar >/dev/null 2>&1; then
  ok "rejects zero --refs"
else
  ng "rejects zero --refs"
fi

if ! bash "$SCRIPT" "$TMP/does-not-exist.mp4" "$TMP/out.mp4" >/dev/null 2>&1; then
  ok "rejects missing input file"
else
  ng "rejects missing input file"
fi

# 4. Synthetic 2-frame encode + dry-run test when ffmpeg/ffprobe are available
if command -v ffmpeg >/dev/null 2>&1 && command -v ffprobe >/dev/null 2>&1; then
  SRC="$TMP/src.mp4"
  OUT="$TMP/out.mp4"

  ffmpeg -nostdin -y -v error \
    -f lavfi -i testsrc2=size=320x240:rate=24:duration=0.084 \
    -frames:v 2 -pix_fmt yuv420p \
    -c:v libx264 -preset ultrafast -crf 20 \
    -color_range tv -colorspace smpte170m -color_trc smpte170m -color_primaries smpte170m \
    -video_track_timescale 12288 \
    -movflags +faststart \
    "$SRC"

  if dry_out=$(bash "$SCRIPT" --dry-run --crf 18 --preset slow --mvrange 512 --refs 5 "$SRC" "$OUT" 2>&1) &&
     grep -q 'mvrange=512:ref=5' <<<"$dry_out" &&
     grep -q -- '-video_track_timescale 12288' <<<"$dry_out" &&
     grep -q -- '-colorspace smpte170m' <<<"$dry_out" &&
     [[ ! -e "$OUT" ]]; then
    ok "--dry-run probes metadata and prints ffmpeg command without writing output"
  else
    ng "--dry-run output unexpected: $dry_out"
  fi

  if enc_out=$(bash "$SCRIPT" --crf 18 --preset ultrafast --mvrange 512 --refs 5 "$SRC" "$OUT" 2>&1) &&
     [[ -f "$OUT" ]] && grep -q '^OK:' <<<"$enc_out"; then
    ok "synthetic 2-frame re-encode succeeds"
  else
    ng "synthetic 2-frame re-encode failed: $enc_out"
  fi

  codec=$(ffprobe -v error -select_streams v:0 -show_entries stream=codec_name -of default=nw=1:nk=1 "$OUT")
  level=$(ffprobe -v error -select_streams v:0 -show_entries stream=level -of default=nw=1:nk=1 "$OUT")
  frames=$(ffprobe -v error -select_streams v:0 -show_entries stream=nb_frames -of default=nw=1:nk=1 "$OUT")
  csp=$(ffprobe -v error -select_streams v:0 -show_entries stream=color_space -of default=nw=1:nk=1 "$OUT")
  tb=$(ffprobe -v error -select_streams v:0 -show_entries stream=time_base -of default=nw=1:nk=1 "$OUT")
  if [[ "$codec" == "h264" && "$level" == "60" && "$frames" == "2" && "$csp" == "smpte170m" && "$tb" == "1/12288" ]]; then
    ok "output preserves h264 level 6.0, 2 frames, smpte170m, time_base 1/12288"
  else
    ng "output metadata mismatch: codec=$codec level=$level frames=$frames csp=$csp tb=$tb"
  fi
else
  echo "SKIP: ffmpeg/ffprobe not installed; skipping synthetic encode tests"
fi

echo "Summary: $pass passed, $fail failed"
((fail == 0))
