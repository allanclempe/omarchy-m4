#!/bin/bash
# Read-only check for Apple CLPC platform-profile registration on kernels built
# without ACPI (OMS-58, JOURNEY 9.103). Detects missing CONFIG_ACPI_PLATFORM_PROFILE
# / absent /sys/class/platform-profile and powerprofilesctl placeholder fallback
# addressed upstream in aurora-silicon/linux#2549.
#
# Usage:
#   bash tools/clpc-platform-profile-check.sh [--require-dt] \
#     [--config PATH] [--class-dir PATH] [--clpc-of-node PATH] \
#     [--clpc-driver-dir PATH] [--ppd-output PATH] [--ppd-cmd CMD]
#
# Environment overrides (also accepted for host tests):
#   KCONFIG_PATH          path to kernel .config or config.gz (optional;
#                         default /proc/config.gz when readable; "none" to skip)
#   PLATFORM_PROFILE_DIR  path to platform-profile class dir
#                         (default /sys/class/platform-profile; missing -> exit 1)
#   CLPC_OF_NODE          path to apple-clpc of_node directory (optional)
#   CLPC_DRIVER_DIR       path to apple-clpc platform driver dir
#                         (default /sys/bus/platform/drivers/apple-clpc)
#   PPD_OUTPUT_FILE       path to captured powerprofilesctl output (optional)
#   PPD_CMD               command to query power-profiles-daemon
#                         (default powerprofilesctl; "none" to skip)
#
# Exit codes:
#   0  apple-clpc platform-profile class healthy (low-power, balanced,
#      performance), readable kernel config enables APPLE_CLPC and
#      ACPI_PLATFORM_PROFILE, and powerprofilesctl (if available) uses
#      PlatformDriver: platform_profile
#   1  platform-profile class missing or incomplete, kernel config missing
#      ACPI_PLATFORM_PROFILE/APPLE_CLPC, powerprofilesctl on placeholder,
#      malformed DT property, or missing J616c DT properties with --require-dt
#   2  usage error or explicit --config / --clpc-of-node / --ppd-output
#      input unreadable
set -euo pipefail

require_dt=0
kconfig=${KCONFIG_PATH:-}
kconfig_explicit=0
if [[ -n $kconfig ]]; then kconfig_explicit=1; fi
class_dir=${PLATFORM_PROFILE_DIR:-/sys/class/platform-profile}
clpc_of_node=${CLPC_OF_NODE:-}
clpc_of_node_explicit=0
if [[ -n $clpc_of_node ]]; then clpc_of_node_explicit=1; fi
clpc_driver_dir=${CLPC_DRIVER_DIR:-/sys/bus/platform/drivers/apple-clpc}
ppd_output=${PPD_OUTPUT_FILE:-}
ppd_output_explicit=0
if [[ -n $ppd_output ]]; then ppd_output_explicit=1; fi
ppd_cmd=${PPD_CMD:-powerprofilesctl}

usage() {
  cat >&2 <<'EOF'
usage: clpc-platform-profile-check.sh [--require-dt] [--config PATH]
         [--class-dir PATH] [--clpc-of-node PATH] [--clpc-driver-dir PATH]
         [--ppd-output PATH] [--ppd-cmd CMD]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --require-dt) require_dt=1 ;;
    --config)
      (($# >= 2)) || usage
      kconfig=$2
      kconfig_explicit=1
      shift
      ;;
    --class-dir)
      (($# >= 2)) || usage
      class_dir=$2
      shift
      ;;
    --clpc-of-node)
      (($# >= 2)) || usage
      clpc_of_node=$2
      clpc_of_node_explicit=1
      shift
      ;;
    --clpc-driver-dir)
      (($# >= 2)) || usage
      clpc_driver_dir=$2
      shift
      ;;
    --ppd-output)
      (($# >= 2)) || usage
      ppd_output=$2
      ppd_output_explicit=1
      shift
      ;;
    --ppd-cmd)
      (($# >= 2)) || usage
      ppd_cmd=$2
      shift
      ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
  shift
done

if ((kconfig_explicit)) && [[ $kconfig != none ]]; then
  if [[ ! -f $kconfig || ! -r $kconfig ]]; then
    echo "clpc-platform-profile-check: config file unreadable ($kconfig)" >&2
    exit 2
  fi
elif ((!kconfig_explicit)) && [[ -r /proc/config.gz ]]; then
  kconfig=/proc/config.gz
fi

if ((clpc_of_node_explicit)); then
  if [[ ! -d $clpc_of_node || ! -r $clpc_of_node ]]; then
    echo "clpc-platform-profile-check: CLPC of_node directory unreadable ($clpc_of_node)" >&2
    exit 2
  fi
else
  shopt -s nullglob
  for candidate in "$clpc_driver_dir"/*/of_node; do
    if [[ -d $candidate && -r $candidate ]]; then
      clpc_of_node=$candidate
      break
    fi
  done
  shopt -u nullglob
fi

if ((ppd_output_explicit)); then
  if [[ ! -f $ppd_output || ! -r $ppd_output ]]; then
    echo "clpc-platform-profile-check: powerprofilesctl output file unreadable ($ppd_output)" >&2
    exit 2
  fi
fi

failures=()

# Read a plain or gzipped kernel config fully to EOF (avoiding SIGPIPE on pipes)
# and print "acpi=<v> profile=<v> clpc=<v>".
parse_kconfig() {
  local path=$1
  local is_gz=0
  local magic=""
  magic=$(od -An -N2 -tx1 "$path" 2>/dev/null | tr -d ' \n' || true)
  if [[ $magic == 1f8b ]]; then
    is_gz=1
  fi

  local awk_prog='
    BEGIN { acpi="absent"; profile="absent"; clpc="absent" }
    /^# CONFIG_ACPI is not set$/ { acpi="n" }
    /^CONFIG_ACPI=/ { sub(/^CONFIG_ACPI=/, ""); acpi=$0 }
    /^# CONFIG_ACPI_PLATFORM_PROFILE is not set$/ { profile="n" }
    /^CONFIG_ACPI_PLATFORM_PROFILE=/ { sub(/^CONFIG_ACPI_PLATFORM_PROFILE=/, ""); profile=$0 }
    /^# CONFIG_APPLE_CLPC is not set$/ { clpc="n" }
    /^CONFIG_APPLE_CLPC=/ { sub(/^CONFIG_APPLE_CLPC=/, ""); clpc=$0 }
    END { printf "%s %s %s\n", acpi, profile, clpc }
  '
  if ((is_gz)); then
    gzip -dc "$path" | awk "$awk_prog"
  else
    awk "$awk_prog" "$path"
  fi
}

cfg_acpi="unavail"
cfg_profile="unavail"
cfg_clpc="unavail"
if [[ -n $kconfig && $kconfig != none && -r $kconfig ]]; then
  if ! kcfg_line=$(parse_kconfig "$kconfig"); then
    echo "clpc-platform-profile-check: failed to read kernel config ($kconfig)" >&2
    exit 2
  fi
  read -r cfg_acpi cfg_profile cfg_clpc <<<"$kcfg_line"
  if [[ $cfg_clpc != y && $cfg_clpc != m ]]; then
    failures+=("kernel config does not enable CONFIG_APPLE_CLPC (got: $cfg_clpc)")
  fi
  if [[ $cfg_profile != y && $cfg_profile != m ]]; then
    if [[ $cfg_acpi == n || $cfg_acpi == absent ]]; then
      failures+=("kernel config lacks CONFIG_ACPI_PLATFORM_PROFILE with CONFIG_ACPI=$cfg_acpi (needs aurora-silicon/linux#2549)")
    else
      failures+=("kernel config does not enable CONFIG_ACPI_PLATFORM_PROFILE (got: $cfg_profile)")
    fi
  fi
fi

# Inspect /sys/class/platform-profile.
read_trimmed() {
  local file=$1
  if [[ -r $file ]]; then
    awk '{
      for (i = 1; i <= NF; i++) {
        out = (out == "" ? $i : out " " $i)
      }
    } END { print out }' "$file"
  fi
}

has_word() {
  local list=$1 word=$2
  [[ " $list " == *" $word "* ]]
}

pp_summary=""
if [[ ! -d $class_dir ]]; then
  pp_summary="class_dir=missing ($class_dir)"
  if [[ $cfg_profile != y && $cfg_profile != m && $cfg_acpi == n ]]; then
    failures+=("platform-profile sysfs class missing ($class_dir); kernel built without ACPI and without CONFIG_ACPI_PLATFORM_PROFILE")
  else
    failures+=("platform-profile sysfs class missing ($class_dir)")
  fi
else
  shopt -s nullglob
  entries=("$class_dir"/*)
  shopt -u nullglob
  found_handlers=()
  clpc_dev=""
  clpc_choices=""
  clpc_profile=""
  for entry in "${entries[@]}"; do
    [[ -d $entry ]] || continue
    h_name=$(read_trimmed "$entry/name")
    h_choices=$(read_trimmed "$entry/choices")
    h_profile=$(read_trimmed "$entry/profile")
    bname=$(basename "$entry")
    found_handlers+=("${bname}:${h_name:-unknown}")
    if [[ $h_name == apple-clpc && -z $clpc_dev ]]; then
      clpc_dev=$bname
      clpc_choices=$h_choices
      clpc_profile=$h_profile
    fi
  done

  if ((${#found_handlers[@]} == 0)); then
    pp_summary="handlers=none"
    failures+=("no platform-profile handlers registered under $class_dir")
  elif [[ -z $clpc_dev ]]; then
    joined=$(IFS=,; echo "${found_handlers[*]}")
    pp_summary="handlers=$joined"
    failures+=("apple-clpc platform-profile handler not registered under $class_dir (found: $joined)")
  else
    pp_summary="device=$clpc_dev name=apple-clpc profile=${clpc_profile:-missing} choices=${clpc_choices:-missing}"
    for req in low-power balanced performance; do
      if ! has_word "$clpc_choices" "$req"; then
        failures+=("apple-clpc platform-profile choices missing '$req' (got: '${clpc_choices:-empty}')")
      fi
    done
    if [[ -z $clpc_profile ]]; then
      failures+=("apple-clpc platform-profile active profile is empty or unreadable")
    elif ! has_word "$clpc_choices" "$clpc_profile"; then
      failures+=("apple-clpc active profile '$clpc_profile' is not in choices ('$clpc_choices')")
    fi
  fi
fi

# Inspect powerprofilesctl output if supplied or available.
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

ppd_summary="unavail"
if ((ppd_avail)); then
  ppd_parsed=$(awk '
    BEGIN {
      cur = ""
      active = "none"
      n = 0
    }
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
      }
      if (is_active) active = cur
      next
    }
    /^[[:space:]]*(PlatformDriver|Driver):[[:space:]]*/ {
      if (cur != "") {
        val = $0
        sub(/^[[:space:]]*(PlatformDriver|Driver):[[:space:]]*/, "", val)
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
      drivers = ""
      for (i = 1; i <= n; i++) {
        p = order[i]
        pair = p ":" pdrv[p]
        drivers = (drivers == "" ? pair : drivers "," pair)
      }
      printf "OK\t%s\t%s\n", active, drivers
    }
  ' <<<"$ppd_text")

  if [[ $ppd_parsed == EMPTY || -z $ppd_parsed ]]; then
    ppd_summary="empty"
    failures+=("powerprofilesctl output contained no profiles")
  else
    IFS=$'\t' read -r _ ppd_active ppd_drivers <<<"$ppd_parsed"
    ppd_summary="active=$ppd_active drivers=$ppd_drivers"
    saw_placeholder=0
    saw_platform_profile=0
    saw_perf=0
    saw_bal=0
    saw_ps=0
    missing_profile_drv=()
    IFS=',' read -r -a pairs <<<"$ppd_drivers"
    for pair in "${pairs[@]}"; do
      prof=${pair%%:*}
      drv=${pair#*:}
      if [[ $drv == placeholder ]]; then
        saw_placeholder=1
      elif [[ $drv == platform_profile ]]; then
        saw_platform_profile=1
      fi
      case $prof in
        performance)
          saw_perf=1
          if [[ $drv != platform_profile ]]; then
            missing_profile_drv+=("${prof}:${drv}")
          fi
          ;;
        balanced)
          saw_bal=1
          if [[ $drv != platform_profile ]]; then
            missing_profile_drv+=("${prof}:${drv}")
          fi
          ;;
        power-saver)
          saw_ps=1
          if [[ $drv != platform_profile ]]; then
            missing_profile_drv+=("${prof}:${drv}")
          fi
          ;;
      esac
    done
    ((saw_perf)) || missing_profile_drv+=("performance:absent")
    ((saw_bal)) || missing_profile_drv+=("balanced:absent")
    ((saw_ps)) || missing_profile_drv+=("power-saver:absent")
    if ((saw_placeholder)); then
      failures+=("powerprofilesctl fell back to PlatformDriver: placeholder ($ppd_drivers)")
    elif ((!saw_platform_profile)); then
      failures+=("powerprofilesctl does not report PlatformDriver: platform_profile ($ppd_drivers)")
    elif ((${#missing_profile_drv[@]} > 0)); then
      bad=$(IFS=,; echo "${missing_profile_drv[*]}")
      failures+=("powerprofilesctl profiles missing PlatformDriver: platform_profile ($bad)")
    fi
  fi
fi

# Inspect apple-clpc device-tree properties if present or explicitly provided.
read_be32_file() {
  local file=$1
  local size
  size=$(wc -c <"$file")
  if [[ $size -ne 4 ]]; then
    echo "invalid"
    return 0
  fi
  local b0 b1 b2 b3
  read -r b0 b1 b2 b3 < <(od -An -v -t u1 "$file" | tr '\n' ' ')
  if [[ -z ${b3:-} ]]; then
    echo "invalid"
    return 0
  fi
  echo $(( (b0 << 24) | (b1 << 16) | (b2 << 8) | b3 ))
}

dt_summary="unavail"
if [[ -n $clpc_of_node && -d $clpc_of_node ]]; then
  dt_compat="absent"
  if [[ -r $clpc_of_node/compatible ]]; then
    dt_compat=$(tr '\0' ',' <"$clpc_of_node/compatible" | sed 's/,$//')
    if [[ -z $dt_compat ]]; then dt_compat="empty"; fi
  fi
  dt_high_power="absent"
  if [[ -e $clpc_of_node/apple,high-power-mode ]]; then
    dt_high_power="present"
  fi
  dt_low_mhz="absent"
  if [[ -e $clpc_of_node/apple,low-power-frequency-max-mhz ]]; then
    if [[ -r $clpc_of_node/apple,low-power-frequency-max-mhz ]]; then
      dt_low_mhz=$(read_be32_file "$clpc_of_node/apple,low-power-frequency-max-mhz")
    else
      dt_low_mhz="unreadable"
    fi
  fi
  dt_smc="absent"
  if [[ -e $clpc_of_node/apple,smc ]]; then
    dt_smc="present"
  fi

  dt_summary="compatible=$dt_compat high_power_mode=$dt_high_power low_power_max_mhz=$dt_low_mhz smc=$dt_smc"

  if [[ $dt_low_mhz == invalid || $dt_low_mhz == unreadable || $dt_low_mhz == 0 ]]; then
    failures+=("apple-clpc DT apple,low-power-frequency-max-mhz is invalid ($dt_low_mhz)")
  fi
  if ((require_dt)); then
    if [[ $dt_high_power != present ]]; then
      failures+=("apple-clpc DT missing apple,high-power-mode (--require-dt)")
    fi
    if [[ ! $dt_low_mhz =~ ^[0-9]+$ ]] || ((dt_low_mhz == 0)); then
      failures+=("apple-clpc DT missing valid apple,low-power-frequency-max-mhz (--require-dt; got: $dt_low_mhz)")
    fi
    if [[ $dt_smc != present ]]; then
      failures+=("apple-clpc DT missing apple,smc phandle (--require-dt)")
    fi
  fi
elif ((require_dt)); then
  failures+=("apple-clpc device-tree node not found (--require-dt)")
fi

printf 'kconfig: CONFIG_ACPI=%s CONFIG_ACPI_PLATFORM_PROFILE=%s CONFIG_APPLE_CLPC=%s\n' \
  "$cfg_acpi" "$cfg_profile" "$cfg_clpc"
printf 'platform_profile: %s\n' "$pp_summary"
printf 'powerprofilesctl: %s\n' "$ppd_summary"
printf 'clpc_dt: %s\n' "$dt_summary"

if ((${#failures[@]} > 0)); then
  for msg in "${failures[@]}"; do
    printf 'FAIL: %s\n' "$msg" >&2
  done
  exit 1
fi

echo "PASS: apple-clpc platform profiles active"
