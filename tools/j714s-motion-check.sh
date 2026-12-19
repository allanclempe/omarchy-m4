#!/bin/bash
# Read-only AOP motion-sensor (accelerometer, gyroscope, devmotion6) audit for
# Omarchy on Apple Silicon Macs (M5 Pro J714s / T6050 and M4/M5 Macs; OMS-89,
# JOURNEY-M5 M5.19).
#
# Checks:
#   1. Board / SoC identity from device-tree compatible
#   2. Sensors AOP DT node (apple,*-aop under /soc@*, /soc, or /; skips -aop2)
#   3. AOP accel & gyro DT subnodes (aurora-silicon/linux#4441 on M5/T6050/T8142)
#   4. Bootloader calibration handoff (apple,{range-intrinsic,nominal-extrinsic,
#      range-extrinsic}-cal in DT, or Aura #306 readiness in m1n1.bin)
#   5. Kernel aop_motion module OF compatibles (apple,t6050-aop-{accel,gyro})
#   6. AOP platform subdevice bindings (accel.*, gyro.*, devmotion6.*)
#   7. IIO accelerometer live reading & gravity magnitude (9.8 m/s^2 +/-15%)
#   8. IIO gyroscope live reading & stillness (|axis| <= 0.35 rad/s)
#   9. IIO aop-sensors-devmotion6 (quaternion-only fusion; opt-in --probe-devmotion)
#  10. Installed omarchy-m-test hwread.py/sensors.py M5 soc@* & devmotion6 status
#
# Usage:
#   bash tools/j714s-motion-check.sh [--root DIR] [--dt-dir DIR] [--sys-dir DIR] \
#     [--modinfo-file PATH] [--m1n1-bin PATH] [--hwread-py PATH] [--sensors-py PATH] \
#     [--probe-devmotion] [--require-motion-ready]
#
# Exit codes:
#   0  all checks passed (warnings allowed)
#   1  one or more checks failed
#   2  usage error or unreadable explicit input file
set -euo pipefail

root=${ROOT_DIR:-/}
dt_dir=${DT_DIR:-/proc/device-tree}
sys_dir=${SYS_DIR:-/sys}
modinfo_file=${MODINFO_FILE:-}
modinfo_explicit=0
if [[ -n $modinfo_file ]]; then modinfo_explicit=1; fi
m1n1_bin=${M1N1_BIN:-}
m1n1_explicit=0
if [[ -n $m1n1_bin ]]; then m1n1_explicit=1; fi
hwread_py=${HWREAD_PY:-}
hwread_explicit=0
if [[ -n $hwread_py ]]; then hwread_explicit=1; fi
sensors_py=${SENSORS_PY:-}
sensors_explicit=0
if [[ -n $sensors_py ]]; then sensors_explicit=1; fi
probe_devmotion=0
require_motion_ready=0

modinfo_cmd=${MODINFO_CMD:-modinfo}

usage() {
  cat >&2 <<'EOF'
usage: j714s-motion-check.sh [--root DIR] [--dt-dir DIR] [--sys-dir DIR] [--modinfo-file PATH] [--m1n1-bin PATH] [--hwread-py PATH] [--sensors-py PATH] [--probe-devmotion] [--require-motion-ready]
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
    --modinfo-file)
      (($# >= 2)) || usage
      modinfo_file=$2
      modinfo_explicit=1
      shift
      ;;
    --m1n1-bin)
      (($# >= 2)) || usage
      m1n1_bin=$2
      m1n1_explicit=1
      shift
      ;;
    --hwread-py)
      (($# >= 2)) || usage
      hwread_py=$2
      hwread_explicit=1
      shift
      ;;
    --sensors-py)
      (($# >= 2)) || usage
      sensors_py=$2
      sensors_explicit=1
      shift
      ;;
    --probe-devmotion) probe_devmotion=1 ;;
    --require-motion-ready) require_motion_ready=1 ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
  shift
done

root=${root%/}
dt_dir=${dt_dir%/}
sys_dir=${sys_dir%/}

for pair in \
  "modinfo:$modinfo_explicit:$modinfo_file" \
  "m1n1-bin:$m1n1_explicit:$m1n1_bin" \
  "hwread.py:$hwread_explicit:$hwread_py" \
  "sensors.py:$sensors_explicit:$sensors_py"; do
  IFS=: read -r label flag path <<<"$pair"
  if ((flag)); then
    if [[ ! -f $path || ! -r $path ]]; then
      echo "j714s-motion-check: $label file unreadable ($path)" >&2
      exit 2
    fi
  fi
done

fails=0
warns=0

pass_check() {
  printf 'PASS  %s: %s\n' "$1" "$2"
}

warn_check() {
  warns=$((warns + 1))
  printf 'WARN  %s: %s\n' "$1" "$2"
}

fail_check() {
  fails=$((fails + 1))
  printf 'FAIL  %s: %s\n' "$1" "$2"
}

gap_check() {
  if ((require_motion_ready)); then
    fail_check "$1" "$2"
  else
    warn_check "$1" "$2"
  fi
}

read_dt_strings() {
  local path=$1
  [[ -r $path ]] || return 1
  tr '\0' '\n' <"$path" | awk 'NF'
}

read_dt_csv() {
  local path=$1
  [[ -r $path ]] || return 1
  read_dt_strings "$path" | awk '{ printf "%s%s", (NR > 1 ? ", " : ""), $0 } END { if (NR) printf "\n" }'
}

# 1. Board & SoC identity.
board_compat=""
soc_family=""
is_m5=0
expected_accel_compat="apple,aop-accel"
expected_gyro_compat="apple,aop-gyro"

if [[ -r "$dt_dir/compatible" ]]; then
  board_compat=$(read_dt_csv "$dt_dir/compatible")
  while IFS= read -r entry; do
    case $entry in
      apple,t6050)
        soc_family="t6050"
        is_m5=1
        expected_accel_compat="apple,t6050-aop-accel"
        expected_gyro_compat="apple,t6050-aop-gyro"
        ;;
      apple,t8142)
        soc_family="t8142"
        is_m5=1
        expected_accel_compat="apple,t8142-aop-accel"
        expected_gyro_compat="apple,t8142-aop-gyro"
        ;;
    esac
  done < <(read_dt_strings "$dt_dir/compatible")
  pass_check "board_identity" "compatible=[$board_compat] (m5_protocol=$is_m5)"
else
  warn_check "board_identity" "$dt_dir/compatible unreadable"
fi

# 2. Sensors AOP DT node (matches apple,*-aop, skips apple,*-aop2).
aop_dt_dir=""
aop_dt_rel=""
aop_dt_compat=""

scan_aop_bus() {
  local bus_dir=$1
  local prefix=$2
  local node base comp matched
  [[ -d $bus_dir ]] || return 0
  for node in "$bus_dir"/aop@*; do
    [[ -d $node ]] || continue
    [[ -r "$node/compatible" ]] || continue
    matched=0
    while IFS= read -r comp; do
      if [[ $comp == apple,*-aop ]]; then
        matched=1
        break
      fi
    done < <(read_dt_strings "$node/compatible")
    if ((matched)); then
      base=$(basename "$node")
      aop_dt_dir=$node
      aop_dt_rel="${prefix}/${base}"
      aop_dt_compat=$(read_dt_csv "$node/compatible")
      return 0
    fi
  done
}

# Prefer addressed soc@* buses (T6050/T6032), then /soc, then /.
if [[ -d $dt_dir ]]; then
  for bus in "$dt_dir"/soc@*; do
    [[ -d $bus ]] || continue
    scan_aop_bus "$bus" "/$(basename "$bus")"
    [[ -n $aop_dt_dir ]] && break
  done
  if [[ -z $aop_dt_dir ]]; then
    scan_aop_bus "$dt_dir/soc" "/soc"
  fi
  if [[ -z $aop_dt_dir ]]; then
    scan_aop_bus "$dt_dir" ""
  fi
fi

if [[ -n $aop_dt_dir ]]; then
  pass_check "dt_aop_node" "$aop_dt_rel ($aop_dt_compat)"
else
  fail_check "dt_aop_node" "no sensors AOP node (apple,*-aop) found under $dt_dir/{soc@*,soc,}"
fi

# 3. AOP accel & gyro DT subnodes.
dt_has_accel=0
dt_has_gyro=0
if [[ -n $aop_dt_dir ]]; then
  existing_children=()
  for child in "$aop_dt_dir"/*; do
    [[ -d $child ]] || continue
    existing_children+=("$(basename "$child")")
  done
  child_list=$(IFS=,; echo "${existing_children[*]:-none}")

  accel_ok=0
  gyro_ok=0
  accel_label=""
  if [[ -d "$aop_dt_dir/accel" ]]; then
    dt_has_accel=1
    if [[ -r "$aop_dt_dir/accel/compatible" ]] && read_dt_strings "$aop_dt_dir/accel/compatible" | grep -qxF "$expected_accel_compat"; then
      accel_ok=1
    fi
    if [[ -r "$aop_dt_dir/accel/label" ]]; then
      accel_label=$(tr -d '\0\n' <"$aop_dt_dir/accel/label")
    fi
  fi
  if [[ -d "$aop_dt_dir/gyro" ]]; then
    dt_has_gyro=1
    if [[ -r "$aop_dt_dir/gyro/compatible" ]] && read_dt_strings "$aop_dt_dir/gyro/compatible" | grep -qxF "$expected_gyro_compat"; then
      gyro_ok=1
    fi
  fi

  if ((accel_ok && gyro_ok)); then
    label_note=""
    [[ -n $accel_label ]] && label_note=" label=$accel_label"
    pass_check "dt_aop_motion_nodes" "accel ($expected_accel_compat$label_note) and gyro ($expected_gyro_compat) present under $aop_dt_rel"
  else
    gap_check "dt_aop_motion_nodes" "missing accel/gyro DT nodes matching $expected_accel_compat / $expected_gyro_compat under $aop_dt_rel (children: $child_list; needs aurora-silicon/linux#4441 DTB)"
  fi
fi

# 4. Bootloader calibration properties in DT (or Aura #306 readiness in m1n1.bin).
cal_props=("apple,range-intrinsic-cal" "apple,nominal-extrinsic-cal" "apple,range-extrinsic-cal")
if ((dt_has_accel || dt_has_gyro)); then
  cal_missing=()
  for svc in accel gyro; do
    [[ -d "$aop_dt_dir/$svc" ]] || continue
    for prop in "${cal_props[@]}"; do
      if [[ ! -s "$aop_dt_dir/$svc/$prop" ]]; then
        cal_missing+=("${svc}/${prop}")
      fi
    done
  done
  if ((${#cal_missing[@]} == 0)); then
    pass_check "dt_aop_motion_cal" "all 3 calibration properties populated on accel and gyro by Stage 2"
  else
    fail_check "dt_aop_motion_cal" "missing/empty bootloader calibration properties: ${cal_missing[*]}"
  fi
else
  m1n1_source="booted ESP"
  if ((!m1n1_explicit)); then
    for cand in \
      "$root/boot/efi/m1n1/boot-ctxr.bin" \
      "$root/boot/efi/m1n1/boot.bin"; do
      if [[ -r $cand ]]; then
        m1n1_bin=$cand
        break
      fi
    done
    if [[ -z $m1n1_bin ]]; then
      for cand in \
        "$root/usr/lib/asahi-boot/m1n1.bin" \
        "$root/usr/lib/m1n1/m1n1.bin"; do
        if [[ -r $cand ]]; then
          m1n1_bin=$cand
          m1n1_source="package payload; ESP unreadable"
          break
        fi
      done
    fi
  else
    m1n1_source="explicit"
  fi
  if [[ -n $m1n1_bin && -r $m1n1_bin ]]; then
    has_cal_str=0
    has_306_str=0
    # Heuristic verified against m1n1-aurora 1.6.1.aurora25.v272-1: Aura #306
    # adds no new long printf, only dt_find_aop()'s "-aop" suffix literal (note:
    # aggressive linker string tail-merging on a future build could fold it).
    LC_ALL=C grep -aFzxq "apple,range-intrinsic-cal" "$m1n1_bin" 2>/dev/null && has_cal_str=1
    LC_ALL=C grep -aFzxq -- "-aop" "$m1n1_bin" 2>/dev/null && has_306_str=1
    if ((has_cal_str && has_306_str)); then
      pass_check "dt_aop_motion_cal" "Stage 2 ($m1n1_bin, $m1n1_source) carries Aura #306 calibration copy; waiting on #4441 DTB accel/gyro nodes"
    elif ((has_cal_str)); then
      gap_check "dt_aop_motion_cal" "Stage 2 ($m1n1_bin, $m1n1_source) carries legacy AOP calibration copy without Aura #306 dt_find_aop (-aop) lookup"
    else
      gap_check "dt_aop_motion_cal" "Stage 2 ($m1n1_bin, $m1n1_source) lacks Aura #306 calibration strings (apple,range-intrinsic-cal)"
    fi
  else
    warn_check "dt_aop_motion_cal" "accel/gyro DT nodes absent and Stage 2 binary not readable to verify Aura #306"
  fi
fi

# 5. Kernel aop_motion module OF compatibles.
modinfo_out=""
if ((modinfo_explicit)); then
  modinfo_out=$(cat "$modinfo_file")
elif command -v "$modinfo_cmd" >/dev/null 2>&1; then
  modinfo_out=$("$modinfo_cmd" aop_motion 2>/dev/null || true)
fi

if [[ -n $modinfo_out ]]; then
  has_accel_alias=0
  has_gyro_alias=0
  if grep -qE "alias:[[:space:]]+of:.*C${expected_accel_compat}($|C\*)" <<<"$modinfo_out"; then
    has_accel_alias=1
  fi
  if grep -qE "alias:[[:space:]]+of:.*C${expected_gyro_compat}($|C\*)" <<<"$modinfo_out"; then
    has_gyro_alias=1
  fi
  if ((has_accel_alias && has_gyro_alias)); then
    pass_check "kernel_aop_motion_driver" "aop_motion advertises $expected_accel_compat and $expected_gyro_compat"
  else
    aliases=$(awk '/^alias:[[:space:]]+of:/ { printf "%s%s", (n++ ? "," : ""), $2 }' <<<"$modinfo_out")
    gap_check "kernel_aop_motion_driver" "aop_motion lacks $expected_accel_compat / $expected_gyro_compat (aliases: ${aliases:-none}; needs aurora-silicon/linux#4441)"
  fi
else
  warn_check "kernel_aop_motion_driver" "modinfo aop_motion unavailable"
fi

# 6. AOP platform subdevices (accel.*, gyro.*, devmotion6.*).
plat_dir="$sys_dir/bus/platform/devices"
check_plat_service() {
  local svc=$1
  local found="" dev drv line
  if [[ -d $plat_dir ]]; then
    for dev in "$plat_dir"/"${svc}".*; do
      [[ -e $dev ]] || continue
      found=$(basename "$dev")
      drv=""
      if [[ -L "$dev/driver" ]]; then
        drv=$(basename "$(readlink -f "$dev/driver" 2>/dev/null || readlink "$dev/driver")")
      elif [[ -r "$dev/uevent" ]]; then
        while IFS= read -r line; do
          if [[ $line == DRIVER=* ]]; then
            drv=${line#DRIVER=}
            break
          fi
        done <"$dev/uevent"
      fi
      printf '%s:%s\n' "$found" "${drv:-unbound}"
      return 0
    done
  fi
  printf 'absent:none\n'
}

accel_plat=$(check_plat_service accel)
gyro_plat=$(check_plat_service gyro)
devm_plat=$(check_plat_service devmotion6)
accel_drv=${accel_plat#*:}
gyro_drv=${gyro_plat#*:}

if [[ $accel_drv != "unbound" && $accel_drv != "none" && $gyro_drv != "unbound" && $gyro_drv != "none" ]]; then
  pass_check "aop_platform_subdevices" "accel=${accel_plat} gyro=${gyro_plat} devmotion6=${devm_plat}"
elif [[ $accel_drv == "unbound" || $gyro_drv == "unbound" ]]; then
  gap_check "aop_platform_subdevices" "AOP announced accel/gyro but platform devices are unbound (accel=${accel_plat} gyro=${gyro_plat} devmotion6=${devm_plat})"
else
  gap_check "aop_platform_subdevices" "no AOP accel/gyro platform subdevices found (accel=${accel_plat} gyro=${gyro_plat} devmotion6=${devm_plat})"
fi

# 7-9. IIO devices: accelerometer, gyroscope, devmotion6 (quaternion-only).
iio_root="$sys_dir/bus/iio/devices"
accel_dev=""
gyro_dev=""
devm_dev=""
iio_names=()

if [[ -d $iio_root ]]; then
  for d in "$iio_root"/iio:device*; do
    [[ -d $d ]] || continue
    dname="unnamed"
    [[ -r "$d/name" ]] && dname=$(tr -d '\r\n' <"$d/name")
    iio_names+=("$(basename "$d")=$dname")
    if [[ -z $accel_dev ]] && { [[ -e "$d/in_accel_x_raw" || -e "$d/in_accel_x_input" ]]; }; then
      accel_dev=$d
    fi
    if [[ -z $gyro_dev ]] && { [[ -e "$d/in_anglvel_x_raw" || -e "$d/in_anglvel_x_input" ]]; }; then
      gyro_dev=$d
    fi
    if [[ -z $devm_dev ]] && { [[ -e "$d/in_rot_quaternion_raw" || -e "$d/in_rot_quaternion_input" || $dname == "aop-sensors-devmotion6" ]]; }; then
      devm_dev=$d
    fi
  done
fi

iio_summary=$(IFS=,; echo "${iio_names[*]:-none}")

read_iio_axis() {
  local dir=$1 channel=$2 axis=$3
  local stem="in_${channel}_${axis}"
  local raw scale
  if [[ -r "$dir/${stem}_input" ]]; then
    tr -d ' \r\n' <"$dir/${stem}_input"
    return 0
  fi
  [[ -r "$dir/${stem}_raw" ]] || return 1
  raw=$(tr -d ' \r\n' <"$dir/${stem}_raw" 2>/dev/null) || return 1
  [[ -n $raw ]] || return 1
  scale=""
  if [[ -r "$dir/${stem}_scale" ]]; then
    scale=$(tr -d ' \r\n' <"$dir/${stem}_scale" 2>/dev/null || true)
  elif [[ -r "$dir/in_${channel}_scale" ]]; then
    scale=$(tr -d ' \r\n' <"$dir/in_${channel}_scale" 2>/dev/null || true)
  fi
  if [[ -n $scale ]]; then
    awk -v r="$raw" -v s="$scale" 'BEGIN { printf "%.6f\n", r * s }'
  else
    printf '%s\n' "$raw"
  fi
}

# 7. IIO accelerometer.
if [[ -n $accel_dev ]]; then
  aname=$(tr -d '\r\n' <"$accel_dev/name" 2>/dev/null || echo "unnamed")
  ax=$(read_iio_axis "$accel_dev" accel x || true)
  ay=$(read_iio_axis "$accel_dev" accel y || true)
  az=$(read_iio_axis "$accel_dev" accel z || true)
  if [[ -n $ax && -n $ay && -n $az ]]; then
    mag_status=$(awk -v x="$ax" -v y="$ay" -v z="$az" 'BEGIN {
      m = sqrt(x*x + y*y + z*z);
      diff = m - 9.8; if (diff < 0) diff = -diff;
      ok = (diff <= 9.8 * 0.15) ? "OK" : "BAD";
      printf "%s %.2f\n", ok, m;
    }')
    ok_flag=${mag_status%% *}
    mag=${mag_status#* }
    if [[ $ok_flag == "OK" ]]; then
      pass_check "iio_accelerometer" "$(basename "$accel_dev") ($aname): x=$ax y=$ay z=$az m/s^2, |a|=$mag m/s^2"
    else
      fail_check "iio_accelerometer" "$(basename "$accel_dev") ($aname): |a|=$mag m/s^2 outside 9.8 +/-15% (x=$ax y=$ay z=$az)"
    fi
  else
    fail_check "iio_accelerometer" "$(basename "$accel_dev") ($aname) registered but channels unreadable (x=${ax:-err} y=${ay:-err} z=${az:-err})"
  fi
else
  gap_check "iio_accelerometer" "no IIO accelerometer among ${#iio_names[@]} devices ($iio_summary)"
fi

# 8. IIO gyroscope.
if [[ -n $gyro_dev ]]; then
  gname=$(tr -d '\r\n' <"$gyro_dev/name" 2>/dev/null || echo "unnamed")
  gx=$(read_iio_axis "$gyro_dev" anglvel x || true)
  gy=$(read_iio_axis "$gyro_dev" anglvel y || true)
  gz=$(read_iio_axis "$gyro_dev" anglvel z || true)
  if [[ -n $gx && -n $gy && -n $gz ]]; then
    gyro_status=$(awk -v x="$gx" -v y="$gy" -v z="$gz" 'BEGIN {
      if (x < 0) x = -x; if (y < 0) y = -y; if (z < 0) z = -z;
      m = x; if (y > m) m = y; if (z > m) m = z;
      ok = (m <= 0.35) ? "OK" : "BAD";
      printf "%s %.4f\n", ok, m;
    }')
    ok_flag=${gyro_status%% *}
    gmax=${gyro_status#* }
    if [[ $ok_flag == "OK" ]]; then
      pass_check "iio_gyroscope" "$(basename "$gyro_dev") ($gname): x=$gx y=$gy z=$gz rad/s (max=$gmax <= 0.35)"
    else
      fail_check "iio_gyroscope" "$(basename "$gyro_dev") ($gname): max=$gmax rad/s exceeds 0.35 at rest (x=$gx y=$gy z=$gz)"
    fi
  else
    fail_check "iio_gyroscope" "$(basename "$gyro_dev") ($gname) registered but channels unreadable (x=${gx:-err} y=${gy:-err} z=${gz:-err})"
  fi
else
  gap_check "iio_gyroscope" "no IIO gyroscope among ${#iio_names[@]} devices ($iio_summary)"
fi

# 9. IIO devmotion6 (quaternion-only fusion).
if [[ -n $devm_dev ]]; then
  mname=$(tr -d '\r\n' <"$devm_dev/name" 2>/dev/null || echo "unnamed")
  if ((probe_devmotion)); then
    qfile="$devm_dev/in_rot_quaternion_raw"
    q_is_input=0
    if [[ -r "$devm_dev/in_rot_quaternion_input" ]]; then
      qfile="$devm_dev/in_rot_quaternion_input"
      q_is_input=1
    fi
    qscale=""
    if ((!q_is_input)) && [[ -r "$devm_dev/in_rot_quaternion_scale" ]]; then
      qscale=$(tr -d ' \r\n' <"$devm_dev/in_rot_quaternion_scale" 2>/dev/null || true)
    fi
    if qval=$(cat "$qfile" 2>/dev/null) && [[ -n $qval ]]; then
      qnorm=$(awk -v q="$qval" -v is_input="$q_is_input" -v qscale="$qscale" 'BEGIN {
        n = split(q, a);
        if (n < 4) { printf "BAD %d fields\n", n; exit }
        if (is_input == 1) {
          s = 1.0; label = "norm";
        } else if (qscale != "" && (qscale + 0) > 0) {
          s = qscale + 0; label = "norm";
        } else {
          s = 1.0 / 1073741824.0; label = "Q30 norm";
        }
        w = a[1]*s; x = a[2]*s; y = a[3]*s; z = a[4]*s;
        norm = sqrt(w*w + x*x + y*y + z*z);
        ok = (norm >= 0.95 && norm <= 1.05) ? "OK" : "BAD";
        printf "%s %.4f %s\n", ok, norm, label;
      }')
      qok=${qnorm%% *}
      qrest=${qnorm#* }
      qmag=${qrest%% *}
      qlabel=${qrest#* }
      if [[ $qok == "OK" ]]; then
        pass_check "iio_devmotion6" "$(basename "$devm_dev") ($mname): quaternion-only fusion live ($qlabel=$qmag)"
      else
        fail_check "iio_devmotion6" "$(basename "$devm_dev") ($mname): quaternion sample malformed or non-unit (raw='$qval', $qlabel=$qmag)"
      fi
    else
      warn_check "iio_devmotion6" "$(basename "$devm_dev") ($mname): quaternion-only fusion returned ENODATA/unreadable (expected while accel/gyro are uncalibrated)"
    fi
  else
    pass_check "iio_devmotion6" "$(basename "$devm_dev") ($mname): quaternion-only orientation fusion (not an accel/gyro; pass --probe-devmotion to read)"
  fi
else
  pass_check "iio_devmotion6" "not present (optional orientation-fusion IIO device)"
fi

# 10. Installed omarchy-m-test hwread.py / sensors.py status.
find_newest_py() {
  local rel=$1
  local best="" best_mtime=-1 f mtime
  shopt -s nullglob
  local candidates=(
    "$root/home"/*/.local/share/lab/engine/*/omarchy-m-test/omarchy_m_test/"$rel"
    "$root/home"/*/.local/share/omarchy-m-test/omarchy_m_test/"$rel"
    "$root/usr/lib/python"*/site-packages/omarchy_m_test/"$rel"
  )
  shopt -u nullglob
  for f in "${candidates[@]}"; do
    [[ -r $f ]] || continue
    mtime=$(stat -c '%Y' "$f" 2>/dev/null || echo 0)
    if ((mtime > best_mtime)); then
      best=$f
      best_mtime=$mtime
    fi
  done
  printf '%s\n' "$best"
}

if ((!hwread_explicit)); then
  hwread_py=$(find_newest_py hwread.py)
fi
if ((!sensors_explicit)); then
  sensors_py=$(find_newest_py sensors.py)
fi

if [[ -n $hwread_py && -r $hwread_py && -n $sensors_py && -r $sensors_py ]]; then
  has_soc_bus=0
  has_quat_diag=0
  grep -qF "_SOC_BUS" "$hwread_py" && grep -qF "in_rot_quaternion_raw" "$hwread_py" && has_soc_bus=1
  grep -qF "_orientation_only" "$sensors_py" && has_quat_diag=1
  if ((has_soc_bus && has_quat_diag)); then
    pass_check "omarchy_m_test_sensors" "patched ($hwread_py, $sensors_py) with soc@* AOP bus + quaternion-only devmotion6 diagnostics"
  else
    warn_check "omarchy_m_test_sensors" "installed omarchy-m-test ($hwread_py) predates patches/omarchy-m-test-sensors-soc-bus.patch (still passes sensors.motion once #4441 accel/gyro are live)"
  fi
else
  warn_check "omarchy_m_test_sensors" "installed omarchy-m-test hwread.py/sensors.py not found under $root"
fi

echo
if ((fails > 0)); then
  printf 'RESULT: FAIL (%d fail, %d warn)\n' "$fails" "$warns"
  exit 1
fi
printf 'RESULT: PASS (%d fail, %d warn)\n' "$fails" "$warns"
exit 0
