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

  if enc_out=$(bash "$SCRIPT" --crf 18 --preset veryfast --mvrange 512 --refs 5 "$SRC" "$OUT" 2>&1) &&
     [[ -f "$OUT" ]] && grep -q '^OK:' <<<"$enc_out"; then
    ok "synthetic 2-frame re-encode succeeds"
  else
    ng "synthetic 2-frame re-encode failed: $enc_out"
  fi

  codec=$(ffprobe -v error -select_streams v:0 -show_entries stream=codec_name -of default=nw=1:nk=1 "$OUT")
  profile=$(ffprobe -v error -select_streams v:0 -show_entries stream=profile -of default=nw=1:nk=1 "$OUT")
  level=$(ffprobe -v error -select_streams v:0 -show_entries stream=level -of default=nw=1:nk=1 "$OUT")
  frames=$(ffprobe -v error -select_streams v:0 -show_entries stream=nb_frames -of default=nw=1:nk=1 "$OUT")
  csp=$(ffprobe -v error -select_streams v:0 -show_entries stream=color_space -of default=nw=1:nk=1 "$OUT")
  tb=$(ffprobe -v error -select_streams v:0 -show_entries stream=time_base -of default=nw=1:nk=1 "$OUT")
  if [[ "$codec" == "h264" && "$profile" == "High" && "$level" == "60" && "$frames" == "2" && "$csp" == "smpte170m" && "$tb" == "1/12288" ]]; then
    ok "output preserves h264 High level 6.0, 2 frames, smpte170m, time_base 1/12288"
  else
    ng "output metadata mismatch: codec=$codec profile=$profile level=$level frames=$frames csp=$csp tb=$tb"
  fi

  # Same-file / symlink-to-same-file guard must refuse before ffmpeg -y truncates input
  src_size_before=$(stat -L -c %s "$SRC")
  ln -s "$SRC" "$TMP/src-link.mp4"
  if ! bash "$SCRIPT" "$SRC" "$TMP/src-link.mp4" >/dev/null 2>&1 &&
     [[ "$(stat -L -c %s "$SRC")" == "$src_size_before" ]]; then
    ok "rejects same-inode input/output (symlink) without truncating input"
  else
    ng "same-inode input/output guard failed"
  fi

  # Symlinked input reports target file size (stat -L), not symlink path length
  if sym_out=$(bash "$SCRIPT" --crf 18 --preset veryfast --mvrange 512 "$TMP/src-link.mp4" "$TMP/out-sym.mp4" 2>&1) &&
     grep -q "size=${src_size_before}->" <<<"$sym_out"; then
    ok "symlinked input reports target file size via stat -L"
  else
    ng "symlinked input size unexpected (expected ${src_size_before}): $sym_out"
  fi
else
  echo "SKIP: ffmpeg/ffprobe not installed; skipping synthetic encode tests"
fi

# 5. Standalone --verify-avd tests using a stub ffmpeg on PATH
STUB_BIN="$TMP/stub-bin"
VERIFY_TMP="$TMP/verify-tmp"
DUMMY="$TMP/dummy.mp4"
mkdir -p "$STUB_BIN" "$VERIFY_TMP"
: >"$DUMMY"

cat >"$STUB_BIN/ffmpeg" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
out="${@: -1}"
if [[ "${LIBVA_DRIVER_NAME:-}" == "v4l2_request" ]]; then
  printf '%s\n' "${STUB_HW_LOG:-}" >&2
  printf '%s' "${STUB_HW_MD5:-}" >"$out"
  exit "${STUB_HW_RC:-0}"
else
  printf '%s\n' "${STUB_SW_LOG:-}" >&2
  printf '%s' "${STUB_SW_MD5:-}" >"$out"
  exit "${STUB_SW_RC:-0}"
fi
STUB
chmod +x "$STUB_BIN/ffmpeg"

AVD_LOG="libva-v4l2request: decoding H.264 on /dev/video19 [avd]"
MD5_GOOD=$'#format: frame checksums\n0, 0, 0, 1, 100, aaaa\n0, 1, 1, 1, 100, bbbb\n0, 2, 2, 1, 100, cccc\n'
MD5_DIFF=$'#format: frame checksums\n0, 0, 0, 1, 100, aaaa\n0, 1, 1, 1, 100, xxxx\n0, 2, 2, 1, 100, yyyy\n'
MD5_SHORT=$'#format: frame checksums\n0, 0, 0, 1, 100, aaaa\n0, 1, 1, 1, 100, bbbb\n'
MD5_NONNUM=$'#format: frame checksums\n0, 0, 0, 1, 100, aaaa\nbadline\n0, 2, 2, 1, 100, cccc\n'

# 5a. --dry-run is rejected with standalone --verify-avd
if ! PATH="$STUB_BIN:$PATH" TMPDIR="$VERIFY_TMP" \
     bash "$SCRIPT" --dry-run --verify-avd "$DUMMY" >/dev/null 2>&1; then
  ok "--dry-run with standalone --verify-avd is rejected"
else
  ng "--dry-run with standalone --verify-avd should fail"
fi

# 5b. Matching sw/hw framemd5 with [avd] log -> PASS (AVD confirmed) and temp dir cleaned up
if v_out=$(PATH="$STUB_BIN:$PATH" TMPDIR="$VERIFY_TMP" \
     STUB_SW_MD5="$MD5_GOOD" STUB_HW_MD5="$MD5_GOOD" STUB_HW_LOG="$AVD_LOG" \
     bash "$SCRIPT" --verify-avd "$DUMMY" 2>&1) &&
   grep -q 'PASS: .*: 0/3 mismatches (.*\[avd\])' <<<"$v_out" &&
   ! grep -q 'AVD not confirmed' <<<"$v_out" &&
   [[ -z "$(ls -A "$VERIFY_TMP")" ]]; then
  ok "--verify-avd PASS on matching framemd5 with [avd] log and cleans up tmpdir"
else
  ng "--verify-avd PASS case failed: $v_out"
fi

# 5c. 2/3 frame mismatches -> FAIL with count
if v_out=$(PATH="$STUB_BIN:$PATH" TMPDIR="$VERIFY_TMP" \
     STUB_SW_MD5="$MD5_GOOD" STUB_HW_MD5="$MD5_DIFF" STUB_HW_LOG="$AVD_LOG" \
     bash "$SCRIPT" --verify-avd "$DUMMY" 2>&1); then
  ng "--verify-avd mismatch case unexpectedly passed: $v_out"
elif grep -q 'FAIL: .*: 2/3 frame mismatches' <<<"$v_out" &&
     [[ -z "$(ls -A "$VERIFY_TMP")" ]]; then
  ok "--verify-avd FAIL reports 2/3 frame mismatches"
else
  ng "--verify-avd mismatch output unexpected: $v_out"
fi

# 5d. Missing v4l2_request/[avd] log -> refuses software fallback
if v_out=$(PATH="$STUB_BIN:$PATH" TMPDIR="$VERIFY_TMP" \
     STUB_SW_MD5="$MD5_GOOD" STUB_HW_MD5="$MD5_GOOD" STUB_HW_LOG="software fallback" \
     bash "$SCRIPT" --verify-avd "$DUMMY" 2>&1); then
  ng "--verify-avd missing AVD log unexpectedly passed: $v_out"
elif grep -q 'refusing software fallback' <<<"$v_out" &&
     [[ -z "$(ls -A "$VERIFY_TMP")" ]]; then
  ok "--verify-avd FAIL refuses software fallback when AVD log is absent"
else
  ng "--verify-avd missing AVD log output unexpected: $v_out"
fi

# 5e. Non-zero VA-API hardware decode exit -> FAIL
if v_out=$(PATH="$STUB_BIN:$PATH" TMPDIR="$VERIFY_TMP" \
     STUB_SW_MD5="$MD5_GOOD" STUB_HW_MD5="$MD5_GOOD" STUB_HW_LOG="$AVD_LOG" STUB_HW_RC=1 \
     bash "$SCRIPT" --verify-avd "$DUMMY" 2>&1); then
  ng "--verify-avd non-zero hw exit unexpectedly passed: $v_out"
elif grep -q 'VA-API decode exited with status 1' <<<"$v_out" &&
     [[ -z "$(ls -A "$VERIFY_TMP")" ]]; then
  ok "--verify-avd FAIL catches non-zero hardware decode exit"
else
  ng "--verify-avd non-zero hw exit output unexpected: $v_out"
fi

# 5f. Frame count mismatch -> FAIL
if v_out=$(PATH="$STUB_BIN:$PATH" TMPDIR="$VERIFY_TMP" \
     STUB_SW_MD5="$MD5_GOOD" STUB_HW_MD5="$MD5_SHORT" STUB_HW_LOG="$AVD_LOG" \
     bash "$SCRIPT" --verify-avd "$DUMMY" 2>&1); then
  ng "--verify-avd frame count mismatch unexpectedly passed: $v_out"
elif grep -q 'frame count mismatch (sw=3 hw=2' <<<"$v_out" &&
     [[ -z "$(ls -A "$VERIFY_TMP")" ]]; then
  ok "--verify-avd FAIL catches frame count mismatch"
else
  ng "--verify-avd frame count mismatch output unexpected: $v_out"
fi

# 5g. Non-zero software decode exit -> FAIL and cleans up tmpdir (no leak)
if v_out=$(PATH="$STUB_BIN:$PATH" TMPDIR="$VERIFY_TMP" \
     STUB_SW_RC=1 STUB_SW_LOG="Invalid data found when processing input" \
     bash "$SCRIPT" --verify-avd "$DUMMY" 2>&1); then
  ng "--verify-avd non-zero sw exit unexpectedly passed: $v_out"
elif grep -q 'software decode failed (exit 1)' <<<"$v_out" &&
     [[ -z "$(ls -A "$VERIFY_TMP")" ]]; then
  ok "--verify-avd FAIL catches software decode failure and cleans up tmpdir"
else
  ng "--verify-avd non-zero sw exit output unexpected: $v_out (leftover: $(ls -A "$VERIFY_TMP"))"
fi

# 5h. Non-numeric framemd5 difference still fails (cmp -s gates PASS)
if v_out=$(PATH="$STUB_BIN:$PATH" TMPDIR="$VERIFY_TMP" \
     STUB_SW_MD5="$MD5_NONNUM" STUB_HW_MD5="$MD5_GOOD" STUB_HW_LOG="$AVD_LOG" \
     bash "$SCRIPT" --verify-avd "$DUMMY" 2>&1); then
  ng "--verify-avd non-numeric diff unexpectedly passed: $v_out"
elif grep -q 'FAIL: .*: framemd5 output differs' <<<"$v_out" &&
     [[ -z "$(ls -A "$VERIFY_TMP")" ]]; then
  ok "--verify-avd FAIL catches non-numeric framemd5 differences via cmp -s"
else
  ng "--verify-avd non-numeric diff output unexpected: $v_out"
fi

# 5i. Generic VAAPI driver: v4l2-request log without [avd] -> PASS distinctly labeled
GENERIC_VAAPI_LOG="[AVHWDeviceContext @ 0x1] VAAPI driver: v4l2-request"
if v_out=$(PATH="$STUB_BIN:$PATH" TMPDIR="$VERIFY_TMP" \
     STUB_SW_MD5="$MD5_GOOD" STUB_HW_MD5="$MD5_GOOD" STUB_HW_LOG="$GENERIC_VAAPI_LOG" \
     bash "$SCRIPT" --verify-avd "$DUMMY" 2>&1) &&
   grep -q 'PASS: .*: 0/3 mismatches (.*VAAPI driver: v4l2-request; AVD not confirmed in log)' <<<"$v_out" &&
   [[ -z "$(ls -A "$VERIFY_TMP")" ]]; then
  ok "--verify-avd PASS labels generic v4l2-request fallback without [avd] distinctly"
else
  ng "--verify-avd generic v4l2-request fallback output unexpected: $v_out"
fi

echo "Summary: $pass passed, $fail failed"
((fail == 0))
