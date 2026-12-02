#!/bin/bash
# Read-only check for G17 GPU Primary/Secondary Statistics ring health on Apple
# silicon (OMS-50, JOURNEY 9.102). Detects the T6041 26B123 tag-32 quarantine
# fixed upstream in aurora-silicon/linux#3767 (a06c5662).
#
# Usage:
#   bash tools/gpu-stats-ring-check.sh [--require-active] \
#     [--agx-stats PATH] [--reports PATH] [--dmesg PATH]
#
# Environment overrides (also accepted for host tests):
#   AGX_STATS_PATH         path to agx_stats sysfs file
#   FIRMWARE_REPORTS_PATH  path to debugfs firmware_reports file (optional)
#   DMESG_FILE             path to a kernel log file (optional; else journalctl/dmesg)
#
# Exit codes:
#   0  statistics ring healthy (no stop error, no quarantine, not stale;
#      a gated idle GPU reads utilisation_status=valid with utilisation_samples=0)
#   1  statistics ring stopped, quarantined, stale, or no active tag-0x13
#      samples with --require-active
#   2  usage error or explicit input unavailable
set -euo pipefail

require_active=0
agx_stats=${AGX_STATS_PATH:-}
reports=${FIRMWARE_REPORTS_PATH:-}
reports_explicit=0
[[ -n $reports ]] && reports_explicit=1
dmesg_file=${DMESG_FILE:-}

usage() {
  cat >&2 <<'EOF'
usage: gpu-stats-ring-check.sh [--require-active] [--agx-stats PATH] [--reports PATH] [--dmesg PATH]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --require-active) require_active=1 ;;
    --agx-stats)
      (($# >= 2)) || usage
      agx_stats=$2
      shift
      ;;
    --reports)
      (($# >= 2)) || usage
      reports=$2
      reports_explicit=1
      shift
      ;;
    --dmesg)
      (($# >= 2)) || usage
      dmesg_file=$2
      shift
      ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
  shift
done

if [[ -z $agx_stats ]]; then
  for candidate in /sys/bus/platform/devices/*.gpu/agx_stats; do
    if [[ -r $candidate ]]; then
      agx_stats=$candidate
      break
    fi
  done
fi

if [[ -z $agx_stats || ! -r $agx_stats ]]; then
  echo "gpu-stats-ring-check: agx_stats not found or unreadable (${agx_stats:-none})" >&2
  exit 2
fi

if ((reports_explicit)); then
  if [[ ! -r $reports ]]; then
    echo "gpu-stats-ring-check: firmware_reports file unreadable ($reports)" >&2
    exit 2
  fi
elif [[ -z $reports ]]; then
  for candidate in /sys/kernel/debug/dri/*/firmware_reports; do
    if [[ -r $candidate ]]; then
      reports=$candidate
      break
    fi
  done
fi

read_field() {
  local key=$1 file=$2
  awk -v k="$key" '$1 == k { print $2; found = 1; exit } END { if (!found) exit 1 }' "$file"
}

util_status=$(read_field utilisation_status "$agx_stats" 2>/dev/null || true)
util_samples=$(read_field utilisation_samples "$agx_stats" 2>/dev/null || true)
pstate_status=$(read_field pstate_status "$agx_stats" 2>/dev/null || true)
busy_ns=$(read_field busy_ns "$agx_stats" 2>/dev/null || true)

if [[ -z $util_status ]]; then
  echo "gpu-stats-ring-check: $agx_stats has no utilisation_status field" >&2
  exit 2
fi

failures=()

if [[ $util_status == stale ]]; then
  failures+=("agx_stats reports utilisation_status stale")
fi
if [[ $busy_ns == stale ]]; then
  failures+=("agx_stats reports busy_ns stale")
fi
if ((require_active)); then
  if [[ $util_status != valid ]]; then
    failures+=("utilisation_status is $util_status, expected valid (--require-active)")
  fi
  if [[ ! $util_samples =~ ^[0-9]+$ ]] || ((util_samples == 0)); then
    failures+=("utilisation_samples is ${util_samples:-missing}, expected > 0 (--require-active)")
  fi
fi

quarantine_line="unavail"
if [[ -n $reports && -r $reports ]]; then
  quarantine_line=$(awk '
    match($0, /quarantine=\[\[(false|true), (false|true)\], \[(false|true), (false|true)\]\]/) {
      print substr($0, RSTART, RLENGTH)
      found = 1
      exit
    }
    END { if (!found) print "not-found" }
  ' "$reports")
  if [[ $quarantine_line =~ quarantine=\[\[(false|true),\ true\] ]] ||
     [[ $quarantine_line =~ \],\ \[(false|true),\ true\]\] ]]; then
    failures+=("firmware_reports shows statistics ring quarantined ($quarantine_line)")
  fi
fi

dmesg_status="unavail"
dmesg_text=""
if [[ -n $dmesg_file ]]; then
  if [[ ! -r $dmesg_file ]]; then
    echo "gpu-stats-ring-check: dmesg file unreadable ($dmesg_file)" >&2
    exit 2
  fi
  dmesg_status="clean"
  if awk '/G17 (Primary|Secondary) Statistics ring stopped:/ { found = 1 } END { exit !found }' "$dmesg_file"; then
    dmesg_status="stopped"
    failures+=("kernel log contains G17 statistics ring stop error")
  fi
elif command -v journalctl >/dev/null 2>&1 && dmesg_text=$(journalctl -k -b --no-pager 2>/dev/null); then
  dmesg_status="clean"
  if awk '/G17 (Primary|Secondary) Statistics ring stopped:/ { found = 1 } END { exit !found }' <<<"$dmesg_text"; then
    dmesg_status="stopped"
    failures+=("kernel log contains G17 statistics ring stop error")
  fi
elif command -v dmesg >/dev/null 2>&1 && dmesg_text=$(dmesg 2>/dev/null); then
  dmesg_status="clean"
  if awk '/G17 (Primary|Secondary) Statistics ring stopped:/ { found = 1 } END { exit !found }' <<<"$dmesg_text"; then
    dmesg_status="stopped"
    failures+=("kernel log contains G17 statistics ring stop error")
  fi
fi

printf 'agx_stats: utilisation_status=%s utilisation_samples=%s pstate_status=%s busy_ns=%s\n' \
  "$util_status" "${util_samples:-missing}" "${pstate_status:-missing}" "${busy_ns:-missing}"
printf 'firmware_reports: %s\n' "$quarantine_line"
printf 'kernel_log: %s\n' "$dmesg_status"

if ((${#failures[@]} > 0)); then
  for msg in "${failures[@]}"; do
    printf 'FAIL: %s\n' "$msg" >&2
  done
  exit 1
fi

echo "PASS: G17 GPU statistics ring healthy"
