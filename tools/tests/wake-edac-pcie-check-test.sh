#!/bin/bash
# Host tests for tools/wake-edac-pcie-check.sh (OMS-65).
# Runs as a normal user on any Linux:
#   bash tools/tests/wake-edac-pcie-check-test.sh
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd -- "$here/../.." && pwd)
checker=$repo/tools/wake-edac-pcie-check.sh

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fails=0
n=0

pass() {
  n=$((n + 1))
  echo "ok: $1"
}

fail() {
  n=$((n + 1))
  fails=$((fails + 1))
  echo "FAIL: $1" >&2
}

expect_rc() {
  local name=$1 want_rc=$2
  shift 2
  local rc=0
  "$@" >"$tmp/out" 2>"$tmp/err" || rc=$?
  if [[ $rc == "$want_rc" ]]; then
    pass "$name"
  else
    fail "$name (exit $rc, want $want_rc; out=$(tr '\n' ' ' <"$tmp/out") err=$(tr '\n' ' ' <"$tmp/err"))"
  fi
}

expect_stdout_contains() {
  local name=$1 needle=$2
  if grep -qF -- "$needle" "$tmp/out"; then
    pass "$name"
  else
    fail "$name (stdout missing '$needle'; got: $(tr '\n' ' ' <"$tmp/out"))"
  fi
}

expect_stdout_not_contains() {
  local name=$1 needle=$2
  if ! grep -qF -- "$needle" "$tmp/out" && ! grep -qF -- "$needle" "$tmp/err"; then
    pass "$name"
  else
    fail "$name (unexpected '$needle' leaked into output)"
  fi
}

expect_stderr_contains() {
  local name=$1 needle=$2
  if grep -qF -- "$needle" "$tmp/err"; then
    pass "$name"
  else
    fail "$name (stderr missing '$needle'; got: $(tr '\n' ' ' <"$tmp/err"))"
  fi
}

# --- Cmdline fixtures ---

cat >"$tmp/cmdline-clean" <<'EOF'
root=UUID=4f4d5801-524f-4f54-8000-000000000001 rw rootflags=subvol=@,x-systemd.device-timeout=0 zswap.enabled=0 rootfstype=btrfs user4k=on rd.luks.name=00000000-1111-2222-3333-444444444444=root quiet splash loglevel=0 systemd.show_status=false rd.udev.log_level=0 vt.global_cursor_default=0 plymouth.ignore-serial-consoles
EOF

cat >"$tmp/cmdline-logbuf" <<'EOF'
root=UUID=4f4d5801-524f-4f54-8000-000000000001 rw rootflags=subvol=@,x-systemd.device-timeout=0 zswap.enabled=0 rootfstype=btrfs user4k=on rd.luks.name=aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee=root quiet splash loglevel=0 systemd.show_status=false rd.udev.log_level=0 vt.global_cursor_default=0 plymouth.ignore-serial-consoles log_buf_len=16M
EOF

cat >"$tmp/cmdline-multi-debug" <<'EOF'
root=UUID=4f4d5801-524f-4f54-8000-000000000001 rw debug earlycon ignore_loglevel log_buf_len=16M log_buf_len=16M pm_async=0 pm_print_times=1 no_console_suspend initcall_debug dyndbg=file* systemd.debug_shell systemd.log_level=debug t6041_sleep.stage=1 appledrm.t6041_s2r_stage=10
EOF

cat >"$tmp/cmdline-benign-off" <<'EOF'
root=UUID=4f4d5801-524f-4f54-8000-000000000001 rw quiet loglevel=0 pm_async=1 pm_print_times=0 initcall_debug=0 systemd.debug_shell=0 systemd.debug-shell=false
EOF

: >"$tmp/cmdline-empty"

# --- Kernel log fixtures ---

cat >"$tmp/log-clean-boot" <<'EOF'
[    1.276000] pcieport 0000:00:01.0: mask Replay Timer Timeout Correctable Errors due to 0000:02:00.0 hardware defect
[    1.280000] sdhci-pci 0000:02:00.0: SDHCI controller found [17a0:9755] (rev 2)
[   27.146000] apple_soc_edac 24f000000.error-handler: monitoring 38 error sources
[   27.151000] apple_soc_edac event-log-handler: monitoring 21 error sources
[   28.100000] Bluetooth: hci0: HCI LE Coded PHY feature bit is set, but its usage is not supported.
[   28.200000] hci_bcm4377 0000:01:00.1: controller ACL MTU 2586 exceeds the ACL ring's 1024, using 1024
EOF

cat >"$tmp/log-clean-wake" <<'EOF'
[   27.146000] apple_soc_edac 24f000000.error-handler: monitoring 38 error sources
[   27.151000] apple_soc_edac event-log-handler: monitoring 21 error sources
[  977.552009] PM: suspend entry (deep)
[  978.646696] Enabling non-boot CPUs ...
[  978.647887] pcie-apple 1cb0000000.pcie: S2R: /pcie@1cb0000000/pci@0,0 lost its link, setting it up again
[  978.648005] pcie-apple 1cb0000000.pcie: S2R: /pcie@1cb0000000/pci@1,0 lost its link, setting it up again
[  978.648224] pcie-apple 1cb0000000.pcie: S2R: /pcie@1cb0000000/pci@0,0 link back before its functions resume
[  978.648617] pcie-apple 1cb0000000.pcie: S2R: /pcie@1cb0000000/pci@1,0 link back before its functions resume
[  978.677982] brcmfmac 0000:01:00.0: S2R: L1.2 off on the link set up again
[  978.678083] sdhci-pci 0000:02:00.0: S2R: L1.2 off on the link set up again
[  978.699372] hci_bcm4377 0000:01:00.1: device marked for reset, reinitializing hardware before open
[  978.699464] hci_bcm4377 0000:01:00.1: performing hardware reset recovery
[  978.699701] PM: suspend exit
[  979.019015] hci_bcm4377 0000:01:00.1: hardware reset recovery completed successfully
[  979.611008] Bluetooth: hci0: firmware booted again after the sleep
EOF

cat >"$tmp/log-wake-suppressed" <<'EOF'
[  977.552009] PM: suspend entry (deep)
[  978.648224] pcie-apple 1cb0000000.pcie: S2R: /pcie@1cb0000000/pci@0,0 link back before its functions resume
[  978.648617] pcie-apple 1cb0000000.pcie: S2R: /pcie@1cb0000000/pci@1,0 link back before its functions resume
[  978.648700] apple_soc_edac event-log-handler: event-log source 9 asserted since the wake (1), not reported
[  978.699701] PM: suspend exit
EOF

# Exact live 2.3 J616c wake (boot -11): clean PCIe/BT recovery, 9x EDAC source 9 + masked.
cat >"$tmp/log-live-23-wake" <<'EOF'
Nov 30 16:56:17 host kernel: apple_soc_edac 24f000000.error-handler: monitoring 38 error sources
Nov 30 16:56:17 host kernel: apple_soc_edac event-log-handler: monitoring 21 error sources
Nov 30 17:11:09 host kernel: PM: suspend entry (deep)
Nov 30 17:13:06 host kernel: pcie-apple 1cb0000000.pcie: S2R: /pcie@1cb0000000/pci@0,0 lost its link, setting it up again
Nov 30 17:13:06 host kernel: pcie-apple 1cb0000000.pcie: S2R: /pcie@1cb0000000/pci@1,0 lost its link, setting it up again
Nov 30 17:13:06 host kernel: pcie-apple 1cb0000000.pcie: S2R: /pcie@1cb0000000/pci@0,0 link back before its functions resume
Nov 30 17:13:06 host kernel: pcie-apple 1cb0000000.pcie: S2R: /pcie@1cb0000000/pci@1,0 link back before its functions resume
Nov 30 17:13:06 host kernel: EDAC DEVICE1: UE: apple_soc_edac instance: event-log-handler0 block: platform0 count: 1 'event-log source 9'
Nov 30 17:13:06 host kernel: apple_soc_edac event-log-handler: hardware error: event-log source 9 (IRQ 249)
Nov 30 17:13:06 host kernel: brcmfmac 0000:01:00.0: S2R: L1.2 off on the link set up again
Nov 30 17:13:06 host kernel: sdhci-pci 0000:02:00.0: S2R: L1.2 off on the link set up again
Nov 30 17:13:06 host kernel: hci_bcm4377 0000:01:00.1: device marked for reset, reinitializing hardware before open
Nov 30 17:13:06 host kernel: hci_bcm4377 0000:01:00.1: performing hardware reset recovery
Nov 30 17:13:06 host kernel: PM: suspend exit
Nov 30 17:13:06 host kernel: hci_bcm4377 0000:01:00.1: hardware reset recovery completed successfully
Nov 30 17:13:07 host kernel: EDAC DEVICE1: UE: apple_soc_edac instance: event-log-handler0 block: platform0 count: 1 'event-log source 9'
Nov 30 17:13:07 host kernel: apple_soc_edac event-log-handler: hardware error: event-log source 9 (IRQ 249)
Nov 30 17:13:07 host kernel: Bluetooth: hci0: firmware booted again after the sleep
Nov 30 17:13:09 host kernel: EDAC DEVICE1: UE: apple_soc_edac instance: event-log-handler0 block: platform0 count: 1 'event-log source 9'
Nov 30 17:13:09 host kernel: apple_soc_edac event-log-handler: hardware error: event-log source 9 (IRQ 249)
Nov 30 17:13:13 host kernel: EDAC DEVICE1: UE: apple_soc_edac instance: event-log-handler0 block: platform0 count: 1 'event-log source 9'
Nov 30 17:13:13 host kernel: apple_soc_edac event-log-handler: hardware error: event-log source 9 (IRQ 249)
Nov 30 17:13:21 host kernel: EDAC DEVICE1: UE: apple_soc_edac instance: event-log-handler0 block: platform0 count: 1 'event-log source 9'
Nov 30 17:13:21 host kernel: apple_soc_edac event-log-handler: hardware error: event-log source 9 (IRQ 249)
Nov 30 17:13:38 host kernel: EDAC DEVICE1: UE: apple_soc_edac instance: event-log-handler0 block: platform0 count: 1 'event-log source 9'
Nov 30 17:13:38 host kernel: apple_soc_edac event-log-handler: hardware error: event-log source 9 (IRQ 249)
Nov 30 17:14:10 host kernel: EDAC DEVICE1: UE: apple_soc_edac instance: event-log-handler0 block: platform0 count: 1 'event-log source 9'
Nov 30 17:14:10 host kernel: apple_soc_edac event-log-handler: hardware error: event-log source 9 (IRQ 249)
Nov 30 17:15:10 host kernel: EDAC DEVICE1: UE: apple_soc_edac instance: event-log-handler0 block: platform0 count: 1 'event-log source 9'
Nov 30 17:15:10 host kernel: apple_soc_edac event-log-handler: hardware error: event-log source 9 (IRQ 249)
Nov 30 17:16:12 host kernel: EDAC DEVICE1: UE: apple_soc_edac instance: event-log-handler0 block: platform0 count: 1 'event-log source 9'
Nov 30 17:16:12 host kernel: apple_soc_edac event-log-handler: hardware error: event-log source 9 (IRQ 249)
Nov 30 17:16:12 host kernel: apple_soc_edac event-log-handler: event-log source 9 stays asserted, leaving IRQ 249 masked
EOF

# Earlier 1.16 J616c wake (boot -20): pre-s2r_noirq PCIe/SDHCI/BT errors + EDAC source 9.
cat >"$tmp/log-old-116-wake" <<'EOF'
[   68.747018] PM: suspend entry (deep)
[   72.540326] pcie-apple 1cb0000000.pcie: S2R: /pcie@1cb0000000/pci@0,0 lost its link, setting it up again
[   72.540404] pcie-apple 1cb0000000.pcie: S2R: /pcie@1cb0000000/pci@1,0 lost its link, setting it up again
[   72.540479] brcmfmac 0000:01:00.0: Unable to change power state from D3hot to D0, device inaccessible
[   72.540594] sdhci-pci 0000:02:00.0: Unable to change power state from D3hot to D0, device inaccessible
[   72.540695] hci_bcm4377 0000:01:00.1: Unable to change power state from unknown to D0, device inaccessible
[   72.540792] EDAC DEVICE1: UE: apple_soc_edac instance: event-log-handler0 block: platform0 count: 1 'event-log source 9'
[   72.549080] apple_soc_edac event-log-handler: hardware error: event-log source 9 (IRQ 249)
[   72.712260] Bluetooth: hci0: power lost in the sleep, rebinding the driver
[   72.712267] hci_bcm4377 0000:01:00.1: transport needs hardware reset on next open
[   72.712390] pci 0000:01:00.1: reprobe after command timeout deferred
[   72.713135] PM: suspend exit
EOF

# Multiple EDAC sources across boot and wake (including UE-only, hw-only, and no-status).
cat >"$tmp/log-edac-variants" <<'EOF'
[   10.000000] apple_soc_edac 24f000000.error-handler: hardware error: ni0 source 45 (IRQ 210)
[  100.000000] PM: suspend entry (deep)
[  105.000000] EDAC DEVICE1: UE: apple_soc_edac instance: event-log-handler0 block: platform0 count: 1 'event-log source 9'
[  105.100000] apple_soc_edac event-log-handler: event-log source 2 asserted with no status set
[  105.200000] PM: suspend exit
EOF

# Additional PCIe/SDHCI/BT/Wi-Fi error signatures.
cat >"$tmp/log-pcie-extra-errors" <<'EOF'
[  100.000000] PM: suspend entry (deep)
[  105.000000] pcie-apple 1cb0000000.pcie: S2R: /pcie@1cb0000000/pci@1,0 link not back (-110), its functions stay unreachable
[  105.100000] sdhci-pci 0000:02:00.0: Timeout waiting for hardware interrupt.
[  105.200000] hci_bcm4377 0000:01:00.1: function level reset failed: -110
[  105.300000] Bluetooth: hci0: firmware not back after the sleep: -110
[  105.400000] brcmfmac 0000:01:00.0: Dongle setup failed
[  105.500000] PM: suspend exit
EOF

# Refused deep sleep (no completed wake).
cat >"$tmp/log-refused-sleep" <<'EOF'
[   77.237014] PM: suspend entry (deep)
[   78.111274] t6041-sleep 508304000.sleep-controller: refused: no SEP has a sleep request ready
[   78.116951] PM: suspend exit
EOF

# Mixed cycles: 1 refused deep + 1 s2idle + 1 real deep.
cat >"$tmp/log-mixed-cycles" <<'EOF'
[   50.000000] PM: suspend entry (deep)
[   50.500000] t6041-sleep 508304000.sleep-controller: refused: no SEP has a sleep request ready
[   50.600000] PM: suspend exit
[  100.000000] PM: suspend entry (s2idle)
[  110.000000] PM: suspend exit
[  200.000000] PM: suspend entry (deep)
[  230.000000] pcie-apple 1cb0000000.pcie: S2R: /pcie@1cb0000000/pci@0,0 link back before its functions resume
[  230.100000] PM: suspend exit
EOF

# Partial log with only the masked-IRQ summary line (no preceding UE lines).
cat >"$tmp/log-edac-masked-only" <<'EOF'
[  100.000000] PM: suspend entry (deep)
[  105.000000] PM: suspend exit
[  290.000000] apple_soc_edac event-log-handler: event-log source 9 stays asserted, leaving IRQ 249 masked
EOF

# Large (>256 KiB) logs to guard against SIGPIPE under set -euo pipefail.
cp "$tmp/log-clean-wake" "$tmp/log-large-clean"
cp "$tmp/log-live-23-wake" "$tmp/log-large-err"
for i in $(seq 1 4000); do
  printf '[  %04d.000000] kernel padding line beyond pipe buffer size for sigpipe verification\n' "$i" >>"$tmp/log-large-clean"
  printf '[  %04d.000000] kernel padding line beyond pipe buffer size for sigpipe verification\n' "$i" >>"$tmp/log-large-err"
done

# --- Tests ---

# 1. Clean boot + clean cmdline.
expect_rc "clean boot passes" 0 bash "$checker" --dmesg "$tmp/log-clean-boot" --cmdline "$tmp/cmdline-clean"
expect_stdout_contains "clean boot reports 0 suspend cycles" "suspend_cycles: entries=0 deep=0 s2idle=0 exits=0 refused=0 completed_wakes=0"
expect_stdout_contains "clean boot reports 0 edac errors" "edac_errors: total=0 boot=0 wake=0 masked=0 wake_suppressed=0 sources=none masked_sources=none"
expect_stdout_contains "clean boot reports 0 pcie errors" "pcie_resume_errors: total=0 boot=0 wake=0 detail=none"
expect_stdout_contains "clean boot reports clean cmdline" "cmdline_debug_flags: none"
expect_stdout_not_contains "clean boot never prints LUKS UUID" "00000000-1111-2222-3333-444444444444"

# 2. --require-wake fails when no wake occurred.
expect_rc "clean boot fails with --require-wake" 1 bash "$checker" --dmesg "$tmp/log-clean-boot" --cmdline "$tmp/cmdline-clean" --require-wake
expect_stderr_contains "require-wake failure explains missing cycle" "no completed suspend/wake cycle observed"

# 3. Clean deep-sleep wake passes with --require-wake.
expect_rc "clean wake passes with --require-wake" 0 bash "$checker" --dmesg "$tmp/log-clean-wake" --cmdline "$tmp/cmdline-clean" --require-wake
expect_stdout_contains "clean wake counts completed deep cycle" "suspend_cycles: entries=1 deep=1 s2idle=0 exits=1 refused=0 completed_wakes=1"
expect_stdout_contains "clean wake counts noirq PCIe + BT recovery" "pcie_wake_recovery: noirq_links_back=2 l1_2_off=2 bt_reset_ok=1 bt_fw_rebooted=1"

# 4. 3.1 wake-latched debug suppression does not fail.
expect_rc "wake-latched suppressed EDAC line passes" 0 bash "$checker" --dmesg "$tmp/log-wake-suppressed" --cmdline "$tmp/cmdline-clean" --require-wake
expect_stdout_contains "wake-latched suppression counted" "edac_errors: total=0 boot=0 wake=0 masked=0 wake_suppressed=1 sources=none masked_sources=none"

# 5. Live 2.3 J616c wake fixture: EDAC source 9 fails, PCIe/BT clean.
expect_rc "live 2.3 wake fails on EDAC source 9" 1 bash "$checker" --dmesg "$tmp/log-live-23-wake" --cmdline "$tmp/cmdline-clean" --require-wake
expect_stdout_contains "live 2.3 deduplicates UE+hw_err to 9" "edac_errors: total=9 boot=0 wake=9 masked=1 wake_suppressed=0 sources=event-log source 9(x9) masked_sources=event-log source 9"
expect_stdout_contains "live 2.3 has 0 PCIe resume errors" "pcie_resume_errors: total=0 boot=0 wake=0 detail=none"
expect_stdout_contains "live 2.3 records PCIe+BT wake recovery" "pcie_wake_recovery: noirq_links_back=2 l1_2_off=2 bt_reset_ok=1 bt_fw_rebooted=1"
expect_stderr_contains "live 2.3 stderr cites event-log source 9" "sources=event-log source 9(x9)"

# 6. Older 1.16 J616c wake fixture: catches all 6 PCIe/SDHCI/BT errors + EDAC.
expect_rc "old 1.16 wake fails on EDAC and PCIe" 1 bash "$checker" --dmesg "$tmp/log-old-116-wake" --cmdline "$tmp/cmdline-clean"
expect_stdout_contains "old 1.16 catches all 6 PCIe/SDHCI/BT errors" "pcie_resume_errors: total=6 boot=0 wake=6 detail=brcmfmac:d0-inaccessible(x1),sdhci-pci:d0-inaccessible(x1),hci_bcm4377:d0-inaccessible(x1),bluetooth:power-lost-rebind(x1),hci_bcm4377:reset-needed(x1),pci:reprobe-deferred(x1)"
expect_stdout_contains "old 1.16 reports 0 noirq recovery" "pcie_wake_recovery: noirq_links_back=0 l1_2_off=0 bt_reset_ok=0 bt_fw_rebooted=0"

# 7. EDAC variants: multi-source, boot vs wake, UE-only, hw-only, no-status, masked-only.
expect_rc "EDAC variants fail" 1 bash "$checker" --dmesg "$tmp/log-edac-variants" --cmdline "$tmp/cmdline-clean"
expect_stdout_contains "EDAC variants split boot and wake sources" "edac_errors: total=3 boot=1 wake=2 masked=0 wake_suppressed=0 sources=ni0 source 45(x1),event-log source 9(x1),event-log source 2(x1) masked_sources=none"
expect_rc "masked-only EDAC line fails" 1 bash "$checker" --dmesg "$tmp/log-edac-masked-only" --cmdline "$tmp/cmdline-clean"
expect_stdout_contains "masked-only EDAC reports masked=1" "edac_errors: total=0 boot=0 wake=0 masked=1 wake_suppressed=0 sources=none masked_sources=event-log source 9"

# 8. Extra PCIe/SDHCI/BT/Wi-Fi error patterns.
expect_rc "extra PCIe/SDHCI/BT/Wi-Fi errors fail" 1 bash "$checker" --dmesg "$tmp/log-pcie-extra-errors" --cmdline "$tmp/cmdline-clean"
expect_stdout_contains "extra errors classified cleanly" "pcie_resume_errors: total=5 boot=0 wake=5 detail=pcie-apple:link-resume-failed(x1),sdhci-pci:resume-error(x1),hci_bcm4377:resume-error(x1),bluetooth:resume-failed(x1),brcmfmac:resume-error(x1)"

# 9. Refused sleep tracking.
expect_rc "refused sleep passes without --require-wake" 0 bash "$checker" --dmesg "$tmp/log-refused-sleep" --cmdline "$tmp/cmdline-clean"
expect_stdout_contains "refused sleep counted as refused=1 completed=0" "suspend_cycles: entries=1 deep=1 s2idle=0 exits=1 refused=1 completed_wakes=0"
expect_rc "refused sleep fails with --require-wake" 1 bash "$checker" --dmesg "$tmp/log-refused-sleep" --cmdline "$tmp/cmdline-clean" --require-wake

# 10. Mixed suspend cycles.
expect_rc "mixed cycles pass with --require-wake" 0 bash "$checker" --dmesg "$tmp/log-mixed-cycles" --cmdline "$tmp/cmdline-clean" --require-wake
expect_stdout_contains "mixed cycles report deep/s2idle/refused/completed" "suspend_cycles: entries=3 deep=2 s2idle=1 exits=3 refused=1 completed_wakes=2"

# 11. Cmdline checks (log_buf_len=16M, multi-debug dedup + glob safety, benign off, empty, --skip-cmdline).
expect_rc "log_buf_len=16M cmdline fails" 1 bash "$checker" --dmesg "$tmp/log-clean-boot" --cmdline "$tmp/cmdline-logbuf"
expect_stdout_contains "log_buf_len=16M reported" "cmdline_debug_flags: log_buf_len=16M"
expect_stderr_contains "log_buf_len=16M failure on stderr" "unexpected debug kernel cmdline flag(s)"
expect_stdout_not_contains "log_buf_len=16M output never leaks LUKS UUID" "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"

expect_rc "multi-debug cmdline fails and deduplicates" 1 bash "$checker" --dmesg "$tmp/log-clean-boot" --cmdline "$tmp/cmdline-multi-debug"
expect_stdout_contains "multi-debug preserves order, deduplicates, avoids globbing" "cmdline_debug_flags: debug,earlycon,ignore_loglevel,log_buf_len=16M,pm_async=0,pm_print_times=1,no_console_suspend,initcall_debug,dyndbg=file*,systemd.debug_shell,systemd.log_level=debug,t6041_sleep.stage=1,appledrm.t6041_s2r_stage=10"

expect_rc "benign off-valued debug flags pass" 0 bash "$checker" --dmesg "$tmp/log-clean-boot" --cmdline "$tmp/cmdline-benign-off"
expect_rc "empty cmdline passes" 0 bash "$checker" --dmesg "$tmp/log-clean-boot" --cmdline "$tmp/cmdline-empty"
expect_rc "--skip-cmdline ignores debug cmdline" 0 bash "$checker" --dmesg "$tmp/log-clean-boot" --skip-cmdline
expect_stdout_contains "--skip-cmdline reports skipped" "cmdline_source: skipped"

# 12. Large (>256 KiB) logs: zero SIGPIPE under pipefail.
expect_rc "large clean log (>256 KiB) passes without SIGPIPE" 0 bash "$checker" --dmesg "$tmp/log-large-clean" --cmdline "$tmp/cmdline-clean" --require-wake
expect_rc "large failing log (>256 KiB) fails cleanly without SIGPIPE" 1 bash "$checker" --dmesg "$tmp/log-large-err" --cmdline "$tmp/cmdline-clean" --require-wake

# 13. Environment overrides and dmesg fallback.
expect_rc "DMESG_FILE and CMDLINE_FILE env overrides pass" 0 env DMESG_FILE="$tmp/log-clean-wake" CMDLINE_FILE="$tmp/cmdline-clean" bash "$checker" --require-wake

bash_bin=$(command -v bash)

mkdir -p "$tmp/bin-dmesg"
cat >"$tmp/bin-dmesg/dmesg" <<EOF
#!/bin/sh
cat "$tmp/log-clean-wake"
EOF
chmod +x "$tmp/bin-dmesg/dmesg"
for cmd in awk tr grep cat; do
  ln -sf "$(command -v "$cmd")" "$tmp/bin-dmesg/$cmd"
done
expect_rc "falls back to dmesg when journalctl absent" 0 env PATH="$tmp/bin-dmesg" "$bash_bin" "$checker" --cmdline "$tmp/cmdline-clean" --require-wake
expect_stdout_contains "dmesg fallback records source: dmesg" "source: dmesg"

# 14. Exit-2 usage and source errors.
expect_rc "unknown option exits 2" 2 bash "$checker" --bogus
expect_rc "missing --dmesg value exits 2" 2 bash "$checker" --dmesg
expect_rc "unreadable --dmesg file exits 2" 2 bash "$checker" --dmesg "$tmp/no-such-log" --cmdline "$tmp/cmdline-clean"
expect_rc "unreadable --cmdline file exits 2" 2 bash "$checker" --dmesg "$tmp/log-clean-boot" --cmdline "$tmp/no-such-cmdline"
expect_rc "conflicting --dmesg and --boot exits 2" 2 bash "$checker" --dmesg "$tmp/log-clean-boot" --boot 0 --skip-cmdline
expect_rc "conflicting --cmdline and --skip-cmdline exits 2" 2 bash "$checker" --dmesg "$tmp/log-clean-boot" --cmdline "$tmp/cmdline-clean" --skip-cmdline

mkdir -p "$tmp/bin-empty"
for cmd in awk tr; do
  ln -sf "$(command -v "$cmd")" "$tmp/bin-empty/$cmd"
done
expect_rc "no journalctl or dmesg exits 2" 2 env PATH="$tmp/bin-empty" "$bash_bin" "$checker" --cmdline "$tmp/cmdline-clean"
expect_rc "--boot without journalctl exits 2" 2 env PATH="$tmp/bin-empty" "$bash_bin" "$checker" --boot 0 --cmdline "$tmp/cmdline-clean"

echo "$n tests, $fails failed"
((fails == 0))
