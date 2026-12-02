#!/bin/bash
# Read-only check for Omarchy / power-profiles-daemon battery power-profile
# behavior and CPU governor pinning (OMS-61, JOURNEY 9.108).
#
# Inspects:
#   - /sys/class/power_supply/* (external AC/USB online state + system battery
#     status/capacity/power_now, never reading serial numbers)
#   - UPower OnBattery property via busctl (cross-checked against sysfs)
#   - powerprofilesctl list + query-battery-aware + /var/lib/power-profiles-daemon/state.ini
#   - /sys/devices/system/cpu/cpufreq/boost and policy*/scaling_{driver,governor,*_freq}
#   - Omarchy per-source state ($XDG_STATE_HOME/omarchy/powerprofiles/{ac,battery}),
#     /etc/tmpfiles.d/omarchy-power-profiles.conf, /usr/share/omarchy power-profile
#     scripts/shell hooks, and legacy udev rules
#
# Usage:
#   bash tools/battery-power-profile-check.sh \
#     [--allow-battery-performance] [--require-platform-profile] \
#     [--require-sysfs-fallback] \
#     [--power-supply-dir PATH] [--cpufreq-dir PATH] [--state-ini PATH] \
#     [--ppd-output PATH] [--ppd-battery-aware-output PATH] [--ppd-cmd CMD] \
#     [--upower-output PATH] [--busctl-cmd CMD] \
#     [--omarchy-state-dir PATH] [--omarchy-dir PATH] \
#     [--tmpfiles-path PATH] [--udev-rules-dir PATH]
#
# Exit codes:
#   0  power profile and CPU governors are healthy for the current power source,
#      no saved battery=performance override (unless --allow-battery-performance),
#      Omarchy power-profile wiring intact, and any --require-* checks passed
#   1  performance profile or governor pinned on battery, saved Omarchy battery
#      preference set to performance, governor/profile mismatch, UPower/sysfs
#      disagreement, missing power-profile wiring, or failed --require-* check
#   2  usage error or explicit input file/directory unreadable
set -euo pipefail

allow_battery_performance=0
require_platform_profile=0
require_sysfs_fallback=0

power_supply_dir=${POWER_SUPPLY_DIR:-/sys/class/power_supply}
power_supply_explicit=0
[[ -n ${POWER_SUPPLY_DIR:-} ]] && power_supply_explicit=1

cpufreq_dir=${CPUFREQ_DIR:-/sys/devices/system/cpu/cpufreq}
cpufreq_explicit=0
[[ -n ${CPUFREQ_DIR:-} ]] && cpufreq_explicit=1

state_ini=${PPD_STATE_INI:-/var/lib/power-profiles-daemon/state.ini}
state_ini_explicit=0
[[ -n ${PPD_STATE_INI:-} ]] && state_ini_explicit=1

ppd_output=${PPD_OUTPUT_FILE:-}
ppd_output_explicit=0
[[ -n $ppd_output ]] && ppd_output_explicit=1

ppd_ba_output=${PPD_BATTERY_AWARE_FILE:-}
ppd_ba_output_explicit=0
[[ -n $ppd_ba_output ]] && ppd_ba_output_explicit=1

ppd_cmd=${PPD_CMD:-powerprofilesctl}

upower_output=${UPOWER_OUTPUT_FILE:-}
upower_output_explicit=0
[[ -n $upower_output ]] && upower_output_explicit=1

busctl_cmd=${BUSCTL_CMD:-busctl}

omarchy_state_dir=${OMARCHY_POWERPROFILES_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/powerprofiles}

omarchy_dir=${OMARCHY_DIR:-/usr/share/omarchy}
omarchy_dir_explicit=0
[[ -n ${OMARCHY_DIR:-} ]] && omarchy_dir_explicit=1

tmpfiles_path=${OMARCHY_TMPFILES_PATH:-/etc/tmpfiles.d/omarchy-power-profiles.conf}
udev_rules_dir=${UDEV_RULES_DIR:-/etc/udev/rules.d}

usage() {
  cat >&2 <<'EOF'
usage: battery-power-profile-check.sh [--allow-battery-performance]
         [--require-platform-profile] [--require-sysfs-fallback]
         [--power-supply-dir PATH] [--cpufreq-dir PATH] [--state-ini PATH]
         [--ppd-output PATH] [--ppd-battery-aware-output PATH] [--ppd-cmd CMD]
         [--upower-output PATH] [--busctl-cmd CMD]
         [--omarchy-state-dir PATH] [--omarchy-dir PATH]
         [--tmpfiles-path PATH] [--udev-rules-dir PATH]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --allow-battery-performance) allow_battery_performance=1 ;;
    --require-platform-profile) require_platform_profile=1 ;;
    --require-sysfs-fallback) require_sysfs_fallback=1 ;;
    --power-supply-dir)
      (($# >= 2)) || usage
      power_supply_dir=$2
      power_supply_explicit=1
      shift
      ;;
    --cpufreq-dir)
      (($# >= 2)) || usage
      cpufreq_dir=$2
      cpufreq_explicit=1
      shift
      ;;
    --state-ini)
      (($# >= 2)) || usage
      state_ini=$2
      state_ini_explicit=1
      shift
      ;;
    --ppd-output)
      (($# >= 2)) || usage
      ppd_output=$2
      ppd_output_explicit=1
      shift
      ;;
    --ppd-battery-aware-output)
      (($# >= 2)) || usage
      ppd_ba_output=$2
      ppd_ba_output_explicit=1
      shift
      ;;
    --ppd-cmd)
      (($# >= 2)) || usage
      ppd_cmd=$2
      shift
      ;;
    --upower-output)
      (($# >= 2)) || usage
      upower_output=$2
      upower_output_explicit=1
      shift
      ;;
    --busctl-cmd)
      (($# >= 2)) || usage
      busctl_cmd=$2
      shift
      ;;
    --omarchy-state-dir)
      (($# >= 2)) || usage
      omarchy_state_dir=$2
      shift
      ;;
    --omarchy-dir)
      (($# >= 2)) || usage
      omarchy_dir=$2
      omarchy_dir_explicit=1
      shift
      ;;
    --tmpfiles-path)
      (($# >= 2)) || usage
      tmpfiles_path=$2
      shift
      ;;
    --udev-rules-dir)
      (($# >= 2)) || usage
      udev_rules_dir=$2
      shift
      ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
  shift
done

if ((power_supply_explicit)) && [[ ! -d $power_supply_dir || ! -r $power_supply_dir ]]; then
  echo "battery-power-profile-check: power_supply directory unreadable ($power_supply_dir)" >&2
  exit 2
fi
if ((cpufreq_explicit)) && [[ ! -d $cpufreq_dir || ! -r $cpufreq_dir ]]; then
  echo "battery-power-profile-check: cpufreq directory unreadable ($cpufreq_dir)" >&2
  exit 2
fi
if ((state_ini_explicit)) && [[ $state_ini != none ]] && [[ ! -f $state_ini || ! -r $state_ini ]]; then
  echo "battery-power-profile-check: state.ini file unreadable ($state_ini)" >&2
  exit 2
fi
if ((ppd_output_explicit)) && [[ ! -f $ppd_output || ! -r $ppd_output ]]; then
  echo "battery-power-profile-check: powerprofilesctl output unreadable ($ppd_output)" >&2
  exit 2
fi
if ((ppd_ba_output_explicit)) && [[ ! -f $ppd_ba_output || ! -r $ppd_ba_output ]]; then
  echo "battery-power-profile-check: query-battery-aware output unreadable ($ppd_ba_output)" >&2
  exit 2
fi
if ((upower_output_explicit)) && [[ ! -f $upower_output || ! -r $upower_output ]]; then
  echo "battery-power-profile-check: UPower output unreadable ($upower_output)" >&2
  exit 2
fi
if ((omarchy_dir_explicit)) && [[ $omarchy_dir != none ]] && [[ ! -d $omarchy_dir || ! -r $omarchy_dir ]]; then
  echo "battery-power-profile-check: omarchy directory unreadable ($omarchy_dir)" >&2
  exit 2
fi

read_trimmed() {
  local file=$1
  if [[ -f $file && -r $file ]]; then
    awk '{
      for (i = 1; i <= NF; i++) {
        out = (out == "" ? $i : out " " $i)
      }
    } END { print out }' "$file"
  fi
}

failures=()

# 1. Power supply inspection (sysfs, never reading serial_number or uevent).
has_sys_battery=0
bat_name="none"
bat_status="unknown"
bat_capacity="unknown"
bat_power_w="unknown"
bat_threshold="unknown"
ext_count=0
ext_online_count=0
ext_entries=()

if [[ -d $power_supply_dir && -r $power_supply_dir ]]; then
  shopt -s nullglob
  ps_dirs=("$power_supply_dir"/*)
  shopt -u nullglob
  for ps in "${ps_dirs[@]}"; do
    [[ -d $ps ]] || continue
    ps_type=$(read_trimmed "$ps/type")
    ps_base=$(basename "$ps")
    if [[ $ps_type == Battery ]]; then
      ps_present=$(read_trimmed "$ps/present")
      ps_scope=$(read_trimmed "$ps/scope")
      if [[ $ps_present == 1 && $ps_scope != Device ]]; then
        has_sys_battery=1
        if [[ $bat_name == none ]]; then
          bat_name=$ps_base
          bat_status=$(read_trimmed "$ps/status")
          bat_status=${bat_status:-unknown}
          bat_capacity=$(read_trimmed "$ps/capacity")
          bat_capacity=${bat_capacity:-unknown}
          raw_pwr=$(read_trimmed "$ps/power_now")
          if [[ $raw_pwr =~ ^-?[0-9]+$ ]]; then
            bat_power_w=$(awk -v uw="$raw_pwr" 'BEGIN { printf "%.2fW", (uw < 0 ? -uw : uw) / 1000000 }')
          fi
          raw_thr=$(read_trimmed "$ps/charge_control_end_threshold")
          if [[ -n $raw_thr ]]; then
            bat_threshold="${raw_thr}%"
          fi
        fi
      fi
    elif [[ $ps_type == Mains || $ps_type == USB ]]; then
      ps_online=$(read_trimmed "$ps/online")
      if [[ -n $ps_online ]]; then
        ext_count=$((ext_count + 1))
        ext_entries+=("${ps_base}(${ps_type})=${ps_online}")
        if [[ $ps_online == 1 ]]; then
          ext_online_count=$((ext_online_count + 1))
        fi
      fi
    fi
  done
fi

ac_online="unknown"
if ((ext_count > 0)); then
  if ((ext_online_count > 0)); then
    ac_online="yes"
  else
    ac_online="no"
  fi
fi

# 2. UPower OnBattery inspection.
upower_on_battery="unavail"
upower_raw=""
if [[ -n $upower_output ]]; then
  upower_raw=$(read_trimmed "$upower_output")
elif [[ $busctl_cmd != none ]] && command -v "$busctl_cmd" >/dev/null 2>&1; then
  upower_raw=$("$busctl_cmd" get-property org.freedesktop.UPower /org/freedesktop/UPower org.freedesktop.UPower OnBattery 2>/dev/null || true)
  upower_raw=$(awk '{ for (i = 1; i <= NF; i++) out = (out == "" ? $i : out " " $i) } END { print out }' <<<"$upower_raw")
fi

case $upower_raw in
  "b true") upower_on_battery="true" ;;
  "b false") upower_on_battery="false" ;;
  "") upower_on_battery="unavail" ;;
  *) upower_on_battery="invalid($upower_raw)" ;;
esac

# Effective on_battery decision (prefer sysfs when known; fall back to UPower).
on_battery="unknown"
if ((has_sys_battery)) && [[ $ac_online == no ]]; then
  on_battery="yes"
elif [[ $ac_online == yes ]]; then
  on_battery="no"
elif [[ $upower_on_battery == true ]]; then
  on_battery="yes"
elif [[ $upower_on_battery == false ]]; then
  on_battery="no"
fi

if ((has_sys_battery)) && [[ $ac_online == no && $upower_on_battery == false ]]; then
  failures+=("UPower reports OnBattery=false while sysfs shows battery present and all external supplies offline")
elif [[ $ac_online == yes && $upower_on_battery == true ]]; then
  failures+=("UPower reports OnBattery=true while sysfs shows external power online")
fi

# 3. power-profiles-daemon live state.
ppd_text=""
ppd_avail=0
if [[ -n $ppd_output ]]; then
  ppd_text=$(cat "$ppd_output")
  ppd_avail=1
elif [[ $ppd_cmd != none ]] && command -v "$ppd_cmd" >/dev/null 2>&1; then
  if ppd_text=$("$ppd_cmd" list 2>/dev/null); then
    ppd_avail=1
  fi
fi

ppd_active="unavail"
ppd_drivers="unavail"
ppd_cpu_drivers="unavail"
ppd_has_placeholder=0
ppd_has_platform_profile=0
ppd_missing_platform_profile=()

if ((ppd_avail)); then
  ppd_parsed=$(awk '
    BEGIN { cur = ""; active = "none"; n = 0 }
    /^(\*[[:space:]]+|[[:space:]]?[[:space:]]?)[a-zA-Z0-9_-]+:[[:space:]]*$/ {
      line = $0
      is_active = (line ~ /^[[:space:]]*\*/)
      sub(/^[[:space:]]*[*]?[[:space:]]*/, "", line)
      sub(/:[[:space:]]*$/, "", line)
      cur = line
      if (!(cur in seen)) {
        seen[cur] = 1
        order[++n] = cur
        pdrv[cur] = "none"
        cdrv[cur] = "none"
      }
      if (is_active) active = cur
      next
    }
    /^[[:space:]]*PlatformDriver:[[:space:]]*/ {
      if (cur != "") {
        val = $0
        sub(/^[[:space:]]*PlatformDriver:[[:space:]]*/, "", val)
        sub(/[[:space:]]+$/, "", val)
        pdrv[cur] = val
      }
      next
    }
    /^[[:space:]]*CpuDriver:[[:space:]]*/ {
      if (cur != "") {
        val = $0
        sub(/^[[:space:]]*CpuDriver:[[:space:]]*/, "", val)
        sub(/[[:space:]]+$/, "", val)
        cdrv[cur] = val
      }
      next
    }
    /^[[:space:]]*Driver:[[:space:]]*/ {
      if (cur != "" && pdrv[cur] == "none") {
        val = $0
        sub(/^[[:space:]]*Driver:[[:space:]]*/, "", val)
        sub(/[[:space:]]+$/, "", val)
        pdrv[cur] = val
      }
      next
    }
    END {
      if (n == 0) {
        print "EMPTY"
        exit 0
      }
      p_out = ""
      c_out = ""
      for (i = 1; i <= n; i++) {
        p = order[i]
        pp = p ":" pdrv[p]
        cp = p ":" cdrv[p]
        p_out = (p_out == "" ? pp : p_out "," pp)
        c_out = (c_out == "" ? cp : c_out "," cp)
      }
      printf "OK\t%s\t%s\t%s\n", active, c_out, p_out
    }
  ' <<<"$ppd_text")

  if [[ $ppd_parsed == EMPTY || -z $ppd_parsed ]]; then
    ppd_active="empty"
    ppd_drivers="empty"
    ppd_cpu_drivers="empty"
    failures+=("powerprofilesctl list returned no profiles")
  else
    IFS=$'\t' read -r _ ppd_active ppd_cpu_drivers ppd_drivers <<<"$ppd_parsed"
    IFS=',' read -r -a p_pairs <<<"$ppd_drivers"
    saw_perf=0
    saw_bal=0
    saw_ps=0
    for pair in "${p_pairs[@]}"; do
      prof=${pair%%:*}
      drv=${pair#*:}
      [[ $drv == placeholder ]] && ppd_has_placeholder=1
      [[ $drv == platform_profile ]] && ppd_has_platform_profile=1
      case $prof in
        performance)
          saw_perf=1
          [[ $drv != platform_profile ]] && ppd_missing_platform_profile+=("${prof}:${drv}")
          ;;
        balanced)
          saw_bal=1
          [[ $drv != platform_profile ]] && ppd_missing_platform_profile+=("${prof}:${drv}")
          ;;
        power-saver)
          saw_ps=1
          [[ $drv != platform_profile ]] && ppd_missing_platform_profile+=("${prof}:${drv}")
          ;;
      esac
    done
    ((saw_perf)) || ppd_missing_platform_profile+=("performance:absent")
    ((saw_bal)) || ppd_missing_platform_profile+=("balanced:absent")
    ((saw_ps)) || ppd_missing_platform_profile+=("power-saver:absent")
  fi
fi

if ((require_platform_profile)); then
  if ((!ppd_avail)); then
    failures+=("powerprofilesctl unavailable (--require-platform-profile)")
  elif ((ppd_has_placeholder)); then
    failures+=("powerprofilesctl fell back to PlatformDriver: placeholder ($ppd_drivers)")
  elif ((!ppd_has_platform_profile)) || ((${#ppd_missing_platform_profile[@]} > 0)); then
    bad=$(IFS=,; echo "${ppd_missing_platform_profile[*]}")
    failures+=("powerprofilesctl missing PlatformDriver: platform_profile (${bad:-$ppd_drivers})")
  fi
fi

# 4. powerprofilesctl query-battery-aware.
ppd_ba="unavail"
ppd_ba_raw=""
if [[ -n $ppd_ba_output ]]; then
  ppd_ba_raw=$(read_trimmed "$ppd_ba_output")
elif [[ $ppd_cmd != none ]] && command -v "$ppd_cmd" >/dev/null 2>&1; then
  ppd_ba_raw=$("$ppd_cmd" query-battery-aware 2>/dev/null || true)
  ppd_ba_raw=$(awk '{ for (i = 1; i <= NF; i++) out = (out == "" ? $i : out " " $i) } END { print out }' <<<"$ppd_ba_raw")
fi
if [[ -n $ppd_ba_raw ]]; then
  if [[ $ppd_ba_raw == *True* || $ppd_ba_raw == *true* ]]; then
    ppd_ba="true"
  elif [[ $ppd_ba_raw == *False* || $ppd_ba_raw == *false* ]]; then
    ppd_ba="false"
  else
    ppd_ba="unknown"
  fi
fi

# 5. /var/lib/power-profiles-daemon/state.ini inspection.
ini_status="skipped"
ini_profile="absent"
ini_ba="absent"
ini_cpu_drv="absent"
ini_plat_drv="absent"
if [[ $state_ini != none ]]; then
  if [[ -f $state_ini && -r $state_ini ]]; then
    ini_status="present"
    ini_parsed=$(awk '
      BEGIN { sec = ""; prof = "absent"; ba = "absent"; cdrv = "absent"; pdrv = "absent" }
      /^[[:space:]]*\[[^]]+\][[:space:]]*$/ {
        sec = $0
        sub(/^[[:space:]]*\[/, "", sec)
        sub(/\][[:space:]]*$/, "", sec)
        next
      }
      sec == "State" && /^[[:space:]]*[A-Za-z0-9_]+[[:space:]]*=/ {
        line = $0
        sub(/^[[:space:]]*/, "", line)
        idx = index(line, "=")
        key = substr(line, 1, idx - 1)
        val = substr(line, idx + 1)
        sub(/[[:space:]]+$/, "", key)
        sub(/^[[:space:]]+/, "", val)
        sub(/[[:space:]]+$/, "", val)
        if (key == "Profile") prof = val
        else if (key == "battery_aware") ba = val
        else if (key == "CpuDriver") cdrv = val
        else if (key == "PlatformDriver") pdrv = val
      }
      END { printf "%s\t%s\t%s\t%s\n", prof, ba, cdrv, pdrv }
    ' "$state_ini")
    IFS=$'\t' read -r ini_profile ini_ba ini_cpu_drv ini_plat_drv <<<"$ini_parsed"
  elif [[ -e $state_ini ]]; then
    ini_status="unreadable"
  else
    ini_status="missing"
  fi
fi

# 6. CPU cpufreq policies inspection (numeric policy order).
cpufreq_boost="absent"
policy_count=0
perf_gov_count=0
apple_cpufreq_count=0
policy_entries=()
perf_policies=()

if [[ -d $cpufreq_dir && -r $cpufreq_dir ]]; then
  if [[ -r $cpufreq_dir/boost ]]; then
    cpufreq_boost=$(read_trimmed "$cpufreq_dir/boost")
    cpufreq_boost=${cpufreq_boost:-empty}
  fi

  shopt -s nullglob
  raw_policies=("$cpufreq_dir"/policy*)
  shopt -u nullglob

  sorted_policies=()
  if ((${#raw_policies[@]} > 0)); then
    while IFS= read -r p_path; do
      [[ -n $p_path ]] && sorted_policies+=("$p_path")
    done < <(
      for p in "${raw_policies[@]}"; do
        [[ -d $p ]] || continue
        b=$(basename "$p")
        num=${b#policy}
        [[ $num =~ ^[0-9]+$ ]] || num=999999
        printf '%06d\t%s\n' "$num" "$p"
      done | sort -n | awk -F'\t' '{ print $2 }'
    )
  fi

  for p in "${sorted_policies[@]}"; do
    b=$(basename "$p")
    p_drv=$(read_trimmed "$p/scaling_driver")
    p_gov=$(read_trimmed "$p/scaling_governor")
    p_min=$(read_trimmed "$p/scaling_min_freq")
    p_max=$(read_trimmed "$p/scaling_max_freq")
    p_cur=$(read_trimmed "$p/scaling_cur_freq")
    policy_count=$((policy_count + 1))
    [[ $p_drv == apple-cpufreq ]] && apple_cpufreq_count=$((apple_cpufreq_count + 1))
    if [[ $p_gov == performance ]]; then
      perf_gov_count=$((perf_gov_count + 1))
      perf_policies+=("$b")
    fi
    policy_entries+=("${b}(drv=${p_drv:-?},gov=${p_gov:-?},cur=${p_cur:-?},range=${p_min:-?}-${p_max:-?})")
  done
fi

# 7. Omarchy per-source power-profile state, tmpfiles, scripts, shell hooks, legacy udev.
saved_ac="default(performance)"
saved_battery="default(balanced)"
saved_battery_raw=""
if [[ -f $omarchy_state_dir/ac && -r $omarchy_state_dir/ac ]]; then
  val=$(read_trimmed "$omarchy_state_dir/ac")
  [[ -n $val ]] && saved_ac=$val
fi
if [[ -f $omarchy_state_dir/battery && -r $omarchy_state_dir/battery ]]; then
  val=$(read_trimmed "$omarchy_state_dir/battery")
  if [[ -n $val ]]; then
    saved_battery=$val
    saved_battery_raw=$val
  fi
fi

tmpfiles_status="absent"
if [[ -f $tmpfiles_path && -r $tmpfiles_path ]]; then
  if awk '/battery_aware=false/ { found=1 } END { exit !found }' "$tmpfiles_path"; then
    tmpfiles_status="present(battery_aware=false)"
  else
    tmpfiles_status="present"
  fi
fi

legacy_udev_status="absent"
if [[ -e $udev_rules_dir/99-power-profile.rules ]]; then
  if [[ -r $udev_rules_dir/99-power-profile.rules ]] && awk '/\/\.local\/share\/omarchy\/bin\/omarchy-powerprofiles-set/ { found=1 } END { exit !found }' "$udev_rules_dir/99-power-profile.rules"; then
    legacy_udev_status="vulnerable($udev_rules_dir/99-power-profile.rules)"
    failures+=("legacy vulnerable Omarchy 3 power udev rule present ($udev_rules_dir/99-power-profile.rules)")
  else
    legacy_udev_status="present($udev_rules_dir/99-power-profile.rules)"
  fi
fi

omarchy_wiring="skipped"
set_script_present=0
init_script_present=0
sysfs_fallback_present=0
autostart_hook_present=0
shell_hook_present=0

if [[ $omarchy_dir != none ]]; then
  if [[ -d $omarchy_dir && -r $omarchy_dir ]]; then
    set_script="$omarchy_dir/bin/omarchy-powerprofiles-set"
    init_script="$omarchy_dir/bin/omarchy-powerprofiles-init"
    autostart_file="$omarchy_dir/default/hypr/autostart.lua"
    service_qml="$omarchy_dir/shell/plugins/services/battery/Service.qml"

    if [[ -f $set_script && -r $set_script ]]; then
      set_script_present=1
      if awk '/omarchy-battery-present/ { b=1 } /omarchy-power-present/ { p=1 } END { exit !(b && p) }' "$set_script"; then
        sysfs_fallback_present=1
      fi
    fi
    if [[ -f $init_script && -r $init_script ]]; then
      init_script_present=1
    fi
    if [[ -f $autostart_file && -r $autostart_file ]] && awk '/omarchy-powerprofiles-init/ { found=1 } END { exit !found }' "$autostart_file"; then
      autostart_hook_present=1
    fi
    if [[ -f $service_qml && -r $service_qml ]] && awk '/onOnBatteryChanged/ { u=1 } /applyPowerProfile/ { a=1 } END { exit !(u && a) }' "$service_qml"; then
      shell_hook_present=1
    fi

    omarchy_wiring="set=$( ((set_script_present)) && echo present || echo missing ) init=$( ((init_script_present)) && echo present || echo missing ) sysfs_fallback=$( ((sysfs_fallback_present)) && echo present || echo absent ) autostart=$( ((autostart_hook_present)) && echo present || echo missing ) shell_upower=$( ((shell_hook_present)) && echo present || echo missing )"

    if ((!set_script_present)); then
      failures+=("missing Omarchy power-profile script ($set_script)")
    fi
    if ((!init_script_present)); then
      failures+=("missing Omarchy power-profile init script ($init_script)")
    fi
    if ((!autostart_hook_present)); then
      failures+=("missing omarchy-powerprofiles-init hook in $autostart_file")
    fi
    if ((!shell_hook_present)); then
      failures+=("missing UPower onOnBatteryChanged -> applyPowerProfile hook in $service_qml")
    fi
    if ((require_sysfs_fallback && !sysfs_fallback_present)); then
      failures+=("omarchy-powerprofiles-set lacks UPower-unavailable sysfs fallback (--require-sysfs-fallback)")
    fi
  else
    omarchy_wiring="missing($omarchy_dir)"
    if ((require_sysfs_fallback)); then
      failures+=("omarchy directory missing ($omarchy_dir) (--require-sysfs-fallback)")
    fi
  fi
fi

# 8. Core policy & bug evaluations.
if [[ $on_battery == yes ]]; then
  if [[ $ppd_active == performance ]]; then
    failures+=("power-profiles-daemon active profile is 'performance' while running on battery")
  fi
  if ((perf_gov_count > 0)); then
    joined_perf=$(IFS=,; echo "${perf_policies[*]}")
    failures+=("CPU cpufreq governor pinned to 'performance' on battery (${perf_gov_count}/${policy_count} policies: ${joined_perf})")
  fi
fi

if ((apple_cpufreq_count > 0 && perf_gov_count > 0)) && [[ $ppd_active == balanced || $ppd_active == power-saver ]]; then
  joined_perf=$(IFS=,; echo "${perf_policies[*]}")
  failures+=("apple-cpufreq policies still on 'performance' governor despite active profile '$ppd_active' (${joined_perf})")
fi

if [[ $saved_battery_raw == performance ]] && ((!allow_battery_performance)); then
  failures+=("saved Omarchy battery power profile is 'performance' ($omarchy_state_dir/battery); unplugging or booting on battery will pin CPUs to the performance governor")
fi

# Report summary lines (never emits battery serials or private data).
ext_summary="none"
if ((${#ext_entries[@]} > 0)); then
  ext_summary=$(IFS=,; echo "${ext_entries[*]}")
fi
pol_summary="none"
if ((${#policy_entries[@]} > 0)); then
  pol_summary=$(IFS=' '; echo "${policy_entries[*]}")
fi

ba_note=""
if [[ $ppd_ba == false || $ini_ba == false ]]; then
  if [[ $tmpfiles_status == present\(battery_aware=false\) ]]; then
    ba_note=" (intentional via omarchy-settings; no-op on apple-cpufreq/apple-clpc)"
  fi
fi

printf 'power_source: on_battery=%s ac_online=%s upower_on_battery=%s supplies=%s\n' \
  "$on_battery" "$ac_online" "$upower_on_battery" "$ext_summary"
printf 'battery: present=%s name=%s status=%s capacity=%s power=%s charge_limit=%s\n' \
  "$( ((has_sys_battery)) && echo yes || echo no )" "$bat_name" "$bat_status" "$bat_capacity" "$bat_power_w" "$bat_threshold"
printf 'powerprofilesctl: active=%s battery_aware=%s%s cpu_drivers=%s platform_drivers=%s\n' \
  "$ppd_active" "$ppd_ba" "$ba_note" "$ppd_cpu_drivers" "$ppd_drivers"
printf 'state_ini: status=%s profile=%s battery_aware=%s cpu_driver=%s platform_driver=%s\n' \
  "$ini_status" "$ini_profile" "$ini_ba" "$ini_cpu_drv" "$ini_plat_drv"
printf 'cpufreq: policies=%d perf_gov=%d boost=%s %s\n' \
  "$policy_count" "$perf_gov_count" "$cpufreq_boost" "$pol_summary"
printf 'omarchy_state: dir=%s ac=%s battery=%s tmpfiles=%s legacy_udev=%s\n' \
  "$omarchy_state_dir" "$saved_ac" "$saved_battery" "$tmpfiles_status" "$legacy_udev_status"
printf 'omarchy_wiring: %s\n' "$omarchy_wiring"

if ((${#failures[@]} > 0)); then
  for msg in "${failures[@]}"; do
    printf 'FAIL: %s\n' "$msg" >&2
  done
  exit 1
fi

echo "PASS: battery power profile and CPU governor policy healthy"
