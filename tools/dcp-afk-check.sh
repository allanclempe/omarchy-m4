#!/bin/bash
# Read-only check for Apple DCP AFK service initialization across boot and wake
# (OMS-59, JOURNEY 9.104). Detects "AFK[ep:XX]: failed to extract init props: -2"
# on T6041 macOS 27.2 (26B123) firmware addressed by hw.afk_name_fallback
# (aurora-silicon/linux#3768 + T6041 opt-in) and verifies AFK ep:20 service
# binding (powerlog-service and optionally system).
#
# Usage:
#   bash tools/dcp-afk-check.sh [--dmesg PATH] [--device DEV] \
#     [--require-system] [--require-wake]
#
# Environment overrides (also accepted for host tests):
#   DMESG_FILE   path to a captured kernel log file (optional; else
#                journalctl -k -b --no-pager, falling back to dmesg)
#   DCP_DEVICE   restrict check to one DCP device name (e.g. 402e00000.dcp)
#
# Exit codes:
#   0  zero AFK init-prop/parse errors across boot and wake, powerlog-service
#      bound (and system bound if --require-system; wake seen if --require-wake)
#   1  AFK init-prop/parse error found, powerlog-service missing, system
#      missing (--require-system), or no wake observed (--require-wake)
#   2  usage error, unreadable --dmesg file, or no kernel log source available
set -euo pipefail

dmesg_file=${DMESG_FILE:-}
dmesg_explicit=0
if [[ -n $dmesg_file ]]; then dmesg_explicit=1; fi
target_dev=${DCP_DEVICE:-}
require_system=0
require_wake=0

usage() {
  cat >&2 <<'EOF'
usage: dcp-afk-check.sh [--dmesg PATH] [--device DEV] [--require-system] [--require-wake]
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
    --device)
      (($# >= 2)) || usage
      target_dev=$2
      shift
      ;;
    --require-system) require_system=1 ;;
    --require-wake) require_wake=1 ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
  shift
done

if ((dmesg_explicit)); then
  if [[ ! -f $dmesg_file || ! -r $dmesg_file ]]; then
    echo "dcp-afk-check: dmesg file unreadable ($dmesg_file)" >&2
    exit 2
  fi
fi

log_source=""
log_text=""
if ((dmesg_explicit)); then
  log_source=$dmesg_file
elif command -v journalctl >/dev/null 2>&1 &&
     log_text=$(journalctl -k -b --no-pager 2>/dev/null) &&
     [[ -n $log_text ]]; then
  log_source="journalctl"
elif command -v dmesg >/dev/null 2>&1 &&
     log_text=$(dmesg 2>/dev/null) &&
     [[ -n $log_text ]]; then
  log_source="dmesg"
else
  echo "dcp-afk-check: unable to read kernel log (pass --dmesg PATH or run with journalctl/dmesg access)" >&2
  exit 2
fi

# Single-pass full-EOF parser (never exits early, avoiding SIGPIPE on streams).
# Handles both `dmesg` (`[  1.234] apple-dcp 402e00000.dcp: ...`) and
# `journalctl -k` (`Dec 02 21:21:15 host kernel: apple-dcp 402e00000.dcp: ...`).
awk_prog='
  BEGIN {
    wakes = 0
    err_total = 0; err_boot = 0; err_wake = 0
    err_enoent = 0; err_einval = 0
    parse_total = 0; parse_boot = 0; parse_wake = 0
    svc_system = 0; svc_powerlog = 0; svc_disp0 = 0
    dev_n = 0
    err_n = 0
  }
  function note_dev(d) {
    if (d != "" && !(d in dev_seen)) {
      dev_seen[d] = 1
      dev_order[++dev_n] = d
    }
  }
  function note_err(key) {
    if (!(key in err_seen)) {
      err_seen[key] = 1
      err_order[++err_n] = key
    }
    err_cnt[key]++
  }
  function extract_dev(line,    s) {
    s = line
    if (match(s, /apple-dcp [A-Za-z0-9._-]+:/)) {
      s = substr(s, RSTART + 10, RLENGTH - 11)
      return s
    }
    return "unknown"
  }
  /PM: suspend exit/ {
    wakes++
    next
  }
  /AFK\[ep:[0-9a-fA-F]+\]: failed to extract init props:/ {
    dev = extract_dev($0)
    if (target != "" && dev != target) next
    note_dev(dev)
    ep = "??"
    if (match($0, /AFK\[ep:[0-9a-fA-F]+\]/)) {
      ep = tolower(substr($0, RSTART + 7, RLENGTH - 8))
    }
    rc = "?"
    if (match($0, /failed to extract init props:[[:space:]]*-?[0-9]+/)) {
      rc = substr($0, RSTART, RLENGTH)
      sub(/^failed to extract init props:[[:space:]]*/, "", rc)
    }
    err_total++
    if (wakes > 0) err_wake++
    else err_boot++
    if (rc == "-2") err_enoent++
    if (rc == "-22") err_einval++
    note_err(dev ":ep:" ep ":" rc)
    next
  }
  /AFK\[ep:[0-9a-fA-F]+\]: Failed to parse service init props/ {
    dev = extract_dev($0)
    if (target != "" && dev != target) next
    note_dev(dev)
    parse_total++
    if (wakes > 0) parse_wake++
    else parse_boot++
    next
  }
  /AFK\[ep:[0-9a-fA-F]+\]: new service [^[:space:]]+ on channel [0-9]+/ {
    dev = extract_dev($0)
    if (target != "" && dev != target) next
    note_dev(dev)
    ep = ""
    if (match($0, /AFK\[ep:[0-9a-fA-F]+\]/)) {
      ep = tolower(substr($0, RSTART + 7, RLENGTH - 8))
    }
    svc = ""
    if (match($0, /new service [^[:space:]]+ on channel/)) {
      svc = substr($0, RSTART + 12, RLENGTH - 23)
    }
    if (ep == "20" && svc == "system") svc_system++
    else if (ep == "20" && svc == "powerlog-service") svc_powerlog++
    else if (ep == "23" && svc == "disp0-service") svc_disp0++
    next
  }
  /apple-dcp [A-Za-z0-9._-]+:/ {
    dev = extract_dev($0)
    if (target == "" || dev == target) note_dev(dev)
  }
  END {
    devs = "none"
    if (dev_n > 0) {
      devs = dev_order[1]
      for (i = 2; i <= dev_n; i++) devs = devs "," dev_order[i]
    }
    details = "none"
    if (err_n > 0) {
      details = err_order[1] "(x" err_cnt[err_order[1]] ")"
      for (i = 2; i <= err_n; i++) {
        k = err_order[i]
        details = details "," k "(x" err_cnt[k] ")"
      }
    }
    printf "%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%s\t%s\n", \
      wakes, err_total, err_boot, err_wake, err_enoent, err_einval, \
      parse_total, parse_boot, parse_wake, \
      svc_system, svc_powerlog, svc_disp0, devs, details
  }
'

if ((dmesg_explicit)); then
  parsed=$(awk -v target="$target_dev" "$awk_prog" "$dmesg_file")
else
  parsed=$(awk -v target="$target_dev" "$awk_prog" <<<"$log_text")
fi

IFS=$'\t' read -r wakes err_total err_boot err_wake err_enoent err_einval \
  parse_total parse_boot parse_wake \
  svc_system svc_powerlog svc_disp0 devs details <<<"$parsed"

failures=()

if ((err_total > 0)); then
  hint=""
  if ((err_enoent > 0 && err_einval > 0)); then
    hint=" (includes -2/-ENOENT missing EPIC identity and -22/-EINVAL malformed EPIC props)"
  elif ((err_enoent > 0)); then
    hint=" (-2/-ENOENT: firmware-27 missing EPIC identity; needs hw.afk_name_fallback / aurora-silicon/linux#3768)"
  elif ((err_einval > 0)); then
    hint=" (-22/-EINVAL: malformed EPIC identity property)"
  fi
  failures+=("found $err_total AFK init-prop extraction error(s) (boot=$err_boot wake=$err_wake: $details)$hint")
fi

if ((parse_total > 0)); then
  failures+=("found $parse_total AFK service init-prop parse failure(s) (boot=$parse_boot wake=$parse_wake)")
fi

if ((svc_powerlog == 0)); then
  failures+=("no AFK[ep:20] powerlog-service binding observed (scope=${target_dev:-all})")
fi

if ((require_system)) && ((svc_system == 0)); then
  failures+=("no AFK[ep:20] system service binding observed (--require-system; scope=${target_dev:-all})")
fi

if ((require_wake)) && ((wakes == 0)); then
  failures+=("no PM: suspend exit wake cycle observed in kernel log (--require-wake)")
fi

printf 'source: %s\n' "$log_source"
printf 'scope: %s\n' "${target_dev:-all}"
printf 'wakes: %d\n' "$wakes"
printf 'afk_init_prop_errors: total=%d boot=%d wake=%d detail=%s\n' \
  "$err_total" "$err_boot" "$err_wake" "$details"
printf 'afk_parse_errors: total=%d boot=%d wake=%d\n' \
  "$parse_total" "$parse_boot" "$parse_wake"
printf 'afk_services: system=%d powerlog_service=%d disp0_service=%d devices=%s\n' \
  "$svc_system" "$svc_powerlog" "$svc_disp0" "$devs"

if ((${#failures[@]} > 0)); then
  for msg in "${failures[@]}"; do
    printf 'FAIL: %s\n' "$msg" >&2
  done
  exit 1
fi

echo "PASS: DCP AFK init clean"
