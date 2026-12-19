#!/bin/bash
# Read-only check for early DRM/fbdev XR24 format warnings on DCP firmware 27
# and gpu*-thermal power_allocator sustainable-power warnings/sysfs state on
# Apple T6041 (J616c) (OMS-69, JOURNEY 9.106).
#
# Usage:
#   bash tools/early-drm-thermal-check.sh [--dmesg PATH | --boot SPEC] \
#     [--thermal-dir DIR | --skip-thermal] [--allow-xr24-fbdev-warn] \
#     [--require-gpu-zones]
#
# Environment overrides (also accepted for host tests):
#   DMESG_FILE    path to a captured kernel log file (optional; else
#                 journalctl -k -b [SPEC] --no-pager, falling back to dmesg)
#   JOURNAL_BOOT  boot specifier passed to journalctl -b (e.g. 0, -1)
#   THERMAL_DIR   path to thermal sysfs root (default: /sys/class/thermal)
#
# Exit codes:
#   0  zero early DRM format/fbdev errors (or only tolerated fw27 XR24 fbdev
#      warnings with --allow-xr24-fbdev-warn and working appledrmfb), zero
#      thermal power_allocator/cooling-map warnings/errors, and all inspected
#      gpu*-thermal zones under power_allocator have non-zero
#      sustainable_power, initialized PID gains, and bound cooling devices
#   1  one or more DRM format/fbdev or thermal warnings/errors found (or zero
#      gpu*-thermal zones found when --require-gpu-zones is set)
#   2  usage error, unreadable input file/dir, or no kernel log source available
set -euo pipefail

dmesg_file=${DMESG_FILE:-}
dmesg_explicit=0
if [[ -n $dmesg_file ]]; then dmesg_explicit=1; fi

boot_spec=${JOURNAL_BOOT:-}
boot_explicit=0
if [[ -n $boot_spec ]]; then boot_explicit=1; fi

thermal_dir=${THERMAL_DIR:-/sys/class/thermal}
thermal_explicit=0
if [[ -n ${THERMAL_DIR:-} ]]; then thermal_explicit=1; fi

skip_thermal=0
allow_xr24_fbdev_warn=0
require_gpu_zones=0

usage() {
  cat >&2 <<'EOF'
usage: early-drm-thermal-check.sh [--dmesg PATH | --boot SPEC] [--thermal-dir DIR | --skip-thermal] [--allow-xr24-fbdev-warn] [--require-gpu-zones]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --dmesg)
      (($# >= 2)) || usage
      dmesg_file=$2
      dmesg_explicit=1
      shift
      ;;
    --boot)
      (($# >= 2)) || usage
      boot_spec=$2
      boot_explicit=1
      shift
      ;;
    --thermal-dir)
      (($# >= 2)) || usage
      thermal_dir=$2
      thermal_explicit=1
      shift
      ;;
    --skip-thermal) skip_thermal=1 ;;
    --allow-xr24-fbdev-warn) allow_xr24_fbdev_warn=1 ;;
    --require-gpu-zones) require_gpu_zones=1 ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
  shift
done

if ((dmesg_explicit && boot_explicit)); then
  echo "early-drm-thermal-check: --dmesg and --boot cannot be combined" >&2
  exit 2
fi

if ((skip_thermal && thermal_explicit)); then
  echo "early-drm-thermal-check: --thermal-dir and --skip-thermal cannot be combined" >&2
  exit 2
fi

if ((skip_thermal && require_gpu_zones)); then
  echo "early-drm-thermal-check: --require-gpu-zones and --skip-thermal cannot be combined" >&2
  exit 2
fi

if ((dmesg_explicit)); then
  if [[ ! -f $dmesg_file || ! -r $dmesg_file ]]; then
    echo "early-drm-thermal-check: dmesg file unreadable ($dmesg_file)" >&2
    exit 2
  fi
fi

if ((!skip_thermal)); then
  if [[ ! -d $thermal_dir || ! -r $thermal_dir ]]; then
    echo "early-drm-thermal-check: thermal directory unreadable ($thermal_dir)" >&2
    exit 2
  fi
fi

log_source=""
log_text=""
if ((dmesg_explicit)); then
  log_source=$dmesg_file
elif ((boot_explicit)); then
  if command -v journalctl >/dev/null 2>&1 &&
     log_text=$(journalctl -k -b "$boot_spec" --no-pager 2>/dev/null) &&
     [[ -n $log_text ]]; then
    log_source="journalctl (-b $boot_spec)"
  else
    echo "early-drm-thermal-check: unable to read kernel log for boot $boot_spec via journalctl" >&2
    exit 2
  fi
elif command -v journalctl >/dev/null 2>&1 &&
     log_text=$(journalctl -k -b --no-pager 2>/dev/null) &&
     [[ -n $log_text ]]; then
  log_source="journalctl"
elif command -v dmesg >/dev/null 2>&1 &&
     log_text=$(dmesg 2>/dev/null) &&
     [[ -n $log_text ]]; then
  log_source="dmesg"
else
  echo "early-drm-thermal-check: unable to read kernel log (pass --dmesg PATH or run with journalctl/dmesg access)" >&2
  exit 2
fi

# Single-pass full-EOF parser (never exits early, avoiding SIGPIPE on large logs).
# Handles both `dmesg` (`[  1.234] ...`) and `journalctl -k` (`Dec 02 ... kernel: ...`).
awk_prog='
  BEGIN {
    drm_apple_init = 0
    drm_fbdev_ok = 0
    fmt_unsup_total = 0
    fmt_xr24_total = 0
    fmt_n = 0
    no_compat_fmt = 0
    fbdev_err_total = 0
    dcp_fmt_warn = 0

    tz_est_total = 0
    tz_est_n = 0
    tz_pa_err = 0
    tz_other_err = 0
  }
  function note_fmt(f) {
    if (f == "") f = "unknown"
    fmt_unsup_total++
    if (f == "XR24") fmt_xr24_total++
    if (!(f in fmt_seen)) {
      fmt_seen[f] = 1
      fmt_order[++fmt_n] = f
    }
    fmt_cnt[f]++
  }
  function note_tz_est(z) {
    if (z == "") z = "unknown"
    tz_est_total++
    if (!(z in tz_est_seen)) {
      tz_est_seen[z] = 1
      tz_est_order[++tz_est_n] = z
    }
    tz_est_cnt[z]++
  }

  # --- Early DRM / appledrm / fbdev ---
  /\[drm\] Initialized apple [0-9.]+ for / {
    drm_apple_init++
    next
  }
  /apple-drm [A-Za-z0-9_.:-]+: \[drm\] fb[0-9]+: appledrmfb frame buffer device/ {
    drm_fbdev_ok++
    next
  }
  /apple-drm [A-Za-z0-9_.:-]+: \[drm\] format [^[:space:]]+ .* not supported/ {
    fmt = "unknown"
    if (match($0, /\[drm\] format [^[:space:]]+/)) {
      fmt = substr($0, RSTART + 13, RLENGTH - 13)
    }
    note_fmt(fmt)
    next
  }
  /apple-drm [A-Za-z0-9_.:-]+: \[drm\] No compatible format found/ {
    no_compat_fmt++
    next
  }
  /(apple-drm|apple-dcp) [A-Za-z0-9_.:-]+: .*fbdev: Failed to setup emulation/ {
    fbdev_err_total++
    next
  }
  /(apple-drm|apple-dcp) [A-Za-z0-9_.:-]+: .*No usable display surfaces/ {
    fbdev_err_total++
    next
  }
  /DRM format [0-9A-Fa-f]+ not supported in DCP/ {
    dcp_fmt_warn++
    next
  }

  # --- Thermal zones / power_allocator / cooling-maps ---
  /thermal thermal_zone[0-9]+: power_allocator: sustainable_power will be estimated/ {
    z = "unknown"
    if (match($0, /thermal_zone[0-9]+/)) {
      z = substr($0, RSTART, RLENGTH)
    }
    note_tz_est(z)
    next
  }
  /thermal thermal_zone[0-9]+: power_allocator: ((binding|allocation) failed|.* is not a power actor)/ {
    tz_pa_err++
    next
  }
  /thermal thermal_zone[0-9]+:/ {
    lo = tolower($0)
    if (lo ~ /(failed|error|invalid|cannot|unable)/) {
      tz_other_err++
    }
    next
  }
  /(thermal_sys:|thermal-zones|cooling-maps|thermal_of|of_thermal)/ {
    lo = tolower($0)
    if (lo ~ /(failed|error|missing|invalid|cannot|unable|wrong trip|couldn.t get)/) {
      tz_other_err++
    }
    next
  }

  END {
    fmt_detail = "none"
    if (fmt_n > 0) {
      fmt_detail = fmt_order[1] "(x" fmt_cnt[fmt_order[1]] ")"
      for (i = 2; i <= fmt_n; i++) {
        k = fmt_order[i]
        fmt_detail = fmt_detail "," k "(x" fmt_cnt[k] ")"
      }
    }
    tz_detail = "none"
    if (tz_est_n > 0) {
      tz_detail = tz_est_order[1]
      for (i = 2; i <= tz_est_n; i++) {
        tz_detail = tz_detail "," tz_est_order[i]
      }
    }
    printf "%d\t%d\t%d\t%d\t%s\t%d\t%d\t%d\t%d\t%s\t%d\t%d\n", \
      drm_apple_init, drm_fbdev_ok, fmt_unsup_total, fmt_xr24_total, fmt_detail, \
      no_compat_fmt, fbdev_err_total, dcp_fmt_warn, \
      tz_est_total, tz_detail, tz_pa_err, tz_other_err
  }
'

if ((dmesg_explicit)); then
  parsed=$(awk "$awk_prog" "$dmesg_file")
else
  parsed=$(awk "$awk_prog" <<<"$log_text")
fi

IFS=$'\t' read -r drm_apple_init drm_fbdev_ok fmt_unsup_total fmt_xr24_total fmt_detail \
  no_compat_fmt fbdev_err_total dcp_fmt_warn \
  tz_est_total tz_est_zones tz_pa_err tz_other_err <<<"$parsed"

# Inspect /sys/class/thermal (or --thermal-dir) read-only.
declare -A zone_type_map=()
cpu_die_sp="unknown"
gpu_zone_count=0
gpu_zero_sp=0
gpu_uninit_pid=0
gpu_missing_cdev=0
gpu_gated_temp=0
gpu_temp_err=0
gpu_zone_lines=()
failures=()

read_sysfs_line() {
  local path=$1
  local val=""
  if [[ -r $path ]] && IFS= read -r val <"$path" 2>/dev/null; then
    printf '%s' "$val"
    return 0
  fi
  return 1
}

if ((!skip_thermal)); then
  # Collect thermal_zone* sorted numerically by suffix.
  zone_paths=()
  while IFS= read -r zp; do
    [[ -n $zp ]] && zone_paths+=("$zp")
  done < <(
    shopt -s nullglob
    for z in "$thermal_dir"/thermal_zone*; do
      [[ -d $z ]] || continue
      bn=${z##*/}
      num=${bn#thermal_zone}
      [[ $num =~ ^[0-9]+$ ]] || continue
      printf '%d\t%s\n' "$num" "$z"
    done | LC_ALL=C sort -n -k1,1 | cut -f2-
  )

  for z in "${zone_paths[@]}"; do
    bn=${z##*/}
    ztype=$(read_sysfs_line "$z/type" || true)
    [[ -n $ztype ]] || continue
    zone_type_map["$bn"]=$ztype

    if [[ $ztype == "cpu-die-thermal" ]]; then
      sp_val=$(read_sysfs_line "$z/sustainable_power" || true)
      if [[ $sp_val =~ ^[0-9]+$ ]]; then
        cpu_die_sp=$sp_val
      fi
      continue
    fi

    [[ $ztype =~ ^gpu[0-9]+-thermal$ ]] || continue
    gpu_zone_count=$((gpu_zone_count + 1))

    policy=$(read_sysfs_line "$z/policy" || echo "unknown")
    sp=$(read_sysfs_line "$z/sustainable_power" || echo "missing")
    k_po=$(read_sysfs_line "$z/k_po" || echo "missing")
    k_pu=$(read_sysfs_line "$z/k_pu" || echo "missing")
    k_i=$(read_sysfs_line "$z/k_i" || echo "missing")

    passive_trips=0
    shopt -s nullglob
    for tp in "$z"/trip_point_*_type; do
      tval=$(read_sysfs_line "$tp" || true)
      if [[ $tval == "passive" ]]; then
        passive_trips=$((passive_trips + 1))
      fi
    done

    cdevs=0
    for cd in "$z"/cdev[0-9]*; do
      [[ ${cd##*/} =~ ^cdev[0-9]+$ ]] || continue
      [[ -e $cd || -L $cd ]] && cdevs=$((cdevs + 1))
    done
    shopt -u nullglob

    temp_state="missing"
    if [[ -e $z/temp ]]; then
      temp_out=""
      temp_rc=0
      temp_out=$(LC_ALL=C cat "$z/temp" 2>&1) || temp_rc=$?
      if ((temp_rc == 0)) && [[ $temp_out =~ ^-?[0-9]+$ ]]; then
        temp_state="${temp_out}mC"
      elif ((temp_rc != 0)) && [[ $temp_out == *"No data available"* ]]; then
        temp_state="gated(ENODATA)"
        gpu_gated_temp=$((gpu_gated_temp + 1))
      else
        temp_state="error"
        gpu_temp_err=$((gpu_temp_err + 1))
        failures+=("$ztype ($bn): unexpected error reading temp")
      fi
    fi

    gpu_zone_lines+=("gpu_thermal_zone: $bn type=$ztype policy=$policy sustainable_power=$sp k_po=$k_po k_pu=$k_pu k_i=$k_i cdevs=$cdevs passive_trips=$passive_trips temp=$temp_state")

    if [[ $policy == "power_allocator" ]] && ((passive_trips > 0)); then
      if [[ ! $sp =~ ^[0-9]+$ ]] || ((sp == 0)); then
        gpu_zero_sp=$((gpu_zero_sp + 1))
        failures+=("$ztype ($bn): sustainable_power=$sp under power_allocator (missing sustainable-power in DT; estimated fallback ~5.7-6.8 W vs cpu-die-thermal ${cpu_die_sp} mW)")
      fi
      if [[ $k_po =~ ^-?[0-9]+$ && $k_pu =~ ^-?[0-9]+$ ]]; then
        if ((k_po == 0 || k_pu == 0)); then
          gpu_uninit_pid=$((gpu_uninit_pid + 1))
          failures+=("$ztype ($bn): uninitialized power_allocator PID gains (k_po=$k_po k_pu=$k_pu k_i=$k_i)")
        fi
      fi
    fi

    if ((passive_trips > 0 && cdevs == 0)); then
      gpu_missing_cdev=$((gpu_missing_cdev + 1))
      failures+=("$ztype ($bn): passive trips present ($passive_trips) but 0 cooling devices bound")
    fi
  done

  if ((require_gpu_zones && gpu_zone_count == 0)); then
    failures+=("no gpu*-thermal zones found under $thermal_dir (--require-gpu-zones)")
  fi
fi

# Annotate logged thermal_zoneN names with their sysfs type when available.
tz_est_annotated="none"
if [[ $tz_est_zones != "none" ]]; then
  IFS=',' read -r -a tz_arr <<<"$tz_est_zones"
  annotated=()
  for zn in "${tz_arr[@]}"; do
    if [[ -n ${zone_type_map[$zn]:-} ]]; then
      annotated+=("${zn}(${zone_type_map[$zn]})")
    else
      annotated+=("$zn")
    fi
  done
  IFS=','
  tz_est_annotated="${annotated[*]}"
  unset IFS
fi

# Evaluate early DRM / fbdev conditions.
if ((fbdev_err_total > 0)); then
  failures+=("found $fbdev_err_total appledrm fbdev setup failure(s)")
fi

if ((dcp_fmt_warn > 0)); then
  failures+=("found $dcp_fmt_warn unsupported DCP surface format warning(s)")
fi

# Non-XR24 unsupported formats always fail; XR24 + No compatible format fail unless
# --allow-xr24-fbdev-warn is passed AND appledrmfb registered cleanly.
non_xr24_unsup=$((fmt_unsup_total - fmt_xr24_total))
if ((non_xr24_unsup > 0)); then
  failures+=("found $non_xr24_unsup non-XR24 unsupported DRM format warning(s) ($fmt_detail)")
fi

if ((fmt_xr24_total > 0 || no_compat_fmt > 0)); then
  if ((allow_xr24_fbdev_warn && drm_fbdev_ok > 0)); then
    :
  elif ((drm_apple_init > 0 && drm_fbdev_ok == 0)); then
    failures+=("early DRM fbdev probe rejected XR24 (xr24_unsupported=$fmt_xr24_total no_compatible_format=$no_compat_fmt) and appledrmfb did not register")
  else
    failures+=("early DRM fbdev probe rejected XR24 (xr24_unsupported=$fmt_xr24_total no_compatible_format=$no_compat_fmt appledrmfb_registered=$drm_fbdev_ok; fw27 primary planes omit XR24 due to xrgb_is_alpha)")
  fi
fi

# Evaluate thermal log conditions.
if ((tz_est_total > 0)); then
  failures+=("found $tz_est_total power_allocator sustainable_power estimation warning(s) ($tz_est_annotated)")
fi

if ((tz_pa_err > 0)); then
  failures+=("found $tz_pa_err power_allocator binding/allocation/actor failure(s)")
fi

if ((tz_other_err > 0)); then
  failures+=("found $tz_other_err thermal zone / cooling-map error(s) in kernel log")
fi

printf 'source: %s\n' "$log_source"
if ((skip_thermal)); then
  printf 'thermal_dir: skipped\n'
else
  printf 'thermal_dir: %s\n' "$thermal_dir"
fi
printf 'drm_apple_init: %d\n' "$drm_apple_init"
printf 'drm_fbdev_registered: %d\n' "$drm_fbdev_ok"
printf 'drm_format_unsupported: total=%d xr24=%d detail=%s\n' \
  "$fmt_unsup_total" "$fmt_xr24_total" "$fmt_detail"
printf 'drm_no_compat_format: %d\n' "$no_compat_fmt"
printf 'drm_fbdev_errors: fbdev=%d dcp_format=%d\n' "$fbdev_err_total" "$dcp_fmt_warn"
printf 'thermal_sustainable_est_warns: total=%d zones=%s\n' \
  "$tz_est_total" "$tz_est_annotated"
printf 'thermal_log_errors: power_allocator=%d other=%d\n' "$tz_pa_err" "$tz_other_err"
if ((!skip_thermal)); then
  printf 'cpu_die_sustainable_power_mw: %s\n' "$cpu_die_sp"
  printf 'gpu_thermal_zones: count=%d zero_sustainable=%d uninit_pid=%d missing_cdev=%d gated_temp=%d temp_errors=%d\n' \
    "$gpu_zone_count" "$gpu_zero_sp" "$gpu_uninit_pid" "$gpu_missing_cdev" "$gpu_gated_temp" "$gpu_temp_err"
  for line in "${gpu_zone_lines[@]}"; do
    printf '%s\n' "$line"
  done
fi

if ((${#failures[@]} > 0)); then
  for msg in "${failures[@]}"; do
    printf 'FAIL: %s\n' "$msg" >&2
  done
  exit 1
fi
