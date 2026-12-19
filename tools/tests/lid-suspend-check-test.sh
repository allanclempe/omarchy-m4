#!/bin/bash
# Offline host tests for tools/lid-suspend-check.sh and
# patches/omarchy-m-test-sleep-external-power.patch (OMS-87).
# Runs as a normal user on any Linux:
#   bash tools/tests/lid-suspend-check-test.sh
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd -- "$here/../.." && pwd)
checker=$repo/tools/lid-suspend-check.sh
patch=$repo/patches/omarchy-m-test-sleep-external-power.patch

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

expect_stderr_contains() {
  local name=$1 needle=$2
  if grep -qF -- "$needle" "$tmp/err"; then
    pass "$name"
  else
    fail "$name (stderr missing '$needle'; got: $(tr '\n' ' ' <"$tmp/err"))"
  fi
}

# Build a realistic fake root matching m5pro14 (J714s, omarchy-settings 4.6.1-1)
make_root() {
  local dir=$1
  mkdir -p \
    "$dir/proc/bus/input" \
    "$dir/etc/systemd/logind.conf.d" \
    "$dir/usr/share/omarchy/default/hypr/bindings" \
    "$dir/sys/power" \
    "$dir/home/dev/.local/share/omarchy-m-test/omarchy_m_test"

  cat >"$dir/proc/bus/input/devices" <<'EOF'
I: Bus=0000 Vendor=0000 Product=0000 Version=0000
N: Name="Apple USB-C DisplayPort HDMI/DP"
P: Phys=ALSA
H: Handlers=event3
B: EV=21
B: SW=140

I: Bus=0000 Vendor=0000 Product=0000 Version=0000
N: Name="Apple SMC power/lid events"
P: Phys=macsmc-input (0)
H: Handlers=kbd event6
B: EV=23
B: KEY=10000000000000 0
B: SW=1
EOF

  cat >"$dir/etc/systemd/logind.conf.d/30-lid-external-power.conf" <<'EOF'
[Login]
HandleLidSwitchExternalPower=ignore
EOF

  cat >"$dir/usr/share/omarchy/default/hypr/bindings/utilities.lua" <<'EOF'
o.bind("switch:on:Apple SMC power/lid events", nil, "omarchy-system-lid-close", { locked = true })
o.bind("switch:off:Apple SMC power/lid events", nil, "omarchy-system-lid-open", { locked = true })
EOF

  printf '[s2idle] deep\n' >"$dir/sys/power/mem_sleep"

  cat >"$dir/home/dev/.local/share/omarchy-m-test/omarchy_m_test/sleep.py" <<'EOF'
LOGIND_PROPERTIES = ("Docked", "HandleLidSwitch", "HandleLidSwitchDocked")
EOF
}

make_stub() {
  local path=$1 body=$2
  printf '#!/bin/sh\n%s\n' "$body" >"$path"
  chmod +x "$path"
}

root_ac=$tmp/root-ac
make_root "$root_ac"

# Fake busctl stubs
make_stub "$tmp/busctl-ac-ignore" 'printf "b false\ns \"suspend\"\ns \"ignore\"\ns \"ignore\"\nb true\nt 15000000\n"'
make_stub "$tmp/busctl-ac-unset" 'printf "b false\ns \"suspend\"\ns \"ignore\"\ns \"\"\nb true\nt 15000000\n"'
make_stub "$tmp/busctl-bat-suspend" 'printf "b false\ns \"suspend\"\ns \"ignore\"\ns \"ignore\"\nb false\nt 15000000\n"'
make_stub "$tmp/busctl-docked" 'printf "b true\ns \"suspend\"\ns \"ignore\"\ns \"ignore\"\nb true\nt 15000000\n"'
make_stub "$tmp/busctl-lid-ignore" 'printf "b false\ns \"ignore\"\ns \"ignore\"\ns \"ignore\"\nb false\nt 15000000\n"'
make_stub "$tmp/busctl-fail" 'exit 1'

# Fake systemd-inhibit stubs
make_stub "$tmp/inhibit-ok" 'cat <<'\''EOF'\''
NetworkManager 0 root 1401 NetworkManager sleep NetworkManager needs to turn off networks delay
lab-agent 0 root 36350 systemd-inhibit sleep tells the lab the Mac is going to sleep delay
Omarchy 1000 dev 36556 systemd-inhibit sleep Lock screen before suspend delay
EOF'
make_stub "$tmp/inhibit-block" 'cat <<'\''EOF'\''
Omarchy 1000 dev 4000 systemd-inhibit handle-lid-switch External display in use block
EOF'
make_stub "$tmp/inhibit-comm-sleep-what-idle" 'cat <<'\''EOF'\''
Omarchy Idle 1000 dev 4000 sleep idle Prevent screen idle block
EOF'
make_stub "$tmp/inhibit-who-idle-what-lid" 'cat <<'\''EOF'\''
idle blocker 1000 dev 4001 myproc handle-lid-switch Keep lid awake block
EOF'
make_stub "$tmp/inhibit-fail" 'exit 1'

# Fake journal fixtures
cat >"$tmp/journal-m5pro14" <<'EOF'
Dec 10 20:16:01.917561 lab-m5-pro systemd-logind[1262]: Lid closed.
Dec 10 20:17:39.319693 lab-m5-pro systemd-logind[1262]: Lid opened.
Dec 10 20:30:23.742989 lab-m5-pro systemd-logind[1262]: Lid closed.
Dec 10 20:30:23.752652 lab-m5-pro systemd-logind[1262]: Suspending...
Dec 10 20:30:27.753524 lab-m5-pro lab-agent[1421]: lab-agent: 2026/12/10 20:30:27 could not tell labd before sleeping: context deadline exceeded
Dec 10 20:30:27.974218 lab-m5-pro kernel: PM: suspend entry (s2idle)
Dec 11 06:37:19.294494 lab-m5-pro systemd-logind[1262]: Lid opened.
Dec 11 06:37:19.303043 lab-m5-pro kernel: PM: suspend exit
EOF

cat >"$tmp/journal-no-suspend" <<'EOF'
Dec 10 20:16:01.917561 lab-m5-pro systemd-logind[1262]: Lid closed.
Dec 10 20:17:39.319693 lab-m5-pro systemd-logind[1262]: Lid opened.
EOF

cat >"$tmp/journal-suspend-fail" <<'EOF'
Dec 10 20:30:23.742989 lab-m5-pro systemd-logind[1262]: Lid closed.
Dec 10 20:30:23.752652 lab-m5-pro systemd-logind[1262]: Suspending...
Dec 10 20:30:25.100000 lab-m5-pro kernel: PM: Some devices failed to suspend, or early wake event detected
EOF

# 1. m5pro14 live-equivalent state (on AC + unpatched sleep.py + clean overnight suspend): PASS with 2 warns
expect_rc "m5pro14 AC state passes with warnings" 0 \
  env HOME="$tmp/nohome" BUSCTL_CMD="$tmp/busctl-ac-ignore" INHIBIT_CMD="$tmp/inhibit-ok" \
  bash "$checker" --root "$root_ac" --journal "$tmp/journal-m5pro14" --require-suspend-seen
expect_stdout_contains "detects Apple SMC SW_LID" "PASS  lid_input_device: Apple SMC power/lid events (kbd event6) advertises SW_LID"
expect_stdout_contains "warns on AC with HandleLidSwitchExternalPower=ignore" "WARN  logind_lid_policy:"
expect_stdout_contains "notes effective external-power -> ignore" "effective now: external-power -> ignore"
expect_stdout_contains "notes lab-agent sleep delay inhibitor" "lab-agent sleep delay inhibitor"
expect_stdout_contains "warns unpatched sleep.py" "WARN  omarchy_m_test_sleep:"
expect_stdout_contains "journal sees s2idle suspend & lab-agent timeout" "suspend_entry=1(s2idle) suspend_exit=1 suspend_fail=0 lab_agent_presleep_timeout=1"
expect_stdout_contains "overall result 0 fail, 2 warn" "RESULT: PASS (0 fail, 2 warn)"

# 2. --require-battery-ready fails while on AC with HandleLidSwitchExternalPower=ignore
expect_rc "AC + HandleLidSwitchExternalPower=ignore fails with --require-battery-ready" 1 \
  env HOME="$tmp/nohome" BUSCTL_CMD="$tmp/busctl-ac-ignore" INHIBIT_CMD="$tmp/inhibit-ok" \
  bash "$checker" --root "$root_ac" --journal "$tmp/journal-m5pro14" --require-battery-ready
expect_stdout_contains "logind_lid_policy fails on --require-battery-ready" "FAIL  logind_lid_policy:"

# 3. On battery + patched sleep.py: 0 fail, 0 warn!
cat >"$tmp/patched-sleep.py" <<'EOF'
LOGIND_PROPERTIES = ("Docked", "HandleLidSwitch", "HandleLidSwitchDocked", "HandleLidSwitchExternalPower", "OnExternalPower")
EOF
expect_rc "battery state with patched sleep.py passes with 0 warnings" 0 \
  env HOME="$tmp/nohome" BUSCTL_CMD="$tmp/busctl-bat-suspend" INHIBIT_CMD="$tmp/inhibit-ok" \
  bash "$checker" --root "$root_ac" --journal "$tmp/journal-m5pro14" --sleep-py "$tmp/patched-sleep.py" \
  --require-battery-ready --require-suspend-seen
expect_stdout_contains "effective battery -> suspend" "effective now: battery -> suspend"
expect_stdout_contains "patched sleep.py passes" "PASS  omarchy_m_test_sleep:"
expect_stdout_contains "0 fail, 0 warn" "RESULT: PASS (0 fail, 0 warn)"

# 4. Docked on AC: logind_lid_policy PASS (effective docked -> ignore, clamshell expected)
expect_rc "docked on AC passes logind_lid_policy" 0 \
  env HOME="$tmp/nohome" BUSCTL_CMD="$tmp/busctl-docked" INHIBIT_CMD="$tmp/inhibit-ok" \
  bash "$checker" --root "$root_ac" --skip-journal --sleep-py "$tmp/patched-sleep.py" --require-battery-ready
expect_stdout_contains "effective docked -> ignore" "PASS  logind_lid_policy:"
expect_stdout_contains "docked effective text" "effective now: docked -> ignore"

# 5. HandleLidSwitch=ignore fails even on battery
expect_rc "HandleLidSwitch=ignore fails" 1 \
  env HOME="$tmp/nohome" BUSCTL_CMD="$tmp/busctl-lid-ignore" INHIBIT_CMD="$tmp/inhibit-ok" \
  bash "$checker" --root "$root_ac" --skip-journal --sleep-py "$tmp/patched-sleep.py"
expect_stdout_contains "battery lid close will not suspend" "FAIL  logind_lid_policy:"

# 6. Blocking handle-lid-switch inhibitor fails
expect_rc "blocking handle-lid-switch inhibitor fails" 1 \
  env HOME="$tmp/nohome" BUSCTL_CMD="$tmp/busctl-bat-suspend" INHIBIT_CMD="$tmp/inhibit-block" \
  bash "$checker" --root "$root_ac" --skip-journal --sleep-py "$tmp/patched-sleep.py"
expect_stdout_contains "reports blocking inhibitor" "FAIL  sleep_inhibitors: blocking lid/sleep inhibitor active: Omarchy(handle-lid-switch:block)"

# 7. Missing SW_LID input device fails
root_nolid=$tmp/root-nolid
make_root "$root_nolid"
cat >"$root_nolid/proc/bus/input/devices" <<'EOF'
I: Bus=0000 Vendor=0000 Product=0000 Version=0000
N: Name="Apple USB-C DisplayPort HDMI/DP"
H: Handlers=event3
B: EV=21
B: SW=140
EOF
expect_rc "missing SW_LID device fails" 1 \
  env HOME="$tmp/nohome" BUSCTL_CMD="$tmp/busctl-bat-suspend" INHIBIT_CMD="$tmp/inhibit-ok" \
  bash "$checker" --root "$root_nolid" --skip-journal --sleep-py "$tmp/patched-sleep.py"
expect_stdout_contains "no SW_LID found" "FAIL  lid_input_device: no SW_LID input device found"

# 8. Missing Hyprland Apple SMC binding fails
root_nohypr=$tmp/root-nohypr
make_root "$root_nohypr"
printf 'o.bind("switch:on:Lid Switch", nil, "omarchy-system-lid-close", { locked = true })\n' \
  >"$root_nohypr/usr/share/omarchy/default/hypr/bindings/utilities.lua"
expect_rc "missing Hyprland Apple SMC binding fails" 1 \
  env HOME="$tmp/nohome" BUSCTL_CMD="$tmp/busctl-bat-suspend" INHIBIT_CMD="$tmp/inhibit-ok" \
  bash "$checker" --root "$root_nohypr" --skip-journal --sleep-py "$tmp/patched-sleep.py"
expect_stdout_contains "missing SMC binding" "FAIL  lid_config:"

# 9. Journal with lid closed and no suspend warns by default, fails with --require-suspend-seen
expect_rc "journal without suspend warns by default" 0 \
  env HOME="$tmp/nohome" BUSCTL_CMD="$tmp/busctl-bat-suspend" INHIBIT_CMD="$tmp/inhibit-ok" \
  bash "$checker" --root "$root_ac" --journal "$tmp/journal-no-suspend" --sleep-py "$tmp/patched-sleep.py"
expect_stdout_contains "warns lid closed without suspend" "WARN  journal_lid_suspend:"

expect_rc "journal without suspend fails with --require-suspend-seen" 1 \
  env HOME="$tmp/nohome" BUSCTL_CMD="$tmp/busctl-bat-suspend" INHIBIT_CMD="$tmp/inhibit-ok" \
  bash "$checker" --root "$root_ac" --journal "$tmp/journal-no-suspend" --sleep-py "$tmp/patched-sleep.py" --require-suspend-seen
expect_stdout_contains "fails missing suspend entry" "FAIL  journal_lid_suspend:"

# 10. Journal with device suspend failure fails
expect_rc "journal with device suspend failure fails" 1 \
  env HOME="$tmp/nohome" BUSCTL_CMD="$tmp/busctl-bat-suspend" INHIBIT_CMD="$tmp/inhibit-ok" \
  bash "$checker" --root "$root_ac" --journal "$tmp/journal-suspend-fail" --sleep-py "$tmp/patched-sleep.py"
expect_stdout_contains "fails on suspend_fail" "FAIL  journal_lid_suspend:"

# 11. Unset HandleLidSwitchExternalPower ("") falls back to HandleLidSwitch on AC (F3)
expect_rc "unset HandleLidSwitchExternalPower on AC falls back to HandleLidSwitch" 0 \
  env BUSCTL_CMD="$tmp/busctl-ac-unset" INHIBIT_CMD="$tmp/inhibit-ok" \
  bash "$checker" --root "$root_ac" --skip-journal --sleep-py "$tmp/patched-sleep.py" --require-battery-ready
expect_stdout_contains "unset external-power prints fallback" "HandleLidSwitchExternalPower=unset OnExternalPower=true InhibitDelayMax=15s (effective now: external-power (unset) -> suspend)"

# 12. Failing busctl fails under --require-battery-ready (F4)
expect_rc "failing busctl fails under --require-battery-ready" 1 \
  env BUSCTL_CMD="$tmp/busctl-fail" INHIBIT_CMD="$tmp/inhibit-ok" \
  bash "$checker" --root "$root_ac" --skip-journal --sleep-py "$tmp/patched-sleep.py" --require-battery-ready
expect_stdout_contains "failing busctl reports FAIL" "FAIL  logind_lid_policy: could not query org.freedesktop.login1.Manager"

# 13. Failing systemd-inhibit warns instead of PASS (F5)
expect_rc "failing systemd-inhibit warns instead of PASS" 0 \
  env BUSCTL_CMD="$tmp/busctl-bat-suspend" INHIBIT_CMD="$tmp/inhibit-fail" \
  bash "$checker" --root "$root_ac" --skip-journal --sleep-py "$tmp/patched-sleep.py"
expect_stdout_contains "failing systemd-inhibit prints WARN" "WARN  sleep_inhibitors: could not query"

# 14. systemd-inhibit awk column anchoring handles COMM=sleep/WHAT=idle and WHO="idle blocker"/WHAT=handle-lid-switch (F6)
expect_rc "COMM=sleep with WHAT=idle does not false-fail" 0 \
  env BUSCTL_CMD="$tmp/busctl-bat-suspend" INHIBIT_CMD="$tmp/inhibit-comm-sleep-what-idle" \
  bash "$checker" --root "$root_ac" --skip-journal --sleep-py "$tmp/patched-sleep.py"
expect_stdout_contains "COMM=sleep WHAT=idle passes sleep_inhibitors" "PASS  sleep_inhibitors: no sleep/lid block inhibitors"

expect_rc "WHO containing idle with WHAT=handle-lid-switch is caught as FAIL" 1 \
  env BUSCTL_CMD="$tmp/busctl-bat-suspend" INHIBIT_CMD="$tmp/inhibit-who-idle-what-lid" \
  bash "$checker" --root "$root_ac" --skip-journal --sleep-py "$tmp/patched-sleep.py"
expect_stdout_contains "WHO idle blocker caught" "FAIL  sleep_inhibitors: blocking lid/sleep inhibitor active: idle blocker(handle-lid-switch:block)"

# 15. sleep.py auto-discovery isolates --root from host HOME, scans non-dev users and lab/engine copies, warns when absent (F7)
host_fake_home=$tmp/host-fake-home
mkdir -p "$host_fake_home/.local/share/omarchy-m-test/omarchy_m_test"
printf 'HandleLidSwitchExternalPower OnExternalPower\n' >"$host_fake_home/.local/share/omarchy-m-test/omarchy_m_test/sleep.py"

root_nondev=$tmp/root-nondev
make_root "$root_nondev"
rm -rf "$root_nondev/home/dev"
mkdir -p "$root_nondev/home/clempe/.local/share/lab/engine/0.2.16/omarchy-m-test/omarchy_m_test"
printf 'LOGIND_PROPERTIES = ("Docked", "HandleLidSwitch", "HandleLidSwitchDocked")\n' \
  >"$root_nondev/home/clempe/.local/share/lab/engine/0.2.16/omarchy-m-test/omarchy_m_test/sleep.py"

expect_rc "--root ignores patched host HOME and flags unpatched non-dev lab/engine sleep.py" 0 \
  env HOME="$host_fake_home" BUSCTL_CMD="$tmp/busctl-bat-suspend" INHIBIT_CMD="$tmp/inhibit-ok" \
  bash "$checker" --root "$root_nondev" --skip-journal
expect_stdout_contains "detects lab/engine unpatched sleep.py under non-dev home" "WARN  omarchy_m_test_sleep: $root_nondev/home/clempe/.local/share/lab/engine/0.2.16/omarchy-m-test/omarchy_m_test/sleep.py ignores HandleLidSwitchExternalPower/OnExternalPower"

root_nosleeppy=$tmp/root-nosleeppy
make_root "$root_nosleeppy"
rm -rf "$root_nosleeppy/home"
expect_rc "missing sleep.py warns instead of PASS" 0 \
  env HOME="$host_fake_home" BUSCTL_CMD="$tmp/busctl-bat-suspend" INHIBIT_CMD="$tmp/inhibit-ok" \
  bash "$checker" --root "$root_nosleeppy" --skip-journal
expect_stdout_contains "missing sleep.py prints WARN" "WARN  omarchy_m_test_sleep: omarchy-m-test sleep.py not found"

# 16. Newest lab/engine version wins over stale unpatched older engine directory (F11)
mkdir -p "$root_nondev/home/clempe/.local/share/lab/engine/0.2.17/omarchy-m-test/omarchy_m_test"
printf 'LOGIND_PROPERTIES = ("Docked", "HandleLidSwitch", "HandleLidSwitchDocked", "HandleLidSwitchExternalPower", "OnExternalPower")\n' \
  >"$root_nondev/home/clempe/.local/share/lab/engine/0.2.17/omarchy-m-test/omarchy_m_test/sleep.py"
expect_rc "newest patched lab/engine 0.2.17 supersedes stale unpatched 0.2.16" 0 \
  env HOME="$host_fake_home" BUSCTL_CMD="$tmp/busctl-bat-suspend" INHIBIT_CMD="$tmp/inhibit-ok" \
  bash "$checker" --root "$root_nondev" --skip-journal
expect_stdout_contains "checks newest 0.2.17 engine and passes" "PASS  omarchy_m_test_sleep: $root_nondev/home/clempe/.local/share/lab/engine/0.2.17/omarchy-m-test/omarchy_m_test/sleep.py checks HandleLidSwitchExternalPower and OnExternalPower"

# 17. Live JOURNALCTL_CMD path uses explicit OR filters (never -k combined with -t) and includes systemd-sleep (F10)
make_stub "$tmp/journalctl-live" '
has_k=0; has_t=0; has_kernel=0; has_logind=0; has_sleep=0; has_lab=0; has_plus=0
for arg in "$@"; do
  case "$arg" in
    -k) has_k=1 ;;
    -t) has_t=1 ;;
    _TRANSPORT=kernel) has_kernel=1 ;;
    SYSLOG_IDENTIFIER=systemd-logind) has_logind=1 ;;
    SYSLOG_IDENTIFIER=systemd-sleep) has_sleep=1 ;;
    SYSLOG_IDENTIFIER=lab-agent) has_lab=1 ;;
    +) has_plus=1 ;;
  esac
done
if [ "$has_k" = 1 ] && [ "$has_t" = 1 ]; then
  echo "-- No entries --"
  exit 0
fi
if [ "$has_kernel" = 1 ] && [ "$has_logind" = 1 ] && [ "$has_sleep" = 1 ] && [ "$has_lab" = 1 ] && [ "$has_plus" = 1 ]; then
  cat <<'\''EOF'\''
Dec 10 20:30:23 lab-m5-pro systemd-logind[1262]: Lid closed.
Dec 10 20:30:23 lab-m5-pro systemd-logind[1262]: Suspending...
Dec 10 20:30:27 lab-m5-pro kernel: PM: suspend entry (s2idle)
Dec 11 06:37:19 lab-m5-pro systemd-logind[1262]: Lid opened.
Dec 11 06:37:19 lab-m5-pro kernel: PM: suspend exit
EOF
  exit 0
fi
exit 1
'
expect_rc "live JOURNALCTL_CMD uses OR filter and passes --require-suspend-seen" 0 \
  env BUSCTL_CMD="$tmp/busctl-bat-suspend" INHIBIT_CMD="$tmp/inhibit-ok" JOURNALCTL_CMD="$tmp/journalctl-live" \
  bash "$checker" --root "$root_ac" --sleep-py "$tmp/patched-sleep.py" --require-suspend-seen
expect_stdout_contains "live journalctl sees suspend entry" "PASS  journal_lid_suspend: source=journalctl -b lid_closed=1 lid_opened=1 logind_susp=1 suspend_entry=1(s2idle) suspend_exit=1 suspend_fail=0"

make_stub "$tmp/journalctl-no-entries" 'echo "-- No entries --"'
expect_rc "journalctl returning only -- No entries -- warns instead of passing" 0 \
  env BUSCTL_CMD="$tmp/busctl-bat-suspend" INHIBIT_CMD="$tmp/inhibit-ok" JOURNALCTL_CMD="$tmp/journalctl-no-entries" \
  bash "$checker" --root "$root_ac" --sleep-py "$tmp/patched-sleep.py"
expect_stdout_contains "-- No entries -- treated as unreadable journal" "WARN  journal_lid_suspend: could not read boot journal"

# 18. User-only journal without systemd-logind entries warns instead of PASS (F8)
cat >"$tmp/journal-user-only" <<'EOF'
Dec 10 20:16:01 lab-m5-pro omarchy-shell[1880]: user session started
EOF
expect_rc "user-only journal without systemd-logind entries warns" 0 \
  env BUSCTL_CMD="$tmp/busctl-bat-suspend" INHIBIT_CMD="$tmp/inhibit-ok" \
  bash "$checker" --root "$root_ac" --journal "$tmp/journal-user-only" --sleep-py "$tmp/patched-sleep.py"
expect_stdout_contains "warns system journal not readable" "WARN  journal_lid_suspend:"

# 17. CLI error handling (exit 2)
expect_rc "unreadable --journal exits 2" 2 bash "$checker" --journal "$tmp/missing"
expect_stderr_contains "unreadable journal error" "journal file unreadable"
expect_rc "unreadable --sleep-py exits 2" 2 bash "$checker" --sleep-py "$tmp/missing"
expect_stderr_contains "unreadable sleep-py error" "sleep.py file unreadable"
expect_rc "unknown flag exits 2" 2 bash "$checker" --bogus

# 18. Patch sanity checks
if [[ -s $patch ]]; then
  pass "patch file exists and is non-empty"
else
  fail "patch file missing ($patch)"
fi
for needle in \
  "diff --git a/cli/omarchy_m_test/sleep.py b/cli/omarchy_m_test/sleep.py" \
  "HandleLidSwitchExternalPower" \
  "OnExternalPower" \
  "SUSPEND_UNPLUG_WARNING" \
  "UNPLUG_POWER_SCRIPT" \
  "lid.ended = t" \
  "diff --git a/cli/tests/test_sleep.py b/cli/tests/test_sleep.py" \
  "diff --git a/cli/tests/live_mac.py b/cli/tests/live_mac.py"; do
  if grep -qF -- "$needle" "$patch"; then
    pass "patch contains '$needle'"
  else
    fail "patch missing '$needle'"
  fi
done

echo "---"
echo "$n checks run, $fails failed"
exit $((fails > 0))
