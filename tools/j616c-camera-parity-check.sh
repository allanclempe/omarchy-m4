#!/bin/bash
# Read-only diagnostic check for J616c (MacBook Pro 16" M4 Max) camera parity
# with macOS 27.2 (OMS-100):
#   1. ISP tuning setfile (isp_2224_01XX.dat) and ANE MLVNR networks (ispane-j616c.afpp)
#   2. ISP sysfs sensor identification (imx958-uw) and factory lens distortion_data
#   3. Hardware AVE MCTF V4L2 M2M device and lossless scaler support
#   4. PipeWire aurora-camera-denoise (AVE backend, imx958-uw/j616c profile, raw-node hide)
#   5. Chromium/Brave/Chrome WebRtcPipeWireCamera flags
#
# Never runs sudo and never modifies installed files, packages, or browser configs.
#
# Usage:
#   bash tools/j616c-camera-parity-check.sh \
#     [--firmware-dir PATH] [--isp-sysfs PATH] [--v4l2-dir PATH] \
#     [--boards-conf PATH] [--backend-dir PATH] [--wp-dir PATH] \
#     [--config-dir PATH] [--v4l2-ctl-bin PATH] [--no-live-check] \
#     [--require-mctf] [--require-distortion] [--require-desk-view]
#
# Exit codes:
#   0  all required checks pass
#   1  one or more required checks failed
#   2  usage error
set -euo pipefail

firmware_dir=${CAM_FIRMWARE_DIR:-/usr/lib/firmware/apple}
isp_sysfs=${CAM_ISP_SYSFS:-/sys/devices/platform/580000000.isp}
v4l2_dir=${CAM_V4L2_DIR:-/sys/class/video4linux}
boards_conf=${CAM_BOARDS_CONF:-/usr/share/aurora-camera-denoise/boards.conf}
backend_dir=${CAM_BACKEND_DIR:-/usr/lib/aurora-camera-denoise}
wp_dir=${CAM_WP_DIR:-/usr/share/wireplumber}
config_dir=${CAM_CONFIG_DIR:-${HOME:-/root}/.config}
v4l2_ctl_bin=${V4L2_CTL_BIN:-v4l2-ctl}
no_live_check=0
require_mctf=0
require_distortion=0
require_desk_view=0

usage() {
  cat >&2 <<'EOF'
usage: j616c-camera-parity-check.sh [--firmware-dir PATH] [--isp-sysfs PATH]
         [--v4l2-dir PATH] [--boards-conf PATH] [--backend-dir PATH]
         [--wp-dir PATH] [--config-dir PATH] [--v4l2-ctl-bin PATH]
         [--no-live-check] [--require-mctf] [--require-distortion]
         [--require-desk-view]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --firmware-dir) (($# >= 2)) || usage; firmware_dir=$2; shift ;;
    --isp-sysfs) (($# >= 2)) || usage; isp_sysfs=$2; shift ;;
    --v4l2-dir) (($# >= 2)) || usage; v4l2_dir=$2; shift ;;
    --boards-conf) (($# >= 2)) || usage; boards_conf=$2; shift ;;
    --backend-dir) (($# >= 2)) || usage; backend_dir=$2; shift ;;
    --wp-dir) (($# >= 2)) || usage; wp_dir=$2; shift ;;
    --config-dir) (($# >= 2)) || usage; config_dir=$2; shift ;;
    --v4l2-ctl-bin) (($# >= 2)) || usage; v4l2_ctl_bin=$2; shift ;;
    --no-live-check) no_live_check=1 ;;
    --require-mctf) require_mctf=1 ;;
    --require-distortion) require_distortion=1 ;;
    --require-desk-view) require_desk_view=1 ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
  shift
done

pass_count=0
warn_count=0
fail_count=0

pass() {
  printf 'PASS  %s\n' "$1"
  pass_count=$((pass_count + 1))
}

warn() {
  printf 'WARN  %s\n' "$1"
  warn_count=$((warn_count + 1))
}

fail() {
  printf 'FAIL  %s\n' "$1"
  fail_count=$((fail_count + 1))
}

# 1. Firmware: setfile + ANE MLVNR networks
setfile="$firmware_dir/isp_2224_01XX.dat"
if [[ -f $setfile && -s $setfile ]]; then
  setfile_sz=$(wc -c < "$setfile")
  pass "ISP setfile present: $setfile (${setfile_sz} bytes)"
else
  fail "ISP setfile missing or empty: $setfile"
fi

afpp="$firmware_dir/ispane-j616c.afpp"
if [[ -f $afpp && -s $afpp ]]; then
  afpp_sz=$(wc -c < "$afpp")
  pass "ISP-ANE MLVNR network file present: $afpp (${afpp_sz} bytes)"
else
  fail "ISP-ANE MLVNR network file missing: $afpp (ISP runs without ANE MLVNR)"
fi

# 2. ISP sysfs: sensor + distortion_data
sensor_file="$isp_sysfs/sensor"
if [[ -r $sensor_file ]]; then
  sensor=$(tr -d '\r\n' < "$sensor_file")
  if [[ $sensor == "imx958-uw" ]]; then
    pass "ISP sysfs sensor: $sensor"
  else
    fail "ISP sysfs sensor unexpected: '${sensor}' (expected imx958-uw)"
  fi
else
  fail "ISP sysfs sensor file missing: $sensor_file"
fi

dist_file="$isp_sysfs/distortion_data"
if [[ -r $dist_file ]]; then
  dist_sz=$(wc -c < "$dist_file" 2>/dev/null || echo 0)
  if [[ $dist_sz -eq 4376 ]]; then
    pass "ISP factory lens distortion_data readable (${dist_sz} bytes)"
  elif ((require_distortion)); then
    fail "ISP distortion_data unexpected size: ${dist_sz} (expected 4376)"
  else
    warn "ISP distortion_data unexpected size: ${dist_sz} (expected 4376)"
  fi
else
  if ((require_distortion)); then
    fail "ISP distortion_data missing: $dist_file"
  else
    warn "ISP distortion_data not exposed by running kernel (needs aurora-silicon/linux#5687)"
  fi
fi

# 3. V4L2 devices: main ISP capture, Desk View, AVE MCTF, scaler
isp_node=""
desk_node=""
mctf_node=""
scaler_node=""

if [[ -d $v4l2_dir ]]; then
  for node in "$v4l2_dir"/video*; do
    [[ -d $node && -r "$node/name" ]] || continue
    name=$(tr -d '\r\n' < "$node/name")
    dev="/dev/$(basename "$node")"
    case $name in
      *"Desk View"*)
        [[ -n $desk_node ]] || desk_node=$dev
        ;;
      "apple-ave-mctf"|"Apple AVE MCTF")
        [[ -n $mctf_node ]] || mctf_node=$dev
        ;;
      *"scaler"*|*"Scaler"*)
        [[ -n $scaler_node ]] || scaler_node=$dev
        ;;
      *"apple-isp"*|*"FaceTime"*|*"MacBook Pro Camera"*|*"Apple ISP"*)
        [[ -n $isp_node ]] || isp_node=$dev
        ;;
    esac
  done
fi

if [[ -n $isp_node ]]; then
  pass "ISP V4L2 capture node present: $isp_node"
else
  fail "No Apple ISP V4L2 capture node found under $v4l2_dir"
fi

if [[ -n $desk_node ]]; then
  pass "ISP Desk View V4L2 node present: $desk_node"
elif ((require_desk_view)); then
  fail "ISP Desk View V4L2 node missing under $v4l2_dir"
else
  warn "ISP Desk View V4L2 node not present (T6041 26B123 firmware currently rejects 0x0a42 TILE_GDC_ENABLE)"
fi

if [[ -n $mctf_node ]]; then
  pass "Hardware AVE MCTF V4L2 node present: $mctf_node"
elif ((require_mctf)); then
  fail "Hardware AVE MCTF V4L2 node missing under $v4l2_dir"
else
  warn "Hardware AVE MCTF V4L2 node not present (needs aurora-silicon/linux#5685)"
fi

if [[ -n $scaler_node ]]; then
  pass "Apple scaler/CSC V4L2 node present: $scaler_node"
else
  warn "No Apple scaler/CSC V4L2 node found under $v4l2_dir"
fi

# 4. Userspace aurora-camera-denoise + WirePlumber rules
if [[ -f "$backend_dir/cdn-backend-ave.so" ]]; then
  pass "aurora-camera-denoise AVE MCTF backend present: $backend_dir/cdn-backend-ave.so"
else
  fail "aurora-camera-denoise AVE MCTF backend missing: $backend_dir/cdn-backend-ave.so"
fi

if [[ -r $boards_conf ]]; then
  if grep -qE '^\[(sensor:imx958-uw|apple,j616c)\]$' "$boards_conf"; then
    pass "boards.conf has IMX958/J616c profile: $boards_conf"
  else
    fail "boards.conf lacks [sensor:imx958-uw] and [apple,j616c]: $boards_conf"
  fi
else
  fail "boards.conf missing: $boards_conf"
fi

if [[ -f "$wp_dir/wireplumber.conf.d/99-aurora-camera-denoise.conf" &&
      -f "$wp_dir/scripts/node/aurora-hide-raw-camera.lua" ]]; then
  pass "WirePlumber raw-camera hiding rules installed under $wp_dir"
else
  warn "WirePlumber raw-camera hiding rules missing (upgrade aurora-camera-denoise >= 0.1.0-14)"
fi

# 5. Browser WebRtcPipeWireCamera flags
browser_checked=0
for fname in brave-flags.conf chrome-flags.conf chromium-flags.conf; do
  fpath="$config_dir/$fname"
  [[ -f $fpath ]] || continue
  browser_checked=$((browser_checked + 1))
  if grep -q 'WebRtcPipeWireCamera' "$fpath"; then
    pass "Browser PipeWire camera enabled in $fpath"
  else
    fail "WebRtcPipeWireCamera missing in $fpath (browser bypasses PipeWire denoised camera)"
  fi
done
if ((browser_checked == 0)); then
  warn "No Chromium-family flags files found under $config_dir"
fi

# 6. Optional live v4l2-ctl format/fps check (read-only query, no writes)
if (( ! no_live_check )) && [[ -n $isp_node ]] && command -v "$v4l2_ctl_bin" >/dev/null 2>&1; then
  fmts=$("$v4l2_ctl_bin" -d "$isp_node" --list-formats-ext 2>/dev/null || true)
  if grep -q '1920x1080' <<< "$fmts"; then
    pass "ISP advertises 1920x1080 NV12 on $isp_node"
  else
    fail "ISP does not advertise 1920x1080 on $isp_node"
  fi
  if grep -q '3040x2880' <<< "$fmts"; then
    pass "ISP advertises uncropped 3040x2880 active frame on $isp_node"
  else
    warn "ISP does not advertise uncropped 3040x2880 frame on $isp_node"
  fi
  if grep -q '60.000 fps' <<< "$fmts"; then
    pass "ISP advertises 60 fps mode on $isp_node"
  else
    warn "ISP does not advertise 60 fps mode on $isp_node"
  fi
fi

printf '\nSummary: %d passed, %d warnings, %d failed\n' "$pass_count" "$warn_count" "$fail_count"
((fail_count == 0))
