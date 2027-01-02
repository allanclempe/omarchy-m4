#!/bin/bash
# Read-only camera quality and live preview readiness audit for Omarchy on
# Apple Silicon Macs (M5 Pro J714s / T6050 and IMX958 Macs; OMS-88,
# JOURNEY-M5 M5.18).
#
# Checks:
#   1. Board identity & apple-isp V4L2 video device discovery (/sys/class/video4linux)
#   2. Device-tree sensor-presets/preset0 geometry, apple,mlvnr-sensor-config,
#      and ISP<->ANE peer link (apple,ane) for MLVNR + H17 face detection AE
#   3. Kernel log (apple-isp setfile load, per-module NVM LSC, ANE MLVNR/endpoint,
#      and firmware/IPC error check) with journalctl -> dmesg fallback
#   4. Camera firmware files (non-empty IMX958 setfiles isp_2224_01XX.dat /
#      isp_2226_01XX.dat / isp_2226_02XX.dat and board ANE networks
#      ispane-<board>.afpp)
#   5. V4L2 offered formats & controls (1920x1080 NV12, face_detection)
#   6. mpv /etc/mpv/mpv.conf and omarchy-m-test camera.py preview configuration
#      (flagging camera.py's --no-config bypass of /etc/mpv/mpv.conf)
#   7. Optional --probe-frames: captures 30 live 1080p NV12 frames into memory
#      (zero frames saved) and reports FPS, temporal RMS noise, center Laplacian
#      sharpness, 1D DFT high-frequency Nyquist power, and center/corner RGB ratios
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
  quality_issue "board" "device-tree compatible not readable at $dt_dir/compatible"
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

# 2. Locate ISP device-tree node and inspect preset0, apple,ane, and apple,mlvnr-sensor-config
isp_dt=""
for cand in "$dt_dir/soc/isp@580000000" "$dt_dir/soc"/isp@* "$dt_dir"/isp@*; do
  if [[ -d $cand ]]; then
    isp_dt=$cand
    break
  fi
done

dt_has_ane=0
dt_mlvnr_from=""
dt_mlvnr_to=""
if [[ -z $isp_dt ]]; then
  quality_issue "dt_isp_node" "no ISP device-tree node found under $dt_dir"
else
  info "dt_isp_node" "$isp_dt"

  if [[ -e "$isp_dt/apple,ane" ]]; then
    dt_has_ane=1
  fi

  if [[ -r "$isp_dt/apple,mlvnr-sensor-config" ]]; then
    mlvnr_pair=$(python3 - "$isp_dt/apple,mlvnr-sensor-config" <<'PYEOF'
import pathlib, struct, sys
b = pathlib.Path(sys.argv[1]).read_bytes()
if len(b) >= 8:
    f, t = struct.unpack(">2I", b[:8])
    print(f"{f} {t}")
PYEOF
)
    if [[ -n $mlvnr_pair ]]; then
      read -r dt_mlvnr_from dt_mlvnr_to <<< "$mlvnr_pair"
    fi
  fi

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
    if ((cw >= ow && ch >= oh)); then
      pass "dt_preset0" "config=$cfg in=${iw}x${ih} crop=${cw}x${ch}+${cx}+${cy} -> out=${ow}x${oh} (downscaled/native)"
    elif [[ -n $dt_mlvnr_from && $dt_mlvnr_from == "$cfg" ]] && ((dt_has_ane)); then
      pass "dt_preset0" "config=$cfg in=${iw}x${ih} crop=${cw}x${ch}+${cx}+${cy} -> out=${ow}x${oh} (binned fallback; apple,mlvnr-sensor-config=<${dt_mlvnr_from} ${dt_mlvnr_to}> switches to full-res when ANE MLVNR is active)"
    else
      quality_issue "dt_preset0" "config=$cfg in=${iw}x${ih} crop=${cw}x${ch}+${cx}+${cy} -> out=${ow}x${oh} (upscaled from ${cw}x${ch}; needs apple,mlvnr-sensor-config=<8 7> + apple,ane or native full-width presets)"
    fi
  else
    quality_issue "dt_preset0" "sensor-presets/preset0 incomplete or missing under $isp_dt"
  fi

  if ((dt_has_ane)); then
    pass "dt_isp_ane" "apple,ane phandle present (ANE MLVNR + H17 face detection enabled in DT)"
  else
    quality_issue "dt_isp_ane" "apple,ane missing on $isp_dt (no ANE MLVNR noise reduction or H17 face-detection AE)"
  fi
fi

# 3. Kernel log (read early so firmware check can cross-check the loaded setfile)
isp_lines=""
logged_setfile=""
log_readable=0
if ((skip_dmesg == 0)); then
  dmesg_out=""
  if ((dmesg_explicit)); then
    dmesg_out=$(cat "$dmesg_file")
    log_readable=1
  else
    if command -v "$journalctl_cmd" >/dev/null 2>&1; then
      j_rc=0
      j_out=$("$journalctl_cmd" -b -k --no-pager 2>/dev/null) || j_rc=$?
      if ((j_rc == 0)) && [[ -n $(grep -v '^-- No entries --$' <<< "$j_out" || true) ]]; then
        dmesg_out=$j_out
        log_readable=1
      fi
    fi
    if ((log_readable == 0)) && command -v "$dmesg_cmd" >/dev/null 2>&1; then
      d_rc=0
      d_out=$("$dmesg_cmd" 2>/dev/null) || d_rc=$?
      if ((d_rc == 0)) && [[ -n $d_out ]]; then
        dmesg_out=$d_out
        log_readable=1
      fi
    fi
  fi

  if ((log_readable)); then
    isp_lines=$(grep -iE 'apple-isp|580000000\.isp' <<< "$dmesg_out" || true)
    logged_setfile=$(grep -oE 'apple/isp_[0-9A-Za-z_]+\.dat' <<< "$isp_lines" | tail -n 1 || true)
  fi
fi

# 4. Firmware files (non-empty IMX958 setfiles + board ispane-<board>.afpp)
find_fw() {
  local rel=$1
  local base
  for base in "$root/usr/lib/firmware/updates" "$root/usr/lib/firmware" "$root/usr/lib/firmware/vendor"; do
    if [[ -f "$base/$rel" && -r "$base/$rel" && -s "$base/$rel" ]]; then
      printf '%s\n' "$base/$rel"
      return 0
    fi
  done
  return 1
}

fw_2224=$(find_fw "apple/isp_2224_01XX.dat" || true)
fw_2226_1=$(find_fw "apple/isp_2226_01XX.dat" || true)
fw_2226_2=$(find_fw "apple/isp_2226_02XX.dat" || true)

present_setfiles=()
if [[ -n $fw_2224 ]]; then
  present_setfiles+=("isp_2224_01XX.dat ($(wc -c < "$fw_2224") B)")
fi
if [[ -n $fw_2226_1 ]]; then
  present_setfiles+=("isp_2226_01XX.dat ($(wc -c < "$fw_2226_1") B)")
fi
if [[ -n $fw_2226_2 ]]; then
  present_setfiles+=("isp_2226_02XX.dat ($(wc -c < "$fw_2226_2") B)")
fi

if [[ -n $logged_setfile ]]; then
  fw_logged=$(find_fw "$logged_setfile" || true)
  if [[ -n $fw_logged ]]; then
    pass "fw_setfile" "$logged_setfile present ($fw_logged, $(wc -c < "$fw_logged") B; all: ${present_setfiles[*]})"
  else
    fail "fw_setfile" "kernel-logged $logged_setfile missing or empty under ${root}/usr/lib/firmware/{updates/,}apple/"
  fi
elif ((${#present_setfiles[@]} > 0)); then
  pass "fw_setfile" "non-empty IMX958 setfile(s) present: ${present_setfiles[*]}"
else
  fail "fw_setfile" "no non-empty IMX958 setfile (isp_2224_01XX.dat / isp_2226_01XX.dat / isp_2226_02XX.dat) under ${root}/usr/lib/firmware/{updates/,}apple/"
fi

if [[ $board != "unknown" ]]; then
  ane_rel="apple/ispane-${board}.afpp"
  fw_ane=$(find_fw "$ane_rel" || true)
  if [[ -n $fw_ane ]]; then
    sz_ane=$(wc -c < "$fw_ane")
    pass "fw_ispane" "$ane_rel present ($fw_ane, ${sz_ane} B)"
  else
    quality_issue "fw_ispane" "$ane_rel missing or empty under ${root}/usr/lib/firmware/{updates/,}apple/ (required by apple-isp for ANE MLVNR + face detection)"
  fi
else
  quality_issue "fw_ispane" "board unknown (cannot verify apple/ispane-<board>.afpp)"
fi

# 5. V4L2 formats and controls
v4l2_out=""
v4l2_rc=0
v4l2_ran=0
if ((v4l2_explicit)); then
  v4l2_out=$(cat "$v4l2_file")
  v4l2_ran=1
elif [[ -n $isp_node ]] && command -v "$v4l2_cmd" >/dev/null 2>&1; then
  v4l2_ran=1
  v4l2_out=$("$v4l2_cmd" -d "/dev/$isp_node" --list-formats-ext 2>&1) || v4l2_rc=$?
fi

if ((v4l2_ran == 0)); then
  quality_issue "v4l2_formats" "v4l2-ctl format list unavailable"
elif ((v4l2_rc != 0)); then
  fail "v4l2_formats" "v4l2-ctl --list-formats-ext failed (rc=$v4l2_rc): ${v4l2_out%%$'\n'*}"
elif [[ -n $v4l2_out ]]; then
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
  quality_issue "v4l2_formats" "v4l2-ctl returned empty format list"
fi

ctrls_out=""
ctrls_rc=0
ctrls_ran=0
if ((ctrls_explicit)); then
  ctrls_out=$(cat "$ctrls_file")
  ctrls_ran=1
elif [[ -n $isp_node ]] && command -v "$v4l2_cmd" >/dev/null 2>&1; then
  ctrls_ran=1
  ctrls_out=$("$v4l2_cmd" -d "/dev/$isp_node" --list-ctrls-menus 2>&1) || ctrls_rc=$?
fi

if ((ctrls_ran == 0)); then
  quality_issue "v4l2_face_detection" "v4l2-ctl controls unavailable"
elif ((ctrls_rc != 0)); then
  quality_issue "v4l2_face_detection" "v4l2-ctl --list-ctrls-menus failed (rc=$ctrls_rc): ${ctrls_out%%$'\n'*}"
elif [[ -n $ctrls_out ]]; then
  if grep -qiE 'face_detection|face detection' <<< "$ctrls_out"; then
    pass "v4l2_face_detection" "face_detection control exposed by apple-isp"
  else
    quality_issue "v4l2_face_detection" "face_detection V4L2 control absent (needs kernel #4631 + apple,ane + ispane-${board}.afpp)"
  fi
else
  quality_issue "v4l2_face_detection" "v4l2-ctl returned empty controls list"
fi

# 6. Kernel log checks (apple-isp errors, per-module NVM LSC, ANE MLVNR/endpoint)
if ((skip_dmesg == 0)); then
  if ((log_readable == 0)); then
    quality_issue "kernel_isp_log" "kernel boot log unreadable (try sudo or pass --dmesg-file)"
  elif [[ -z $isp_lines ]]; then
    if ((require_full_quality)); then
      fail "kernel_isp_log" "no apple-isp lines in current boot log yet (open camera first to verify LSC/MLVNR)"
    else
      info "kernel_isp_log" "no apple-isp lines in current boot log yet (camera opens lazily)"
    fi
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

    mlvnr_lines=$(grep -iE 'ANE endpoint|MLVNR|ispane' <<< "$isp_lines" || true)
    if [[ -n $mlvnr_lines ]]; then
      mlvnr_last=$(tail -n 1 <<< "$mlvnr_lines")
      if grep -qiE 'no MLVNR|no ANE endpoint|refused|not up yet|unavailable|failed|missing|without' <<< "$mlvnr_last"; then
        quality_issue "kernel_isp_mlvnr" "$mlvnr_last"
      elif grep -qiE 'ANE endpoint set|MLVNR sensor config .* -> ' <<< "$mlvnr_last"; then
        pass "kernel_isp_mlvnr" "$mlvnr_last"
      else
        quality_issue "kernel_isp_mlvnr" "$mlvnr_last"
      fi
    else
      quality_issue "kernel_isp_mlvnr" "no ANE endpoint / MLVNR line in apple-isp kernel log"
    fi
  fi
fi

# 7. mpv & omarchy-m-test camera.py preview config audit
mpv_conf="$root/etc/mpv/mpv.conf"
if [[ -r $mpv_conf ]]; then
  vo_val=$(awk -F= '/^[[:space:]]*vo[[:space:]]*=/{v=$2} END{gsub(/[[:space:]]/,"",v); print v}' "$mpv_conf")
  api_val=$(awk -F= '/^[[:space:]]*gpu-api[[:space:]]*=/{v=$2} END{gsub(/[[:space:]]/,"",v); print v}' "$mpv_conf")
  pass "mpv_conf" "$mpv_conf (vo=${vo_val:-default}, gpu-api=${api_val:-default})"
else
  warn "mpv_conf" "$mpv_conf not found"
fi

camera_py_candidates=()
add_camera_py_cand() {
  local cand=$1 prev
  [[ -r $cand ]] || return 0
  for prev in "${camera_py_candidates[@]}"; do
    [[ $prev == "$cand" ]] && return 0
  done
  camera_py_candidates+=("$cand")
}

add_home_camera_py() {
  local home_dir=$1 newest=""
  local engines=()
  add_camera_py_cand "$home_dir/.local/share/omarchy-m-test/omarchy_m_test/camera.py"
  shopt -s nullglob
  engines=("$home_dir"/.local/share/lab/engine/*/omarchy-m-test/omarchy_m_test/camera.py)
  shopt -u nullglob
  if ((${#engines[@]} > 0)); then
    newest=$(printf '%s\n' "${engines[@]}" | sort -V | tail -n 1)
    add_camera_py_cand "$newest"
  fi
}

if ((camera_py_explicit)); then
  camera_py_candidates=("$camera_py")
else
  if [[ -z $root && -n ${HOME:-} ]]; then
    add_home_camera_py "$HOME"
  fi
  shopt -s nullglob
  for home_dir in "$root"/home/*; do
    [[ -d $home_dir ]] && add_home_camera_py "$home_dir"
  done
  shopt -u nullglob
fi

if ((${#camera_py_candidates[@]} > 0)); then
  for cand in "${camera_py_candidates[@]}"; do
    if grep -q -- '--no-config' "$cand"; then
      info "omarchy_m_test_camera" "$cand passes --no-config (ignores /etc/mpv/mpv.conf; uses mpv default vo=gpu-next / waylandvk)"
    else
      pass "omarchy_m_test_camera" "$cand honours /etc/mpv/mpv.conf"
    fi
  done
else
  info "omarchy_m_test_camera" "omarchy-m-test camera.py not found"
fi

# 8. Optional live frame probe (zero frames kept; numeric metrics only)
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
proc = subprocess.Popen(
    ["timeout", "20", ffmpeg, "-v", "error", "-nostdin", "-f", "v4l2",
     "-video_size", f"{W}x{H}", "-input_format", "nv12",
     "-i", dev, "-frames:v", "30", "-pix_fmt", "nv12",
     "-f", "rawvideo", "-"],
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
)
prev_frame = None
last_frame = None
N = 0
total_bytes = 0
t_first = None
t_last = None
while True:
    buf = bytearray()
    while len(buf) < FSIZE:
        chunk = proc.stdout.read(FSIZE - len(buf))
        if not chunk:
            break
        buf.extend(chunk)
    total_bytes += len(buf)
    if len(buf) < FSIZE:
        break
    now = time.monotonic()
    N += 1
    if t_first is None:
        t_first = now
    t_last = now
    prev_frame = last_frame
    last_frame = bytes(buf)
stderr_bytes = proc.stderr.read()
rc = proc.wait()
if rc != 0 or N < 2 or prev_frame is None or last_frame is None:
    print(f"ERR rc={rc} bytes={total_bytes} stderr={stderr_bytes.decode(errors='replace').strip()[:160]}")
    sys.exit(0)

dt = max(t_last - t_first, 1e-6)
fps = (N - 1) / dt
y0 = prev_frame[: W * H]
uv0 = prev_frame[W * H : FSIZE]
y1 = last_frame[: W * H]
uv1 = last_frame[W * H : FSIZE]
u0, v0 = uv0[0::2], uv0[1::2]
u1, v1 = uv1[0::2], uv1[1::2]

dy = [y1[i] - y0[i] for i in range(0, W * H, 16)]
du = [u1[i] - u0[i] for i in range(0, len(u1), 8)]
dv = [v1[i] - v0[i] for i in range(0, len(v1), 8)]
rms_y = math.sqrt(sum(x*x for x in dy) / len(dy))
rms_u = math.sqrt(sum(x*x for x in du) / len(du))
rms_v = math.sqrt(sum(x*x for x in dv) / len(dv))

# Center 128x128 Laplacian RMS sharpness
lap_sq = 0.0
lap_n = 0
for row in range(H // 2 - 64, H // 2 + 64, 2):
    r_prev = (row - 1) * W
    r_cur = row * W
    r_next = (row + 1) * W
    for col in range(W // 2 - 64, W // 2 + 64, 2):
        val = (4 * y1[r_cur + col]
               - y1[r_cur + col - 1] - y1[r_cur + col + 1]
               - y1[r_prev + col] - y1[r_next + col])
        lap_sq += val * val
        lap_n += 1
sharp_lap = math.sqrt(lap_sq / max(lap_n, 1))

# 1D DFT power: mid-band b2..b3 (25..50% Nyquist) vs high-band b5..b7 (62.5..100% Nyquist)
def dft_bands(strips):
    M = len(strips[0])
    p_mid = 0.0
    n_mid = 0
    p_hi = 0.0
    n_hi = 0
    for s in strips:
        mean = sum(s) / M
        ws = [(s[n] - mean) * (0.5 - 0.5 * math.cos(2 * math.pi * n / (M - 1))) for n in range(M)]
        for k in range(32, 64):
            ang = -2.0 * math.pi * k / M
            re = sum(ws[n] * math.cos(ang * n) for n in range(M))
            im = sum(ws[n] * math.sin(ang * n) for n in range(M))
            p_mid += (re*re + im*im) / (M * M)
            n_mid += 1
        for k in range(80, 128):
            ang = -2.0 * math.pi * k / M
            re = sum(ws[n] * math.cos(ang * n) for n in range(M))
            im = sum(ws[n] * math.sin(ang * n) for n in range(M))
            p_hi += (re*re + im*im) / (M * M)
            n_hi += 1
    return p_mid / max(n_mid, 1), p_hi / max(n_hi, 1)

h_strips = [y1[(H//2 - 32 + i*8)*W + (W//2 - 128) : (H//2 - 32 + i*8)*W + (W//2 + 128)] for i in range(8)]
mid_p, hf_p = dft_bands(h_strips)
hf_ratio = hf_p / mid_p if mid_p > 1e-9 else 0.0

# NV12 -> BT.709 RGB region ratios (center and four corners) for NVM LSC tracking
def region_rgb_ratios(x0, y0_px, rw, rh):
    rs = gs = bs = 0.0
    cnt = 0
    for row in range(y0_px, y0_px + rh, 4):
        uv_row = (row // 2) * (W // 2)
        y_row = row * W
        for col in range(x0, x0 + rw, 4):
            yv = y1[y_row + col]
            uv_idx = uv_row + (col // 2)
            u = u1[uv_idx] - 128.0
            v = v1[uv_idx] - 128.0
            r = max(0.0, min(255.0, yv + 1.5748 * v))
            g = max(0.0, min(255.0, yv - 0.1873 * u - 0.4681 * v))
            b = max(0.0, min(255.0, yv + 1.8556 * u))
            rs += r; gs += g; bs += b
            cnt += 1
    gm = gs / max(cnt, 1)
    if gm < 1e-6:
        return 0.0, 0.0
    return (rs / cnt) / gm, (bs / cnt) / gm

c_rg, c_bg = region_rgb_ratios(W // 2 - 128, H // 2 - 128, 256, 256)
tl_rg, tl_bg = region_rgb_ratios(32, 32, 160, 160)
tr_rg, tr_bg = region_rgb_ratios(W - 192, 32, 160, 160)
bl_rg, bl_bg = region_rgb_ratios(32, H - 192, 160, 160)
br_rg, br_bg = region_rgb_ratios(W - 192, H - 192, 160, 160)
corner_rg_dev = max(abs(x - c_rg) for x in (tl_rg, tr_rg, bl_rg, br_rg))

print(
    f"OK frames={N} fps={fps:.2f} dt={dt:.2f}s "
    f"dY={rms_y:.2f} dU={rms_u:.2f} dV={rms_v:.2f} "
    f"sharp_lap={sharp_lap:.2f} hf62_100={hf_p:.5f} hf_mid_ratio={hf_ratio:.4f} "
    f"center_rg={c_rg:.3f} center_bg={c_bg:.3f} "
    f"bl_rg={bl_rg:.3f} bl_bg={bl_bg:.3f} corner_rg_dev={corner_rg_dev:.3f}"
)
PYEOF
)
    if [[ $probe_out == ERR* ]]; then
      fail "frame_probe" "$probe_out"
    else
      pass "frame_probe" "$probe_out"
      info "frame_probe_note" "sharpness, hf62_100, and corner RGB ratios are scene-dependent diagnostics; compare identical scenes before/after DT + kernel updates"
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
