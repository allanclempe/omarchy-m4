#!/bin/bash
# Read-only check for Apple ANS2 NVMe shared-tagset I/O scheduler races and
# 60-omarchy-io-scheduler.rules (OMS-60, JOURNEY 9.109).
#
# Inspects:
#   - /sys/block/nvme* (nsid, size, queue/scheduler, queue/nr_requests,
#     queue/async_depth, queue/rotational, queue/wbt_lat_usec, queue/zoned,
#     device/transport, and parent controller driver basename; never reads
#     serial, wwid, eui, nguid, uuid, subsysnqn, or uevent)
#   - /etc/udev/rules.d/60-omarchy-io-scheduler.rules (syntax via udevadm
#     verify, nvme-apple guard, unsafe RUN+= check, and later drop-ins)
#   - Boot journal for udev-worker queue/scheduler -EBUSY / write failures
#
# Usage:
#   bash tools/nvme-scheduler-check.sh \
#     [--expected-primary-sched kyber|none] [--require-rule-fix] \
#     [--require-apple-nvme] [--skip-udevadm-verify] \
#     [--sys-block-dir PATH] [--udev-rules-dir PATH] \
#     [--vendor-udev-rules-dir PATH] [--journal-file PATH] \
#     [--boot SPEC] [--journalctl-cmd CMD] [--udevadm-cmd CMD]
#
# Exit codes:
#   0  all NVMe schedulers match expected policy, zero journal -EBUSY errors,
#      udev rule syntax valid, and any --require-* checks passed
#   1  primary or firmware namespace scheduler mismatch, journal -EBUSY/write
#      error, broken udev rule syntax, unsafe RUN+=, or failed --require-* check
#   2  usage error or explicit input file/directory unreadable
set -euo pipefail

expected_primary_sched=${EXPECTED_PRIMARY_SCHED:-kyber}
require_rule_fix=0
require_apple_nvme=0
skip_udevadm_verify=0

sys_block_dir=${SYS_BLOCK_DIR:-/sys/block}
sys_block_explicit=0
[[ -n ${SYS_BLOCK_DIR:-} ]] && sys_block_explicit=1

udev_rules_dir=${UDEV_RULES_DIR:-/etc/udev/rules.d}
udev_rules_explicit=0
[[ -n ${UDEV_RULES_DIR:-} ]] && udev_rules_explicit=1

vendor_udev_rules_dir=${VENDOR_UDEV_RULES_DIR:-/usr/lib/udev/rules.d}

journal_file=${JOURNAL_FILE:-}
journal_file_explicit=0
[[ -n $journal_file ]] && journal_file_explicit=1

journal_boot=${JOURNAL_BOOT:-0}
journalctl_cmd=${JOURNALCTL_CMD:-journalctl}
udevadm_cmd=${UDEVADM_CMD:-udevadm}

usage() {
  cat >&2 <<'EOF'
usage: nvme-scheduler-check.sh [--expected-primary-sched kyber|none]
         [--require-rule-fix] [--require-apple-nvme] [--skip-udevadm-verify]
         [--sys-block-dir PATH] [--udev-rules-dir PATH]
         [--vendor-udev-rules-dir PATH] [--journal-file PATH]
         [--boot SPEC] [--journalctl-cmd CMD] [--udevadm-cmd CMD]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --expected-primary-sched)
      (($# >= 2)) || usage
      expected_primary_sched=$2
      shift
      ;;
    --require-rule-fix) require_rule_fix=1 ;;
    --require-apple-nvme) require_apple_nvme=1 ;;
    --skip-udevadm-verify) skip_udevadm_verify=1 ;;
    --sys-block-dir)
      (($# >= 2)) || usage
      sys_block_dir=$2
      sys_block_explicit=1
      shift
      ;;
    --udev-rules-dir)
      (($# >= 2)) || usage
      udev_rules_dir=$2
      udev_rules_explicit=1
      shift
      ;;
    --vendor-udev-rules-dir)
      (($# >= 2)) || usage
      vendor_udev_rules_dir=$2
      shift
      ;;
    --journal-file)
      (($# >= 2)) || usage
      journal_file=$2
      journal_file_explicit=1
      shift
      ;;
    --boot)
      (($# >= 2)) || usage
      journal_boot=$2
      shift
      ;;
    --journalctl-cmd)
      (($# >= 2)) || usage
      journalctl_cmd=$2
      shift
      ;;
    --udevadm-cmd)
      (($# >= 2)) || usage
      udevadm_cmd=$2
      shift
      ;;
    -h|--help)
      usage
      ;;
    *)
      echo "error: unknown option: $1" >&2
      usage
      ;;
  esac
  shift
done

case $expected_primary_sched in
  kyber|none) ;;
  *)
    echo "error: --expected-primary-sched must be 'kyber' or 'none' (got '$expected_primary_sched')" >&2
    exit 2
    ;;
esac

if (( sys_block_explicit )) && [[ ! -d $sys_block_dir ]]; then
  echo "error: sys-block directory not readable: $sys_block_dir" >&2
  exit 2
fi
if (( udev_rules_explicit )) && [[ ! -d $udev_rules_dir ]]; then
  echo "error: udev-rules directory not readable: $udev_rules_dir" >&2
  exit 2
fi
if (( journal_file_explicit )) && [[ ! -r $journal_file ]]; then
  echo "error: journal file not readable: $journal_file" >&2
  exit 2
fi

read_trimmed() {
  local path=$1 val=""
  if [[ -r $path ]]; then
    IFS= read -r val <"$path" || true
    val=${val#"${val%%[![:space:]]*}"}
    val=${val%"${val##*[![:space:]]}"}
  fi
  printf '%s' "$val"
}

format_sectors() {
  local sectors=$1
  if [[ ! $sectors =~ ^[0-9]+$ ]]; then
    printf 'unknown'
    return
  fi
  awk -v s="$sectors" 'BEGIN {
    bytes = s * 512.0
    if (bytes >= 1073741824.0)
      printf "%.1fGiB", bytes / 1073741824.0
    else if (bytes >= 1048576.0)
      printf "%.1fMiB", bytes / 1048576.0
    else if (bytes >= 1024.0)
      printf "%.1fKiB", bytes / 1024.0
    else
      printf "%dB", bytes
  }'
}

extract_active_sched() {
  local raw=$1
  if [[ $raw =~ \[([^][:space:]]+)\] ]]; then
    printf '%s' "${BASH_REMATCH[1]}"
  elif [[ -n $raw ]]; then
    # Single-word scheduler value (no brackets), e.g. "none"
    printf '%s' "${raw%% *}"
  else
    printf 'unknown'
  fi
}

detect_nvme_driver() {
  local disk_dir=$1 drv="" target=""
  if [[ -L "$disk_dir/device/device/driver" ]]; then
    target=$(readlink "$disk_dir/device/device/driver" 2>/dev/null || true)
    drv=${target##*/}
  elif [[ -r "$disk_dir/device/device/driver_name" ]]; then
    drv=$(read_trimmed "$disk_dir/device/device/driver_name")
  elif [[ -L "$disk_dir/device/driver" ]]; then
    target=$(readlink "$disk_dir/device/driver" 2>/dev/null || true)
    drv=${target##*/}
  fi
  printf '%s' "$drv"
}

failures=()
notes=()

add_fail() {
  failures+=("$1")
}

add_note() {
  notes+=("$1")
}

# 1. Inspect /sys/block/nvme*
nvme_disks=()
if [[ -d $sys_block_dir ]]; then
  while IFS= read -r name; do
    [[ -n $name ]] && nvme_disks+=("$name")
  done < <(
    shopt -s nullglob
    for p in "$sys_block_dir"/nvme*n*; do
      b=${p##*/}
      # Whole namespaces only (exclude partitions like nvme0n1p1 if ever present)
      [[ $b =~ ^nvme[0-9]+n[0-9]+$ ]] && printf '%s\n' "$b"
    done | sort -V
  )
fi

apple_nvme_count=0
non_apple_nvme_count=0

echo "=== NVMe block devices ($sys_block_dir) ==="
if (( ${#nvme_disks[@]} == 0 )); then
  echo "nvme_disks=0"
  if (( require_apple_nvme )); then
    add_fail "no nvme-apple block devices found under $sys_block_dir"
  fi
else
  echo "nvme_disks=${#nvme_disks[@]}"
  for disk in "${nvme_disks[@]}"; do
    d="$sys_block_dir/$disk"
    nsid=$(read_trimmed "$d/nsid")
    [[ -n $nsid ]] || nsid=unknown
    sectors=$(read_trimmed "$d/size")
    size_h=$(format_sectors "$sectors")
    sched_raw=$(read_trimmed "$d/queue/scheduler")
    active_sched=$(extract_active_sched "$sched_raw")
    nr_req=$(read_trimmed "$d/queue/nr_requests")
    [[ -n $nr_req ]] || nr_req=unknown
    async_depth=$(read_trimmed "$d/queue/async_depth")
    [[ -n $async_depth ]] || async_depth=unknown
    rotational=$(read_trimmed "$d/queue/rotational")
    [[ -n $rotational ]] || rotational=unknown
    wbt_lat=$(read_trimmed "$d/queue/wbt_lat_usec")
    [[ -n $wbt_lat ]] || wbt_lat=unknown
    zoned=$(read_trimmed "$d/queue/zoned")
    [[ -n $zoned ]] || zoned=none
    transport=$(read_trimmed "$d/device/transport")
    [[ -n $transport ]] || transport=unknown
    driver=$(detect_nvme_driver "$d")
    [[ -n $driver ]] || driver=unknown

    is_apple=0
    if [[ $driver == "nvme-apple" || $transport == "apple-nvme" ]]; then
      is_apple=1
      apple_nvme_count=$((apple_nvme_count + 1))
    else
      non_apple_nvme_count=$((non_apple_nvme_count + 1))
    fi

    role="non-apple"
    if (( is_apple )); then
      if [[ $nsid == "1" ]]; then
        role="apple-primary"
      else
        role="apple-firmware"
      fi
    fi

    echo "disk=$disk role=$role nsid=$nsid size=$size_h driver=$driver transport=$transport sched=$active_sched nr_requests=$nr_req async_depth=$async_depth wbt_lat_usec=$wbt_lat rotational=$rotational zoned=$zoned"

    if (( is_apple )); then
      if [[ $nsid == "1" ]]; then
        if [[ $active_sched != "$expected_primary_sched" ]]; then
          add_fail "$disk (nvme-apple primary nsid=1) has scheduler '$active_sched', expected '$expected_primary_sched'"
        fi
      else
        if [[ $active_sched != "none" ]]; then
          add_fail "$disk (nvme-apple firmware nsid=$nsid, $size_h) has scheduler '$active_sched', expected 'none' (parallel udev race stole update_nr_hwq_lock)"
        fi
      fi
    else
      if [[ $zoned == "host-managed" ]]; then
        if [[ $active_sched != "mq-deadline" && $active_sched != "kyber" ]]; then
          add_fail "$disk (non-Apple zoned NVMe) has scheduler '$active_sched', expected 'mq-deadline' or 'kyber'"
        fi
      else
        if [[ $active_sched != "kyber" ]]; then
          add_fail "$disk (non-Apple NVMe, driver=$driver) has scheduler '$active_sched', expected 'kyber'"
        fi
      fi
    fi
  done

  if (( require_apple_nvme && apple_nvme_count == 0 )); then
    add_fail "no nvme-apple block devices found under $sys_block_dir"
  fi
fi

# 2. Inspect 60-omarchy-io-scheduler.rules and any later drop-ins
echo "=== udev I/O scheduler rules ($udev_rules_dir) ==="
rule_path=""
rule_source="missing"
if [[ -f "$udev_rules_dir/60-omarchy-io-scheduler.rules" ]]; then
  rule_path="$udev_rules_dir/60-omarchy-io-scheduler.rules"
  rule_source="etc"
elif [[ -f "$vendor_udev_rules_dir/60-omarchy-io-scheduler.rules" ]]; then
  rule_path="$vendor_udev_rules_dir/60-omarchy-io-scheduler.rules"
  rule_source="vendor"
fi

rule_policy="missing"
udevadm_verify_status="skipped"

if [[ -z $rule_path ]]; then
  echo "rule_file=missing"
  if (( require_rule_fix )); then
    add_fail "60-omarchy-io-scheduler.rules not found in $udev_rules_dir or $vendor_udev_rules_dir"
  else
    add_note "60-omarchy-io-scheduler.rules not found in $udev_rules_dir or $vendor_udev_rules_dir"
  fi
else
  # Parse active (non-comment) rules with POSIX awk (no SIGPIPE)
  rule_analysis=$(awk '
    /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
    {
      line = $0
      if (line ~ /RUN(\{[^}]*\})?(\+?=|:=)/ && line ~ /queue\/scheduler/) {
        has_unsafe_run = 1
      }
      if (line ~ /DRIVERS=="nvme-apple"/ && match(line, /GOTO="[^"]+"/)) {
        if (!seen_attr_write) {
          has_apple_guard = 1
          goto_label = substr(line, RSTART + 6, RLENGTH - 7)
          if (line ~ /ATTR\{nsid\}!="1"/) {
            guard_skips_fw_only = 1
          } else {
            guard_skips_all = 1
          }
        }
      }
      if (line ~ /ATTR\{queue\/scheduler\}="kyber"/) {
        seen_attr_write = 1
        has_kyber_attr = 1
      }
      if (seen_attr_write && goto_label != "" && index(line, "LABEL=\"" goto_label "\"") > 0) {
        has_matching_label = 1
      }
    }
    END {
      if (has_unsafe_run) {
        print "unsafe-run"
      } else if (has_apple_guard && has_matching_label && guard_skips_fw_only && has_kyber_attr) {
        print "skip-fw-ns"
      } else if (has_apple_guard && has_matching_label && guard_skips_all && has_kyber_attr) {
        print "skip-all"
      } else if (has_kyber_attr) {
        print "unpatched"
      } else {
        print "custom"
      }
    }
  ' "$rule_path")
  rule_policy=$rule_analysis

  if (( ! skip_udevadm_verify )) && command -v "$udevadm_cmd" >/dev/null 2>&1; then
    verify_out=""
    set +e
    verify_out=$("$udevadm_cmd" verify --no-summary "$rule_path" 2>&1)
    verify_rc=$?
    set -e
    if (( verify_rc == 0 )); then
      udevadm_verify_status="ok"
    else
      udevadm_verify_status="failed(rc=$verify_rc)"
      add_fail "udevadm verify failed on $rule_path (rc=$verify_rc)"
    fi
  fi

  echo "rule_file=$rule_path source=$rule_source policy=$rule_policy udevadm_verify=$udevadm_verify_status"

  case $rule_policy in
    unsafe-run)
      add_fail "$rule_path uses RUN to write queue/scheduler (runs after and clobbers 64-btrfs-zoned.rules and user overrides)"
      ;;
    unpatched)
      if (( require_rule_fix )); then
        add_fail "$rule_path lacks an nvme-apple guard before ATTR{queue/scheduler}=\"kyber\" (parallel udev workers will race with -EBUSY)"
      else
        add_note "$rule_path lacks an nvme-apple guard before ATTR{queue/scheduler}=\"kyber\""
      fi
      ;;
    skip-fw-ns)
      if (( require_rule_fix )) && [[ $expected_primary_sched != "kyber" ]]; then
        add_fail "$rule_path applies kyber to nvme-apple nsid=1 (policy=skip-fw-ns), which conflicts with --expected-primary-sched=$expected_primary_sched"
      fi
      ;;
    skip-all)
      if (( require_rule_fix )) && [[ $expected_primary_sched != "none" ]]; then
        add_fail "$rule_path skips all nvme-apple namespaces (policy=skip-all), which conflicts with --expected-primary-sched=$expected_primary_sched"
      fi
      ;;
    *)
      if (( require_rule_fix )); then
        add_fail "$rule_path has unrecognized I/O scheduler policy '$rule_policy'"
      fi
      ;;
  esac
fi

# Check for later drop-ins (61-*..99-*) in udev_rules_dir trying to patch around unpatched 60-
later_sched_rules=()
if [[ -d $udev_rules_dir ]]; then
  while IFS= read -r f; do
    [[ -n $f ]] && later_sched_rules+=("$f")
  done < <(
    shopt -s nullglob
    for f in "$udev_rules_dir"/*.rules; do
      b=${f##*/}
      [[ $b == "60-omarchy-io-scheduler.rules" ]] && continue
      if [[ $b =~ ^([0-9]+)- ]]; then
        prio=$((10#${BASH_REMATCH[1]}))
        if (( prio > 60 )) && awk '/^[[:space:]]*#/ { next } /queue\/scheduler/ { found=1 } END { exit(found ? 0 : 1) }' "$f"; then
          printf '%s\n' "$b"
        fi
      fi
    done | sort
  )
fi

if (( ${#later_sched_rules[@]} > 0 )); then
  echo "later_scheduler_rules=${later_sched_rules[*]}"
  if [[ $rule_policy == "unpatched" ]]; then
    msg="later rule(s) (${later_sched_rules[*]}) run after unpatched 60-omarchy-io-scheduler.rules; 60- still races in parallel and logs -EBUSY"
    if (( require_rule_fix )); then
      add_fail "$msg"
    else
      add_note "$msg"
    fi
  fi
else
  echo "later_scheduler_rules=none"
fi

# 3. Inspect boot journal for queue/scheduler -EBUSY / write failures
echo "=== journal I/O scheduler errors ==="
journal_awk='
  /queue\/scheduler/ && (/Failed to write/ || /Device or resource busy/ || /-EBUSY/) {
    total++
    if (/Device or resource busy/ || /-EBUSY/) ebusy++
    disk = "unknown"
    if (match($0, /(nvme[0-9]+n[0-9]+|sd[a-z]+|mmcblk[0-9]+|vd[a-z]+):/)) {
      disk = substr($0, RSTART, RLENGTH - 1)
    }
    disks[disk]++
  }
  END {
    printf "total=%d ebusy=%d", total + 0, ebusy + 0
    if (total > 0) {
      printf " disks="
      n = 0
      for (d in disks) {
        keys[++n] = d
      }
      # Simple deterministic sort
      for (i = 1; i <= n; i++) {
        for (j = i + 1; j <= n; j++) {
          if (keys[j] < keys[i]) {
            tmp = keys[i]; keys[i] = keys[j]; keys[j] = tmp
          }
        }
      }
      for (i = 1; i <= n; i++) {
        if (i > 1) printf ","
        printf "%s:%d", keys[i], disks[keys[i]]
      }
    }
    printf "\n"
  }
'

journal_summary=""
journal_source="journalctl(boot=$journal_boot)"
if [[ -n $journal_file ]]; then
  journal_source="file($journal_file)"
  journal_summary=$(awk "$journal_awk" "$journal_file")
else
  if command -v "$journalctl_cmd" >/dev/null 2>&1; then
    set +e
    journal_summary=$("$journalctl_cmd" -b "$journal_boot" --no-pager 2>/dev/null | awk "$journal_awk")
    j_rc=$?
    set -e
    if (( j_rc != 0 )) || [[ -z $journal_summary ]]; then
      journal_summary="total=0 ebusy=0"
      add_note "could not read journal via '$journalctl_cmd -b $journal_boot'"
    fi
  else
    journal_summary="total=0 ebusy=0"
    add_note "journalctl command '$journalctl_cmd' not available"
  fi
fi

echo "journal_source=$journal_source $journal_summary"

j_total=0
j_ebusy=0
if [[ $journal_summary =~ total=([0-9]+)[[:space:]]+ebusy=([0-9]+) ]]; then
  j_total=${BASH_REMATCH[1]}
  j_ebusy=${BASH_REMATCH[2]}
fi

if (( j_total > 0 )); then
  add_fail "journal recorded $j_total udev queue/scheduler write error(s) ($j_ebusy EBUSY): $journal_summary"
fi

# Summary output
for n in "${notes[@]}"; do
  echo "NOTE: $n"
done

if (( ${#failures[@]} > 0 )); then
  for f in "${failures[@]}"; do
    echo "FAIL: $f"
  done
  echo "RESULT: FAIL (${#failures[@]} issue(s))"
  exit 1
fi

echo "RESULT: PASS (apple_nvme=$apple_nvme_count non_apple_nvme=$non_apple_nvme_count expected_primary=$expected_primary_sched)"
exit 0
