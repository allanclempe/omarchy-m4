#!/bin/bash
# Read-only check for post-wake EDAC errors, PCIe/SDHCI/Bluetooth resume
# errors, and leftover debug kernel cmdline flags on Apple T6041 (J616c)
# (OMS-65, JOURNEY 9.105).
#
# Usage:
#   bash tools/wake-edac-pcie-check.sh [--dmesg PATH | --boot SPEC] \
#     [--cmdline PATH | --skip-cmdline] [--require-wake]
#
# Environment overrides (also accepted for host tests):
#   DMESG_FILE    path to a captured kernel log file (optional; else
#                 journalctl -k -b [SPEC] --no-pager, falling back to dmesg)
#   JOURNAL_BOOT  boot specifier passed to journalctl -b (e.g. 0, -1, -11)
#   CMDLINE_FILE  path to kernel command line file (default: /proc/cmdline)
#
# Exit codes:
#   0  zero EDAC hardware/masked errors, zero PCIe/SDHCI/BT resume errors,
#      zero debug cmdline flags (unless --skip-cmdline), and >=1 completed
#      wake cycle if --require-wake
#   1  EDAC error or masked source found, PCIe/SDHCI/BT resume error found,
#      unexpected debug cmdline flag found, or no completed wake observed
#      (--require-wake)
#   2  usage error, unreadable input file, or no kernel log source available
set -euo pipefail

dmesg_file=${DMESG_FILE:-}
dmesg_explicit=0
if [[ -n $dmesg_file ]]; then dmesg_explicit=1; fi

boot_spec=${JOURNAL_BOOT:-}
boot_explicit=0
if [[ -n $boot_spec ]]; then boot_explicit=1; fi

cmdline_file=${CMDLINE_FILE:-/proc/cmdline}
cmdline_explicit=0
if [[ -n ${CMDLINE_FILE:-} ]]; then cmdline_explicit=1; fi

skip_cmdline=0
require_wake=0

usage() {
  cat >&2 <<'EOF'
usage: wake-edac-pcie-check.sh [--dmesg PATH | --boot SPEC] [--cmdline PATH | --skip-cmdline] [--require-wake]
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
    --cmdline)
      (($# >= 2)) || usage
      cmdline_file=$2
      cmdline_explicit=1
      shift
      ;;
    --skip-cmdline) skip_cmdline=1 ;;
    --require-wake) require_wake=1 ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
  shift
done

if ((dmesg_explicit && boot_explicit)); then
  echo "wake-edac-pcie-check: --dmesg and --boot cannot be combined" >&2
  exit 2
fi

if ((skip_cmdline && cmdline_explicit)); then
  echo "wake-edac-pcie-check: --cmdline and --skip-cmdline cannot be combined" >&2
  exit 2
fi

if ((dmesg_explicit)); then
  if [[ ! -f $dmesg_file || ! -r $dmesg_file ]]; then
    echo "wake-edac-pcie-check: dmesg file unreadable ($dmesg_file)" >&2
    exit 2
  fi
fi

if ((!skip_cmdline)); then
  if [[ ! -f $cmdline_file || ! -r $cmdline_file ]]; then
    echo "wake-edac-pcie-check: cmdline file unreadable ($cmdline_file)" >&2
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
    echo "wake-edac-pcie-check: unable to read kernel log for boot $boot_spec via journalctl" >&2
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
  echo "wake-edac-pcie-check: unable to read kernel log (pass --dmesg PATH or run with journalctl/dmesg access)" >&2
  exit 2
fi

# Single-pass full-EOF parser (never exits early, avoiding SIGPIPE on streams).
awk_prog='
  BEGIN {
    suspend_entries = 0; suspend_deep = 0; suspend_s2idle = 0
    suspend_exits = 0; suspend_refused = 0; wakes_completed = 0
    seen_suspend = 0; in_cycle = 0; cycle_refused = 0

    edac_src_n = 0
    edac_masked_n = 0; edac_masked_total = 0
    edac_wake_suppressed = 0

    pcie_err_total = 0; pcie_err_boot = 0; pcie_err_wake = 0
    pcie_err_n = 0
    pcie_noirq_links = 0; pcie_l1_2_off = 0
    bt_reset_ok = 0; bt_fw_rebooted = 0
  }
  function note_edac_src(s) {
    if (s == "") s = "unknown"
    if (!(s in edac_src_seen)) {
      edac_src_seen[s] = 1
      edac_src_order[++edac_src_n] = s
    }
  }
  function note_edac_masked(s) {
    if (s == "") s = "unknown"
    edac_masked_total++
    if (!(s in edac_masked_seen)) {
      edac_masked_seen[s] = 1
      edac_masked_order[++edac_masked_n] = s
    }
  }
  function note_pcie_err(key) {
    pcie_err_total++
    if (seen_suspend) pcie_err_wake++
    else pcie_err_boot++
    if (!(key in pcie_err_seen)) {
      pcie_err_seen[key] = 1
      pcie_err_order[++pcie_err_n] = key
    }
    pcie_err_cnt[key]++
  }
  function max2(a, b) {
    return (a > b) ? a : b
  }
  function trim(s) {
    sub(/^[[:space:]]+/, "", s)
    sub(/[[:space:]]+$/, "", s)
    return s
  }

  # --- Suspend / resume cycle tracking ---
  /PM: suspend entry/ {
    suspend_entries++
    seen_suspend = 1
    in_cycle = 1
    cycle_refused = 0
    if ($0 ~ /PM: suspend entry \(deep\)/) suspend_deep++
    else if ($0 ~ /PM: suspend entry \(s2idle\)/) suspend_s2idle++
    next
  }
  /t6041-sleep [A-Za-z0-9_.:-]+: refused:|refused before SEP SLEEP|PM: Some devices failed to suspend/ {
    if (in_cycle && !cycle_refused) {
      cycle_refused = 1
      suspend_refused++
    }
    next
  }
  /PM: suspend exit/ {
    suspend_exits++
    if (in_cycle && !cycle_refused) wakes_completed++
    else if (!in_cycle) wakes_completed++
    in_cycle = 0
    cycle_refused = 0
    next
  }

  # --- EDAC (apple_soc_edac) ---
  /EDAC DEVICE[0-9]+: UE: apple_soc_edac/ {
    src = "unknown"
    i1 = index($0, sq)
    if (i1 > 0) {
      rest = substr($0, i1 + 1)
      i2 = index(rest, sq)
      if (i2 > 1) src = substr(rest, 1, i2 - 1)
    }
    note_edac_src(src)
    if (seen_suspend) edac_ue_wake[src]++
    else edac_ue_boot[src]++
    next
  }
  /apple_soc_edac [A-Za-z0-9_.:-]+: hardware error: / {
    src = $0
    sub(/^.*hardware error:[[:space:]]*/, "", src)
    sub(/[[:space:]]*\(IRQ[[:space:]]+[0-9]+\).*$/, "", src)
    src = trim(src)
    note_edac_src(src)
    if (seen_suspend) edac_hw_wake[src]++
    else edac_hw_boot[src]++
    next
  }
  /apple_soc_edac [A-Za-z0-9_.:-]+: .* asserted with no status set/ {
    src = $0
    sub(/^.*apple_soc_edac [A-Za-z0-9_.:-]+:[[:space:]]*/, "", src)
    sub(/[[:space:]]+asserted with no status set.*$/, "", src)
    src = trim(src)
    note_edac_src(src)
    if (seen_suspend) edac_other_wake[src]++
    else edac_other_boot[src]++
    next
  }
  /apple_soc_edac [A-Za-z0-9_.:-]+: .* stays asserted, leaving IRQ [0-9]+ masked/ {
    src = $0
    sub(/^.*apple_soc_edac [A-Za-z0-9_.:-]+:[[:space:]]*/, "", src)
    sub(/[[:space:]]+stays asserted, leaving IRQ [0-9]+ masked.*$/, "", src)
    src = trim(src)
    note_edac_masked(src)
    next
  }
  /apple_soc_edac [A-Za-z0-9_.:-]+: .* asserted since the wake \([0-9]+\), not reported/ {
    edac_wake_suppressed++
    next
  }

  # --- PCIe / SDHCI / Bluetooth / Wi-Fi resume errors ---
  /(pcie-apple|sdhci-pci|hci_bcm4377|brcmfmac|pci) [A-Za-z0-9_.:-]+: Unable to change power state from .* to D0, device inaccessible/ {
    drv = "pci"
    if ($0 ~ /sdhci-pci /) drv = "sdhci-pci"
    else if ($0 ~ /hci_bcm4377 /) drv = "hci_bcm4377"
    else if ($0 ~ /brcmfmac /) drv = "brcmfmac"
    else if ($0 ~ /pcie-apple /) drv = "pcie-apple"
    note_pcie_err(drv ":d0-inaccessible")
    next
  }
  /pcie-apple [A-Za-z0-9_.:-]+: (S2R: .*(link not back|after training|failed)|Link.*timed out|failed to resume)/ {
    note_pcie_err("pcie-apple:link-resume-failed")
    next
  }
  /sdhci-pci [A-Za-z0-9_.:-]+: (PM: dpm_run_callback\(\): .* returns -|failed to resume|Timeout waiting for|Reset .* never completed|ADMA error|Controller never released inhibit)/ {
    note_pcie_err("sdhci-pci:resume-error")
    next
  }
  /hci_bcm4377 [A-Za-z0-9_.:-]+: transport needs hardware reset on next open/ {
    note_pcie_err("hci_bcm4377:reset-needed")
    next
  }
  /pci [A-Za-z0-9_.:-]+: reprobe after command timeout deferred/ {
    note_pcie_err("pci:reprobe-deferred")
    next
  }
  /Bluetooth: hci[0-9]+: power lost in the sleep, rebinding the driver/ {
    note_pcie_err("bluetooth:power-lost-rebind")
    next
  }
  /Bluetooth: hci[0-9]+: (firmware not back after the sleep|resume after the sleep failed)/ {
    note_pcie_err("bluetooth:resume-failed")
    next
  }
  /hci_bcm4377 [A-Za-z0-9_.:-]+: (function level reset failed|firmware boot handshake failed|RTI handshake failed|command timed out|PM: dpm_run_callback\(\): .* returns -|failed to resume)/ {
    note_pcie_err("hci_bcm4377:resume-error")
    next
  }
  /brcmfmac( [A-Za-z0-9_.:-]+)?: (PM: dpm_run_callback\(\): .* returns -|failed to resume|Dongle setup failed)/ {
    note_pcie_err("brcmfmac:resume-error")
    next
  }

  # --- Healthy S2R PCIe / BT wake recovery markers ---
  /pcie-apple [A-Za-z0-9_.:-]+: S2R: .* link back before its functions resume/ {
    pcie_noirq_links++
    next
  }
  /S2R: L1\.2 off on the link set up again/ {
    pcie_l1_2_off++
    next
  }
  /hci_bcm4377 [A-Za-z0-9_.:-]+: hardware reset recovery completed successfully/ {
    bt_reset_ok++
    next
  }
  /Bluetooth: hci[0-9]+: firmware booted again after the sleep/ {
    bt_fw_rebooted++
    next
  }

  END {
    edac_total = 0; edac_boot = 0; edac_wake = 0
    edac_sources = "none"
    for (i = 1; i <= edac_src_n; i++) {
      s = edac_src_order[i]
      b = max2(edac_ue_boot[s] + 0, edac_hw_boot[s] + 0) + (edac_other_boot[s] + 0)
      w = max2(edac_ue_wake[s] + 0, edac_hw_wake[s] + 0) + (edac_other_wake[s] + 0)
      t = b + w
      edac_boot += b
      edac_wake += w
      edac_total += t
      entry = s "(x" t ")"
      if (i == 1) edac_sources = entry
      else edac_sources = edac_sources "," entry
    }
    edac_masked_sources = "none"
    for (i = 1; i <= edac_masked_n; i++) {
      s = edac_masked_order[i]
      if (i == 1) edac_masked_sources = s
      else edac_masked_sources = edac_masked_sources "," s
    }
    pcie_detail = "none"
    for (i = 1; i <= pcie_err_n; i++) {
      k = pcie_err_order[i]
      entry = k "(x" pcie_err_cnt[k] ")"
      if (i == 1) pcie_detail = entry
      else pcie_detail = pcie_detail "," entry
    }
    printf "%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%s\t%s\t%d\t%d\t%d\t%s\t%d\t%d\t%d\t%d\n", \
      suspend_entries, suspend_deep, suspend_s2idle, suspend_exits, suspend_refused, wakes_completed, \
      edac_total, edac_boot, edac_wake, edac_masked_total, edac_wake_suppressed, \
      edac_sources, edac_masked_sources, \
      pcie_err_total, pcie_err_boot, pcie_err_wake, pcie_detail, \
      pcie_noirq_links, pcie_l1_2_off, bt_reset_ok, bt_fw_rebooted
  }
'

if ((dmesg_explicit)); then
  parsed=$(awk -v sq="'" "$awk_prog" "$dmesg_file")
else
  parsed=$(awk -v sq="'" "$awk_prog" <<<"$log_text")
fi

IFS=$'\t' read -r suspend_entries suspend_deep suspend_s2idle suspend_exits suspend_refused wakes_completed \
  edac_total edac_boot edac_wake edac_masked_total edac_wake_suppressed \
  edac_sources edac_masked_sources \
  pcie_err_total pcie_err_boot pcie_err_wake pcie_detail \
  pcie_noirq_links pcie_l1_2_off bt_reset_ok bt_fw_rebooted <<<"$parsed"

cmdline_source="skipped"
cmdline_flags_str="skipped"
cmdline_debug_count=0
if ((!skip_cmdline)); then
  cmdline_source=$cmdline_file
  cmdline_flags=()
  # Read tokens without pathname expansion.
  set -f
  # shellcheck disable=SC2046
  for tok in $(tr '\r\n\t' '   ' <"$cmdline_file"); do
    flagged=0
    case $tok in
      log_buf_len=* | debug | ignore_loglevel | earlycon | earlycon=* | \
      earlyprintk | earlyprintk=* | no_console_suspend | pm_async=0 | \
      pm_print_times | pm_print_times=1 | pm_print_times=y | pm_print_times=Y | \
      pm_print_times=true | initcall_debug | initcall_debug=1 | dyndbg=* | \
      systemd.debug_shell | systemd.debug_shell=1 | systemd.debug_shell=yes | \
      systemd.debug_shell=true | systemd.debug_shell=on | systemd.debug_shell=/dev/* | \
      systemd.debug-shell | systemd.debug-shell=1 | systemd.debug-shell=yes | \
      systemd.debug-shell=true | systemd.debug-shell=on | systemd.debug-shell=/dev/* | \
      systemd.log_level=debug | t6041_sleep.* | appledrm.t6041_s2r_stage=*)
        flagged=1
        ;;
    esac
    if ((flagged)); then
      seen=0
      for existing in "${cmdline_flags[@]-}"; do
        if [[ $existing == "$tok" ]]; then
          seen=1
          break
        fi
      done
      if ((!seen)); then
        cmdline_flags+=("$tok")
      fi
    fi
  done
  set +f
  cmdline_debug_count=${#cmdline_flags[@]}
  if ((cmdline_debug_count > 0)); then
    cmdline_flags_str=$(IFS=,; printf '%s' "${cmdline_flags[*]}")
  else
    cmdline_flags_str="none"
  fi
fi

failures=()

if ((edac_total > 0 || edac_masked_total > 0)); then
  failures+=("found $edac_total apple_soc_edac error(s) (boot=$edac_boot wake=$edac_wake masked=$edac_masked_total sources=$edac_sources)")
fi

if ((pcie_err_total > 0)); then
  failures+=("found $pcie_err_total PCIe/SDHCI/Bluetooth resume error(s) (boot=$pcie_err_boot wake=$pcie_err_wake detail=$pcie_detail)")
fi

if ((!skip_cmdline)) && ((cmdline_debug_count > 0)); then
  failures+=("unexpected debug kernel cmdline flag(s) in $cmdline_source: $cmdline_flags_str")
fi

if ((require_wake)) && ((wakes_completed == 0)); then
  failures+=("no completed suspend/wake cycle observed in kernel log (--require-wake; entries=$suspend_entries exits=$suspend_exits refused=$suspend_refused)")
fi

printf 'source: %s\n' "$log_source"
printf 'suspend_cycles: entries=%d deep=%d s2idle=%d exits=%d refused=%d completed_wakes=%d\n' \
  "$suspend_entries" "$suspend_deep" "$suspend_s2idle" "$suspend_exits" "$suspend_refused" "$wakes_completed"
printf 'edac_errors: total=%d boot=%d wake=%d masked=%d wake_suppressed=%d sources=%s masked_sources=%s\n' \
  "$edac_total" "$edac_boot" "$edac_wake" "$edac_masked_total" "$edac_wake_suppressed" \
  "$edac_sources" "$edac_masked_sources"
printf 'pcie_resume_errors: total=%d boot=%d wake=%d detail=%s\n' \
  "$pcie_err_total" "$pcie_err_boot" "$pcie_err_wake" "$pcie_detail"
printf 'pcie_wake_recovery: noirq_links_back=%d l1_2_off=%d bt_reset_ok=%d bt_fw_rebooted=%d\n' \
  "$pcie_noirq_links" "$pcie_l1_2_off" "$bt_reset_ok" "$bt_fw_rebooted"
printf 'cmdline_source: %s\n' "$cmdline_source"
printf 'cmdline_debug_flags: %s\n' "$cmdline_flags_str"

if ((${#failures[@]} > 0)); then
  for msg in "${failures[@]}"; do
    printf 'FAIL: %s\n' "$msg" >&2
  done
  exit 1
fi

echo "PASS: post-wake EDAC, PCIe/SDHCI/Bluetooth, and kernel cmdline clean"
