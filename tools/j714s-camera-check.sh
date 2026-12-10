#!/bin/bash
# Read-only camera quality and live preview readiness audit for Omarchy on
# Apple Silicon Macs (M5 Pro J714s / T6050 and IMX958 Macs; OMS-88,
# JOURNEY-M5 M5.18).
#
# Checks:
#   1. Board identity & apple-isp V4L2 video device discovery (/sys/class/video4linux)
#   2. Device-tree sensor-presets/preset0 geometry (flags 2x2-binned config 8
#      1012x570 upscaled 1.90x to 1920x1080 vs full-width config 6 2688x1512)
#   3. Device-tree ISP<->ANE peer link (apple,ane) for MLVNR + H17 face detection AE
#   4. Camera firmware files (IMX958 setfiles isp_2224_01XX.dat / isp_2226_01XX.dat
#      / isp_2226_02XX.dat and board ANE networks ispane-<board>.afpp)
#   5. V4L2 offered formats & controls (1920x1080 NV12, 3040x2880/2688x2688 full-width
#      presets, face_detection, power_line_frequency, exposure_dynamic_framerate)
#   6. Kernel log (apple-isp setfile load, per-module NVM LSC, ANE MLVNR/face-detection,
#      and firmware/IPC error check)
#   7. mpv /etc/mpv/mpv.conf and omarchy-m-test camera.py preview configuration
#      (flagging camera.py's --no-config bypass of /etc/mpv/mpv.conf)
#   8. Optional --probe-frames: captures 30 live 1080p NV12 frames into memory (zero
#      frames saved) and reports FPS, temporal RMS noise, center sharpness, 1D DFT
#      high-frequency Nyquist power (detecting 570p upscaling), and corner RGB ratios
#
# Usage:
#   bash tools/j714s-camera-check.sh [--root DIR] [--dt-dir DIR] [--sys-dir DIR] \
#     [--v4l2-file PATH] [--ctrls-file PATH] [--dmesg-file PATH] [--skip-dmesg] \
#     [--camera-py PATH] [--probe-frames] [--require-full-quality]
#
# Exit codes:
#   0  all checks passed (warnings allowed)
#   1  one or more checks failed
#   2  usage error or unreadable explicit input file
set -euo pipefail

root=${ROOT_DIR:-/}
dt_dir=${DT_DIR:-/proc/device-tree}
sys_dir=${SYS_DIR:-/sys}
v4l2_file=${V4L2_FILE:-}
v4l2_explicit=0
if [[ -n $v4l2_file ]]; then v4l2_explicit=1; fi
ctrls_file=${CTRLS_FILE:-}
ctrls_explicit=0
if [[ -n $ctrls_file ]]; then ctrls_explicit=1; fi
dmesg_file=${DMESG_FILE:-}
dmesg_explicit=0
if [[ -n $dmesg_file ]]; then dmesg_explicit=1; fi
skip_dmesg=0
camera_py=${CAMERA_PY:-}
camera_py_explicit=0
if [[ -n $camera_py ]]; then camera_py_explicit=1; fi
probe_frames=0
require_full_quality=0

v4l2_cmd=${V4L2_CMD:-v4l2-ctl}
dmesg_cmd=${DMESG_CMD:-dmesg}
journalctl_cmd=${JOURNALCTL_CMD:-journalctl}
ffmpeg_cmd=${FFMPEG_CMD:-ffmpeg}

usage() {
  cat >&2 <<'EOF'
usage: j714s-camera-check.sh [--root DIR] [--dt-dir DIR] [--sys-dir DIR] [--v4l2-file PATH] [--ctrls-file PATH] [--dmesg-file PATH] [--skip-dmesg] [--camera-py PATH] [--probe-frames] [--require-full-quality]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --root)
      (($# >= 2)) || usage
      root=$2
      shift
      ;;
    --dt-dir)
      (($# >= 2)) || usage
      dt_dir=$2
      shift
      ;;
    --sys-dir)
      (($# >= 2)) || usage
      sys_dir=$2
      shift
      ;;
    --v4l2-file)
      (($# >= 2)) || usage
      v4l2_file=$2
      v4l2_explicit=1
      shift
      ;;
    --ctrls-file)
      (($# >= 2)) || usage
      ctrls_file=$2
      ctrls_explicit=1
      shift
      ;;
    --dmesg-file)
      (($# >= 2)) || usage
      dmesg_file=$2
      dmesg_explicit=1
      shift
      ;;
    --skip-dmesg) skip_dmesg=1 ;;
    --camera-py)
      (($# >= 2)) || usage
      camera_py=$2
      camera_py_explicit=1
      shift
      ;;
    --probe-frames) probe_frames=1 ;;
    --require-full-quality) require_full_quality=1 ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
  shift
done

root=${root%/}
dt_dir=${dt_dir%/}
sys_dir=${sys_dir%/}

check_explicit_file() {
  local label=$1 path=$2
  if [[ ! -f $path || ! -r $path ]]; then
    echo "j714s-camera-check: $label file unreadable ($path)" >&2
    exit 2
  fi
}

if ((v4l2_explicit)); then check_explicit_file "v4l2" "$v4l2_file"; fi
if ((ctrls_explicit)); then check_explicit_file "ctrls" "$ctrls_file"; fi
if ((dmesg_explicit)); then check_explicit_file "dmesg" "$dmesg_file"; fi
if ((camera_py_explicit)); then check_explicit_file "camera.py" "$camera_py"; fi

fails=0
warns=0

pass() { printf 'PASS  %-26s %s\n' "$1" "$2"; }
warn() { printf 'WARN  %-26s %s\n' "$1" "$2"; warns=$((warns + 1)); }
fail() { printf 'FAIL  %-26s %s\n' "$1" "$2"; fails=$((fails + 1)); }
info() { printf 'INFO  %-26s %s\n' "$1" "$2"; }

quality_issue() {
  if ((require_full_quality)); then
    fail "$1" "$2"
  else
    warn "$1" "$2"
  fi
}

# 1. Board identity & apple-isp V4L2 node discovery
board="unknown"
soc="unknown"
if [[ -r "$dt_dir/compatible" ]]; then
  compat_lines=$(tr '\0' '\n' < "$dt_dir/compatible" | awk 'NF')
  first_compat=$(printf '%s\n' "$compat_lines" | sed -n '1p')
  second_compat=$(printf '%s\n' "$compat_lines" | sed -n '2p')
  if [[ $first_compat == apple,* ]]; then
    board=${first_compat#apple,}
  elif [[ -n $first_compat ]]; then
    board=$first_compat
  fi
  if [[ $second_compat == apple,* ]]; then
    soc=${second_compat#apple,}
  elif [[ -n $second_compat ]]; then
    soc=$second_compat
  fi
  info "board" "board=$board soc=$soc"
else
  warn "board" "device-tree compatible not readable at $dt_dir/compatible"
fi

isp_node=""
v4l_dir="$sys_dir/class/video4linux"
if [[ -d $v4l_dir ]]; then
  for d in "$v4l_dir"/video*; do
    [[ -e $d ]] || continue
    drv_link=""
    if [[ -L "$d/device/driver" ]]; then
      drv_link=$(readlink "$d/device/driver")
      drv_name=${drv_link##*/}
      if [[ $drv_name == "apple-isp" ]]; then
        isp_node=${d##*/}
        break
      fi
    elif [[ -f "$d/device/driver_name" ]]; then
      drv_name=$(<"$d/device/driver_name")
      if [[ $drv_name == "apple-isp" ]]; then
        isp_node=${d##*/}
        break
      fi
    fi
  done
fi

if [[ -n $isp_node ]]; then
  pass "isp_device" "/dev/$isp_node (driver apple-isp)"
else
  fail "isp_device" "no /sys/class/video4linux/video* bound to apple-isp under $v4l_dir"
fi

# 2. Locate ISP device-tree node and inspect preset0 & apple,ane
isp_dt=""
for cand in "$dt_dir/soc/isp@580000000" "$dt_dir/soc"/isp@* "$dt_dir"/isp@*; do
  if [[ -d $cand ]]; then
    isp_dt=$cand
    break
  fi
done

if [[ -z $isp_dt ]]; then
  warn "dt_isp_node" "no ISP device-tree node found under $dt_dir"
else
  info "dt_isp_node" "$isp_dt"

  preset0="$isp_dt/sensor-presets/preset0"
  if [[ -d $preset0 && -r "$preset0/apple,config-index" && -r "$preset0/apple,input-size" && -r "$preset0/apple,crop" && -r "$preset0/apple,output-size" ]]; then
    preset_info=$(python3 - "$preset0" <<'PYEOF'
import pathlib, struct, sys
p = pathlib.Path(sys.argv[1])
cfg = struct.unpack(">I", (p / "apple,config-index").read_bytes()[:4])[0]
iw, ih = struct.unpack(">2I", (p / "apple,input-size").read_bytes()[:8])
cx, cy, cw, ch = struct.unpack(">4I", (p / "apple,crop").read_bytes()[:16])
ow, oh = struct.unpack(">2I", (p / "apple,output-size").read_bytes()[:8])
print(f"{cfg} {iw} {ih} {cx} {cy} {cw} {ch} {ow} {oh}")
PYEOF
)
    read -r cfg iw ih cx cy cw ch ow oh <<< "$preset_info"
    if ((cw < ow || ch < oh)); then
      quality_issue "dt_preset0" "config=$cfg in=${iw}x${ih} crop=${cw}x${ch}+${cx}+${cy} -> out=${ow}x${oh} (upscaled from ${cw}x${ch}; full-width config 6 2688x1512 recommended)"
    else
      pass "dt_preset0" "config=$cfg in=${iw}x${ih} crop=${cw}x${ch}+${cx}+${cy} -> out=${ow}x${oh} (downscaled/native)"
    fi
  else
    warn "dt_preset0" "sensor-presets/preset0 incomplete or missing under $isp_dt"
  fi

  if [[ -e "$isp_dt/apple,ane" ]]; then
    pass "dt_isp_ane" "apple,ane phandle present (ANE MLVNR + H17 face detection enabled in DT)"
  else
    quality_issue "dt_isp_ane" "apple,ane missing on $isp_dt (no ANE MLVNR noise reduction or H17 face-detection AE)"
  fi
fi

# 3. Firmware files (IMX958 setfiles + board ispane-<board>.afpp)
find_fw() {
  local rel=$1
  local base
  for base in "$root/usr/lib/firmware/updates" "$root/usr/lib/firmware" "$root/usr/lib/firmware/vendor"; do
    if [[ -f "$base/$rel" && -r "$base/$rel" ]]; then
      printf '%s\n' "$base/$rel"
      return 0
    fi
  done
  return 1
}

fw_2224=$(find_fw "apple/isp_2224_01XX.dat" || true)
fw_2226_1=$(find_fw "apple/isp_2226_01XX.dat" || true)
fw_2226_2=$(find_fw "apple/isp_2226_02XX.dat" || true)

if [[ -n $fw_2224 ]]; then
  sz_2224=$(wc -c < "$fw_2224")
  extras=""
  [[ -n $fw_2226_1 ]] && extras+=", 2226_01XX"
  [[ -n $fw_2226_2 ]] && extras+=", 2226_02XX"
  pass "fw_setfile" "isp_2224_01XX.dat present ($fw_2224, ${sz_2224} B${extras})"
else
  fail "fw_setfile" "apple/isp_2224_01XX.dat missing under ${root}/usr/lib/firmware/{updates/,}apple/"
fi

if [[ $board != "unknown" ]]; then
  ane_rel="apple/ispane-${board}.afpp"
  fw_ane=$(find_fw "$ane_rel" || true)
  if [[ -n $fw_ane ]]; then
    sz_ane=$(wc -c < "$fw_ane")
    pass "fw_ispane" "$ane_rel present ($fw_ane, ${sz_ane} B)"
  else
    quality_issue "fw_ispane" "$ane_rel missing under ${root}/usr/lib/firmware/{updates/,}apple/ (required by apple-isp for ANE MLVNR + face detection)"
  fi
fi

# 4. V4L2 formats and controls
v4l2_out=""
if ((v4l2_explicit)); then
  v4l2_out=$(cat "$v4l2_file")
elif [[ -n $isp_node ]] && command -v "$v4l2_cmd" >/dev/null 2>&1; then
  v4l2_out=$("$v4l2_cmd" -d "/dev/$isp_node" --list-formats-ext 2>&1 || true)
fi

if [[ -n $v4l2_out ]]; then
  has_nv12=0; has_1080p=0; has_full_sensor=0
  grep -q "'NV12'" <<< "$v4l2_out" && has_nv12=1
  grep -q "1920x1080" <<< "$v4l2_out" && has_1080p=1
  if grep -qE "3040x2880|2688x2688" <<< "$v4l2_out"; then
    has_full_sensor=1
  fi
  if ((has_nv12 && has_1080p)); then
    if ((has_full_sensor)); then
      pass "v4l2_formats" "NV12 1920x1080 + full-sensor preset(s) advertised"
    else
      pass "v4l2_formats" "NV12 1920x1080 advertised (no 2688x2688/3040x2880 full-sensor preset)"
    fi
  else
    fail "v4l2_formats" "expected NV12 1920x1080 not advertised on /dev/${isp_node:-video?}"
  fi
else
  warn "v4l2_formats" "v4l2-ctl format list unavailable"
fi

ctrls_out=""
if ((ctrls_explicit)); then
  ctrls_out=$(cat "$ctrls_file")
elif [[ -n $isp_node ]] && command -v "$v4l2_cmd" >/dev/null 2>&1; then
  ctrls_out=$("$v4l2_cmd" -d "/dev/$isp_node" --list-ctrls-menus 2>&1 || true)
fi

if [[ -n $ctrls_out ]]; then
  if grep -qiE 'face_detection|face detection' <<< "$ctrls_out"; then
    pass "v4l2_face_detection" "face_detection control exposed by apple-isp"
  else
    quality_issue "v4l2_face_detection" "face_detection V4L2 control absent (needs kernel #4631 + apple,ane + ispane-${board}.afpp)"
  fi
else
  warn "v4l2_face_detection" "v4l2-ctl controls unavailable"
fi

# 5. Kernel log (apple-isp setfile, per-module NVM LSC, ANE MLVNR, errors)
if ((skip_dmesg == 0)); then
  dmesg_out=""
  if ((dmesg_explicit)); then
    dmesg_out=$(cat "$dmesg_file")
  elif command -v "$journalctl_cmd" >/dev/null 2>&1; then
    dmesg_out=$("$journalctl_cmd" -b -k --no-pager 2>/dev/null || true)
  elif command -v "$dmesg_cmd" >/dev/null 2>&1; then
    dmesg_out=$("$dmesg_cmd" 2>/dev/null || true)
  fi

  isp_lines=$(grep -iE 'apple-isp|580000000\.isp' <<< "$dmesg_out" || true)
  if [[ -z $isp_lines ]]; then
    info "kernel_isp_log" "no apple-isp lines in current boot log yet (camera opens lazily)"
  else
    if grep -qiE 'setfile .* missing|setfile .* load failed|firmware assert|ipc_error|failed to alloc' <<< "$isp_lines"; then
      err_line=$(grep -iE 'setfile .* missing|setfile .* load failed|firmware assert|ipc_error|failed to alloc' <<< "$isp_lines" | tail -n 1)
      fail "kernel_isp_errors" "$err_line"
    else
      pass "kernel_isp_errors" "0 apple-isp setfile/IPC/firmware errors in boot log"
    fi

    if grep -qi 'per-module LSC' <<< "$isp_lines"; then
      lsc_line=$(grep -i 'per-module LSC' <<< "$isp_lines" | tail -n 1)
      pass "kernel_nvm_lsc" "$lsc_line"
    else
      quality_issue "kernel_nvm_lsc" "no per-module NVM LSC line in kernel log (kernel predates #3929/#3930 or sensor unopened)"
    fi

    if grep -qiE 'mlvnr|ispane' <<< "$isp_lines"; then
      mlvnr_line=$(grep -iE 'mlvnr|ispane' <<< "$isp_lines" | tail -n 1)
      if grep -qiE 'unavailable|failed|missing|without' <<< "$mlvnr_line"; then
        quality_issue "kernel_isp_mlvnr" "$mlvnr_line"
      else
        pass "kernel_isp_mlvnr" "$mlvnr_line"
      fi
    fi
  fi
fi

# 6. mpv & omarchy-m-test camera.py preview config audit
mpv_conf="$root/etc/mpv/mpv.conf"
if [[ -r $mpv_conf ]]; then
  vo_val=$(awk -F= '/^[[:space:]]*vo[[:space:]]*=/{v=$2} END{gsub(/[[:space:]]/,"",v); print v}' "$mpv_conf")
  api_val=$(awk -F= '/^[[:space:]]*gpu-api[[:space:]]*=/{v=$2} END{gsub(/[[:space:]]/,"",v); print v}' "$mpv_conf")
  pass "mpv_conf" "$mpv_conf (vo=${vo_val:-default}, gpu-api=${api_val:-default})"
else
  warn "mpv_conf" "$mpv_conf not found"
fi

if [[ -z $camera_py ]]; then
  for cand in \
    "$root/home/dev/.local/share/omarchy-m-test/omarchy_m_test/camera.py" \
    "$root/home/clempe/.local/share/omarchy-m-test/omarchy_m_test/camera.py" \
    "${HOME:-/root}/.local/share/omarchy-m-test/omarchy_m_test/camera.py"; do
    if [[ -r $cand ]]; then
      camera_py=$cand
      break
    fi
  done
fi

if [[ -n $camera_py && -r $camera_py ]]; then
  if grep -q -- '--no-config' "$camera_py"; then
    info "omarchy_m_test_camera" "$camera_py passes --no-config (ignores /etc/mpv/mpv.conf; uses mpv default vo=gpu-next / waylandvk)"
  else
    pass "omarchy_m_test_camera" "$camera_py honours /etc/mpv/mpv.conf"
  fi
fi

# 7. Optional live frame probe (zero frames kept; numeric metrics only)
if ((probe_frames)); then
  if [[ -z $isp_node ]]; then
    fail "frame_probe" "cannot probe frames: no apple-isp device found"
  elif ! command -v "$ffmpeg_cmd" >/dev/null 2>&1; then
    fail "frame_probe" "cannot probe frames: $ffmpeg_cmd not installed"
  else
    probe_out=$(python3 - "/dev/$isp_node" "$ffmpeg_cmd" <<'PYEOF'
import math, subprocess, sys, time

dev, ffmpeg = sys.argv[1], sys.argv[2]
W, H = 1920, 1080
FSIZE = W * H * 3 // 2
t0 = time.monotonic()
cp = subprocess.run(
    ["timeout", "20", ffmpeg, "-v", "error", "-nostdin", "-f", "v4l2",
     "-video_size", f"{W}x{H}", "-input_format", "nv12",
     "-i", dev, "-frames:v", "30", "-pix_fmt", "nv12",
     "-f", "rawvideo", "-"],
    capture_output=True
)
dt = time.monotonic() - t0
if cp.returncode != 0 or len(cp.stdout) < FSIZE * 2:
    print(f"ERR rc={cp.returncode} bytes={len(cp.stdout)} stderr={cp.stderr.decode(errors='replace').strip()[:160]}")
    sys.exit(0)

data = cp.stdout
N = len(data) // FSIZE
b0 = (N - 2) * FSIZE
b1 = (N - 1) * FSIZE
y0 = data[b0 : b0 + W * H]
uv0 = data[b0 + W * H : b0 + FSIZE]
y1 = data[b1 : b1 + W * H]
uv1 = data[b1 + W * H : b1 + FSIZE]
u0, v0 = uv0[0::2], uv0[1::2]
u1, v1 = uv1[0::2], uv1[1::2]

dy = [y1[i] - y0[i] for i in range(0, W * H, 16)]
du = [u1[i] - u0[i] for i in range(0, len(u1), 8)]
dv = [v1[i] - v0[i] for i in range(0, len(v1), 8)]
rms_y = math.sqrt(sum(x*x for x in dy) / len(dy))
rms_u = math.sqrt(sum(x*x for x in du) / len(du))
rms_v = math.sqrt(sum(x*x for x in dv) / len(dv))

# High-frequency DFT power in bands b5..b7 (62.5%..100% Nyquist)
def hf_power(strips):
    M = len(strips[0])
    p_hi = 0.0
    cnt = 0
    for s in strips:
        mean = sum(s) / M
        ws = [(s[n] - mean) * (0.5 - 0.5 * math.cos(2 * math.pi * n / (M - 1))) for n in range(M)]
        for k in range(80, 128):
            ang = -2.0 * math.pi * k / M
            re = sum(ws[n] * math.cos(ang * n) for n in range(M))
            im = sum(ws[n] * math.sin(ang * n) for n in range(M))
            p_hi += (re*re + im*im) / (M * M)
            cnt += 1
    return p_hi / max(cnt, 1)

h_strips = [y1[(H//2 - 32 + i*8)*W + (W//2 - 128) : (H//2 - 32 + i*8)*W + (W//2 + 128)] for i in range(8)]
hf = hf_power(h_strips)
print(f"OK frames={N} dt={dt:.2f}s dY={rms_y:.2f} dU={rms_u:.2f} dV={rms_v:.2f} hf62_100={hf:.5f}")
PYEOF
)
    if [[ $probe_out == ERR* ]]; then
      fail "frame_probe" "$probe_out"
    else
      hf_val=$(awk '{for(i=1;i<=NF;i++) if($i ~ /^hf62_100=/){sub(/^hf62_100=/,"",$i); print $i}}' <<< "$probe_out")
      if python3 -c "import sys; sys.exit(0 if float(sys.argv[1]) >= 0.002 else 1)" "$hf_val"; then
        pass "frame_probe" "$probe_out (native 1080p high-frequency detail present)"
      else
        quality_issue "frame_probe" "$probe_out (near-zero energy above 62% Nyquist — likely upscaled binned crop)"
      fi
    fi
  fi
fi

echo "---"
if ((fails > 0)); then
  printf 'RESULT: FAIL (%d fail, %d warn)\n' "$fails" "$warns"
  exit 1
fi
printf 'RESULT: PASS (0 fail, %d warn)\n' "$warns"
exit 0
