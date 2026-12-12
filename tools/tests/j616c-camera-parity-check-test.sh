#!/bin/bash
# Offline tests for tools/j616c-camera-parity-check.sh (OMS-100).
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CHECK="$ROOT/tools/j616c-camera-parity-check.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

make_fixture() {
  local base=$1
  mkdir -p \
    "$base/fw" \
    "$base/isp" \
    "$base/v4l2/video0" \
    "$base/v4l2/video1" \
    "$base/v4l2/video10" \
    "$base/v4l2/video12" \
    "$base/denoise" \
    "$base/wp/wireplumber.conf.d" \
    "$base/wp/scripts/node" \
    "$base/config" \
    "$base/bin"

  printf 'setfile' > "$base/fw/isp_2224_01XX.dat"
  printf 'afpp' > "$base/fw/ispane-j616c.afpp"
  printf 'imx958-uw\n' > "$base/isp/sensor"
  dd if=/dev/zero of="$base/isp/distortion_data" bs=4376 count=1 2>/dev/null

  printf 'apple-isp\n' > "$base/v4l2/video0/name"
  printf 'MacBook Pro Camera (Desk View)\n' > "$base/v4l2/video1/name"
  printf 'apple-ave-mctf\n' > "$base/v4l2/video10/name"
  printf 'Apple scaler/CSC\n' > "$base/v4l2/video12/name"

  touch "$base/denoise/cdn-backend-ave.so"
  cat > "$base/denoise/boards.conf" <<'EOF'
[sensor:imx958-uw]
enter-gain = 3584
EOF
  touch "$base/wp/wireplumber.conf.d/99-aurora-camera-denoise.conf"
  touch "$base/wp/scripts/node/aurora-hide-raw-camera.lua"
  printf -- '--enable-features=OverlayScrollbar,WebRtcPipeWireCamera\n' > "$base/config/brave-flags.conf"

  cat > "$base/bin/v4l2-ctl" <<'EOF'
#!/bin/bash
cat <<'OUT'
	Size: Discrete 1920x1080
		Interval: Discrete 0.033s (30.000 fps)
		Interval: Discrete 0.017s (60.000 fps)
	Size: Discrete 3040x2880
		Interval: Discrete 0.033s (30.000 fps)
OUT
EOF
  chmod +x "$base/bin/v4l2-ctl"
}

run_check() {
  local base=$1
  shift
  bash "$CHECK" \
    --firmware-dir "$base/fw" \
    --isp-sysfs "$base/isp" \
    --v4l2-dir "$base/v4l2" \
    --boards-conf "$base/denoise/boards.conf" \
    --backend-dir "$base/denoise" \
    --wp-dir "$base/wp" \
    --config-dir "$base/config" \
    --v4l2-ctl-bin "$base/bin/v4l2-ctl" \
    "$@"
}

# Case 1: Full parity stack passes with 0 warnings and 0 failures
make_fixture "$TMP/full"
out=$(run_check "$TMP/full" --require-mctf --require-distortion --require-desk-view)
grep -q 'Summary: .*, 0 warnings, 0 failed' <<< "$out" || {
  echo "FAIL case 1: expected 0 warnings 0 failed, got:" >&2
  echo "$out" >&2
  exit 1
}

# Case 2: Missing ispane-j616c.afpp fails
make_fixture "$TMP/no-afpp"
rm -f "$TMP/no-afpp/fw/ispane-j616c.afpp"
if out=$(run_check "$TMP/no-afpp"); then
  echo "FAIL case 2: missing afpp should have failed" >&2
  exit 1
fi
grep -q 'FAIL  ISP-ANE MLVNR network file missing' <<< "$out" || {
  echo "FAIL case 2: missing expected message" >&2
  exit 1
}

# Case 3: Missing WebRtcPipeWireCamera fails
make_fixture "$TMP/no-flag"
printf -- '--enable-features=OverlayScrollbar\n' > "$TMP/no-flag/config/chrome-flags.conf"
if out=$(run_check "$TMP/no-flag"); then
  echo "FAIL case 3: missing WebRtcPipeWireCamera should have failed" >&2
  exit 1
fi
grep -q 'FAIL  WebRtcPipeWireCamera missing in .*chrome-flags.conf' <<< "$out" || {
  echo "FAIL case 3: missing expected browser flag failure" >&2
  exit 1
}

# Case 4: Missing MCTF & distortion & Desk View warn by default, fail with --require-*
make_fixture "$TMP/stock"
rm -rf "$TMP/stock/v4l2/video10" "$TMP/stock/v4l2/video1" "$TMP/stock/isp/distortion_data"
out=$(run_check "$TMP/stock")
grep -q 'Summary: .*, 3 warnings, 0 failed' <<< "$out" || {
  echo "FAIL case 4a: expected 3 warnings 0 failed, got:" >&2
  echo "$out" >&2
  exit 1
}
if out=$(run_check "$TMP/stock" --require-mctf --require-distortion --require-desk-view); then
  echo "FAIL case 4b: --require-* should fail when optional hardware features absent" >&2
  exit 1
fi
grep -q 'Summary: .*, 0 warnings, 3 failed' <<< "$out" || {
  echo "FAIL case 4b: expected 3 failures, got:" >&2
  echo "$out" >&2
  exit 1
}

# Case 5: Stale boards.conf lacking imx958-uw and j616c fails
make_fixture "$TMP/stale-boards"
printf '[apple,j616s]\nenter-gain = 3584\n' > "$TMP/stale-boards/denoise/boards.conf"
if out=$(run_check "$TMP/stale-boards"); then
  echo "FAIL case 5: stale boards.conf should have failed" >&2
  exit 1
fi
grep -q 'FAIL  boards.conf lacks \[sensor:imx958-uw\] and \[apple,j616c\]' <<< "$out" || {
  echo "FAIL case 5: missing expected boards.conf failure" >&2
  exit 1
}

echo "PASS: all 5 j616c-camera-parity-check offline test cases passed"
