#!/bin/bash
# Read-only lid-close suspend readiness and diagnostics audit for Omarchy on
# Apple Silicon Macs (M5 Pro J714s and M4 Max J616c; OMS-87, JOURNEY-M5 M5.17).
#
# Checks:
#   1. SW_LID input device (Apple SMC power/lid events) in /proc/bus/input/devices
#   2. systemd-logind lid policy (Docked, HandleLidSwitch, HandleLidSwitchDocked,
#      HandleLidSwitchExternalPower, OnExternalPower, InhibitDelayMaxUSec) and
#      effective lid-close action right now (flagging Omarchy 4.6.1+'s
#      30-lid-external-power.conf HandleLidSwitchExternalPower=ignore when on AC)
#   3. logind drop-ins and Hyprland Apple SMC lid switch bindings
#   4. Active kernel sleep mode (/sys/power/mem_sleep)
#   5. Active systemd-inhibit blockers on handle-lid-switch / sleep
#   6. Installed omarchy-m-test sleep.py awareness of HandleLidSwitchExternalPower
#   7. Recent boot journal lid-close -> suspend/resume events (unless --skip-journal)
#
# Usage:
#   bash tools/lid-suspend-check.sh [--root DIR] [--journal PATH] [--skip-journal] \
#     [--sleep-py PATH] [--require-battery-ready] [--require-suspend-seen]
#
# Exit codes:
#   0  all checks passed (warnings allowed)
#   1  one or more checks failed
#   2  usage error or unreadable explicit input file
set -euo pipefail

root=${ROOT_DIR:-/}
journal_file=${JOURNAL_FILE:-}
journal_explicit=0
if [[ -n $journal_file ]]; then journal_explicit=1; fi
skip_journal=0
sleep_py=${SLEEP_PY:-}
sleep_py_explicit=0
if [[ -n $sleep_py ]]; then sleep_py_explicit=1; fi
require_battery_ready=0
require_suspend_seen=0

busctl_cmd=${BUSCTL_CMD:-busctl}
inhibit_cmd=${INHIBIT_CMD:-systemd-inhibit}
journalctl_cmd=${JOURNALCTL_CMD:-journalctl}
input_devices_file=${INPUT_DEVICES_FILE:-}
mem_sleep_file=${MEM_SLEEP_FILE:-}

usage() {
  cat >&2 <<'EOF'
usage: lid-suspend-check.sh [--root DIR] [--journal PATH] [--skip-journal] [--sleep-py PATH] [--require-battery-ready] [--require-suspend-seen]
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
    --journal)
      (($# >= 2)) || usage
      journal_file=$2
      journal_explicit=1
      shift
      ;;
    --skip-journal) skip_journal=1 ;;
    --sleep-py)
      (($# >= 2)) || usage
      sleep_py=$2
      sleep_py_explicit=1
      shift
      ;;
    --require-battery-ready) require_battery_ready=1 ;;
    --require-suspend-seen) require_suspend_seen=1 ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
  shift
done

root=${root%/}
[[ -n $root ]] || root=""

if ((journal_explicit)); then
  if [[ ! -f $journal_file || ! -r $journal_file ]]; then
    echo "lid-suspend-check: journal file unreadable ($journal_file)" >&2
    exit 2
  fi
fi

if ((sleep_py_explicit)); then
  if [[ ! -f $sleep_py || ! -r $sleep_py ]]; then
    echo "lid-suspend-check: sleep.py file unreadable ($sleep_py)" >&2
    exit 2
  fi
fi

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

# 1. SW_LID input device
if [[ -z $input_devices_file ]]; then
  input_devices_file="$root/proc/bus/input/devices"
fi

if [[ -r $input_devices_file ]]; then
  lid_dev=$(awk '
    BEGIN { RS = "\n\n"; found = "" }
    {
      name = ""; sw = ""; handlers = ""
      n = split($0, lines, "\n")
      for (i = 1; i <= n; i++) {
        if (lines[i] ~ /^N: Name="/) {
          name = lines[i]
          sub(/^N: Name="/, "", name)
          sub(/"$/, "", name)
        } else if (lines[i] ~ /^H: Handlers=/) {
          handlers = lines[i]
          sub(/^H: Handlers=/, "", handlers)
          gsub(/[[:space:]]+$/, "", handlers)
        } else if (lines[i] ~ /^B: SW=/) {
          sw = lines[i]
          sub(/^B: SW=/, "", sw)
          gsub(/[[:space:]]+$/, "", sw)
        }
      }
      if (sw != "") {
        # SW_LID is bit 0 in the last (least-significant) hex word of B: SW=
        m = split(sw, words, /[[:space:]]+/)
        last = words[m]
        ch = tolower(substr(last, length(last), 1))
        if (ch ~ /[13579bdf]/) {
          entry = name " (" handlers ")"
          if (name ~ /Apple SMC/ || found == "") found = entry
        }
      }
    }
    END { print found }
  ' "$input_devices_file")
  if [[ -n $lid_dev ]]; then
    pass_check "lid_input_device" "$lid_dev advertises SW_LID"
  else
    fail_check "lid_input_device" "no SW_LID input device found in $input_devices_file"
  fi
else
  warn_check "lid_input_device" "cannot read $input_devices_file"
fi

# 2. systemd-logind lid policy
docked=""
handle_lid=""
handle_docked=""
handle_ext=""
on_ext_power=""
inhibit_delay_us=""

if command -v "$busctl_cmd" >/dev/null 2>&1; then
  logind_out=$("$busctl_cmd" get-property org.freedesktop.login1 /org/freedesktop/login1 \
    org.freedesktop.login1.Manager \
    Docked HandleLidSwitch HandleLidSwitchDocked HandleLidSwitchExternalPower OnExternalPower InhibitDelayMaxUSec 2>/dev/null || true)
  mapfile -t logind_lines <<<"$logind_out"
  if ((${#logind_lines[@]} >= 6)) && [[ -n ${logind_lines[0]} ]]; then
    strip_busctl() {
      local v=${1#* }
      v=${v#\"}
      v=${v%\"}
      printf '%s' "$v"
    }
    docked=$(strip_busctl "${logind_lines[0]}")
    handle_lid=$(strip_busctl "${logind_lines[1]}")
    handle_docked=$(strip_busctl "${logind_lines[2]}")
    handle_ext=$(strip_busctl "${logind_lines[3]}")
    on_ext_power=$(strip_busctl "${logind_lines[4]}")
    inhibit_delay_us=$(strip_busctl "${logind_lines[5]}")
  fi
fi

if [[ -n $handle_lid ]]; then
  delay_s="?"
  if [[ $inhibit_delay_us =~ ^[0-9]+$ ]]; then
    delay_s=$((inhibit_delay_us / 1000000))s
  fi
  summary="Docked=$docked HandleLidSwitch=$handle_lid HandleLidSwitchDocked=$handle_docked HandleLidSwitchExternalPower=${handle_ext:-unset} OnExternalPower=$on_ext_power InhibitDelayMax=$delay_s"

  if [[ $docked == "true" ]]; then
    effective="docked -> $handle_docked"
  elif [[ $on_ext_power == "true" && -n $handle_ext ]]; then
    effective="external-power -> $handle_ext"
  elif [[ $on_ext_power == "true" ]]; then
    effective="external-power (unset) -> $handle_lid"
  else
    effective="battery -> $handle_lid"
  fi

  if [[ $handle_lid == "ignore" || $handle_lid == "lock" ]]; then
    fail_check "logind_lid_policy" "$summary (battery lid close will not suspend; effective now: $effective)"
  elif [[ $docked != "true" && $on_ext_power == "true" && ( $handle_ext == "ignore" || $handle_ext == "lock" ) ]]; then
    msg="$summary (effective now: $effective; Omarchy keeps a closed lid awake on AC power — unplug the charger before running sleep.lid-suspend)"
    if ((require_battery_ready)); then
      fail_check "logind_lid_policy" "$msg"
    else
      warn_check "logind_lid_policy" "$msg"
    fi
  else
    pass_check "logind_lid_policy" "$summary (effective now: $effective)"
  fi
else
  if ((require_battery_ready)); then
    fail_check "logind_lid_policy" "could not query org.freedesktop.login1.Manager via $busctl_cmd (--require-battery-ready)"
  else
    warn_check "logind_lid_policy" "could not query org.freedesktop.login1.Manager via $busctl_cmd"
  fi
fi

# 3. logind drop-ins and Hyprland SMC lid binding
ext_dropin="$root/etc/systemd/logind.conf.d/30-lid-external-power.conf"
hypr_utils="$root/usr/share/omarchy/default/hypr/bindings/utilities.lua"
dropin_note="30-lid-external-power.conf absent"
if [[ -r $ext_dropin ]]; then
  ext_line=$(grep -E '^[[:space:]]*HandleLidSwitchExternalPower=' "$ext_dropin" | tail -n 1 || true)
  dropin_note="30-lid-external-power.conf present (${ext_line:-no HandleLidSwitchExternalPower line})"
fi
if [[ -r $hypr_utils ]]; then
  if grep -qF 'switch:on:Apple SMC power/lid events' "$hypr_utils" && grep -qF 'omarchy-system-lid-close' "$hypr_utils"; then
    pass_check "lid_config" "$dropin_note; Hyprland binds Apple SMC lid switch to omarchy-system-lid-close"
  else
    fail_check "lid_config" "$dropin_note; $hypr_utils missing Apple SMC power/lid events binding"
  fi
else
  warn_check "lid_config" "$dropin_note; $hypr_utils not found"
fi

# 4. Kernel sleep mode
if [[ -z $mem_sleep_file ]]; then
  mem_sleep_file="$root/sys/power/mem_sleep"
fi
if [[ -r $mem_sleep_file ]]; then
  mem_sleep=$(tr -d '\n' <"$mem_sleep_file")
  if [[ $mem_sleep == *"[s2idle]"* || $mem_sleep == *"[deep]"* ]]; then
    pass_check "mem_sleep" "$mem_sleep"
  else
    warn_check "mem_sleep" "unexpected /sys/power/mem_sleep value: $mem_sleep"
  fi
else
  warn_check "mem_sleep" "cannot read $mem_sleep_file"
fi

# 5. Active systemd-inhibit blockers on sleep / handle-lid-switch
if command -v "$inhibit_cmd" >/dev/null 2>&1; then
  if inhibit_out=$("$inhibit_cmd" --list --no-legend --no-pager 2>/dev/null); then
    inhibit_summary=$(awk '
      BEGIN { blocks = ""; delays = ""; lab_agent = 0 }
      NF >= 6 {
        mode = $NF
        # Columns: WHO UID USER PID COMM WHAT WHY... MODE
        # Anchor WHAT using the numeric UID (i-4) and PID (i-2) columns so WHO/COMM tokens
        # named "sleep" or "idle" are never mistaken for WHAT.
        what = ""
        w_idx = 0
        for (i = 6; i <= NF - 1; i++) {
          if ($(i - 4) ~ /^[0-9]+$/ && $(i - 2) ~ /^[0-9]+$/ &&
              $i ~ /^(shutdown|sleep|idle|handle-power-key|handle-suspend-key|handle-hibernate-key|handle-lid-switch)(:(shutdown|sleep|idle|handle-power-key|handle-suspend-key|handle-hibernate-key|handle-lid-switch))*$/) {
            what = $i
            w_idx = i
            break
          }
        }
        if (w_idx == 0) next
        who = $1
        for (j = 2; j <= w_idx - 5; j++) who = who " " $j
        if ($0 ~ /lab-agent/) lab_agent = 1
        if (what ~ /(^|:)(sleep|handle-lid-switch)(:|$)/) {
          item = who "(" what ":" mode ")"
          if (mode == "block") {
            blocks = (blocks == "" ? item : blocks ", " item)
          } else if (mode == "delay") {
            delays = (delays == "" ? item : delays ", " item)
          }
        }
      }
      END {
        printf "blocks=%s\ndelays=%s\nlab_agent=%d\n", blocks, delays, lab_agent
      }
    ' <<<"$inhibit_out")
    blocks=$(sed -n 's/^blocks=//p' <<<"$inhibit_summary")
    delays=$(sed -n 's/^delays=//p' <<<"$inhibit_summary")
    lab_agent_inhibit=$(sed -n 's/^lab_agent=//p' <<<"$inhibit_summary")

    if [[ -n $blocks ]]; then
      fail_check "sleep_inhibitors" "blocking lid/sleep inhibitor active: $blocks"
    else
      extra=""
      if [[ $lab_agent_inhibit == "1" ]]; then
        extra=" (note: lab-agent sleep delay inhibitor can add ~4 s while reporting pre-sleep)"
      fi
      pass_check "sleep_inhibitors" "no sleep/lid block inhibitors; delay inhibitors: ${delays:-none}$extra"
    fi
  else
    warn_check "sleep_inhibitors" "could not query $inhibit_cmd"
  fi
else
  warn_check "sleep_inhibitors" "$inhibit_cmd not found"
fi

# 6. Installed omarchy-m-test sleep.py awareness
sleep_py_candidates=()
add_sleep_py_cand() {
  local cand=$1 prev
  [[ -r $cand ]] || return 0
  for prev in "${sleep_py_candidates[@]}"; do
    [[ $prev == "$cand" ]] && return 0
  done
  sleep_py_candidates+=("$cand")
}

add_home_sleep_py() {
  local home_dir=$1 newest=""
  local engines=()
  add_sleep_py_cand "$home_dir/.local/share/omarchy-m-test/omarchy_m_test/sleep.py"
  shopt -s nullglob
  engines=("$home_dir"/.local/share/lab/engine/*/omarchy-m-test/omarchy_m_test/sleep.py)
  shopt -u nullglob
  if ((${#engines[@]} > 0)); then
    newest=$(printf '%s\n' "${engines[@]}" | sort -V | tail -n 1)
    add_sleep_py_cand "$newest"
  fi
}

if ((sleep_py_explicit)); then
  sleep_py_candidates=("$sleep_py")
else
  if [[ -z $root && -n ${HOME:-} ]]; then
    add_home_sleep_py "$HOME"
  fi
  shopt -s nullglob
  for home_dir in "$root"/home/*; do
    [[ -d $home_dir ]] && add_home_sleep_py "$home_dir"
  done
  shopt -u nullglob
fi

if ((${#sleep_py_candidates[@]} > 0)); then
  unpatched=()
  patched=()
  for cand in "${sleep_py_candidates[@]}"; do
    has_ext_prop=0
    has_on_ext=0
    grep -qF 'HandleLidSwitchExternalPower' "$cand" && has_ext_prop=1
    grep -qF 'OnExternalPower' "$cand" && has_on_ext=1
    if ((has_ext_prop && has_on_ext)); then
      patched+=("$cand")
    else
      unpatched+=("$cand")
    fi
  done
  if ((${#unpatched[@]} > 0)); then
    warn_check "omarchy_m_test_sleep" "${unpatched[*]} ignores HandleLidSwitchExternalPower/OnExternalPower (apply patches/omarchy-m-test-sleep-external-power.patch or unplug AC before sleep.lid-suspend)"
  else
    pass_check "omarchy_m_test_sleep" "${patched[*]} checks HandleLidSwitchExternalPower and OnExternalPower"
  fi
else
  warn_check "omarchy_m_test_sleep" "omarchy-m-test sleep.py not found (pass --sleep-py PATH if installed elsewhere)"
fi

# 7. Journal lid-close -> suspend/resume history
if ((! skip_journal)); then
  journal_text=""
  journal_src=""
  if ((journal_explicit)); then
    journal_src=$journal_file
  elif command -v "$journalctl_cmd" >/dev/null 2>&1 &&
       journal_text=$("$journalctl_cmd" -b --no-pager \
         _TRANSPORT=kernel + \
         SYSLOG_IDENTIFIER=systemd-logind + \
         SYSLOG_IDENTIFIER=systemd-sleep + \
         SYSLOG_IDENTIFIER=lab-agent 2>/dev/null) &&
       [[ -n $(grep -v '^-- No entries --$' <<<"$journal_text" || true) ]]; then
    journal_src="journalctl -b"
  fi

  if [[ -n $journal_src ]]; then
    j_awk='
      BEGIN {
        logind_lines = 0; lid_closed = 0; lid_opened = 0; logind_susp = 0
        susp_entry = 0; susp_exit = 0; susp_fail = 0
        lab_timeout = 0; modes = ""
      }
      /systemd-logind\[[0-9]+\]:/ { logind_lines++ }
      /systemd-logind\[[0-9]+\]: Lid closed\./ { lid_closed++; next }
      /systemd-logind\[[0-9]+\]: Lid opened\./ { lid_opened++; next }
      /systemd-logind\[[0-9]+\]: (Suspending\.\.\.|The system will suspend now!)/ { logind_susp++; next }
      /kernel: PM: suspend entry \(/ {
        susp_entry++
        m = $0
        sub(/.*PM: suspend entry \(/, "", m)
        sub(/\).*/, "", m)
        if (m != "" && index("," modes ",", "," m ",") == 0) {
          modes = (modes == "" ? m : modes "," m)
        }
        next
      }
      /kernel: PM: suspend exit/ { susp_exit++; next }
      /kernel: PM: Some devices failed to suspend/ || /: Failed to put system to sleep/ { susp_fail++; next }
      /lab-agent\[[0-9]+\]:.*could not tell labd before sleeping/ { lab_timeout++; next }
      END {
        printf "logind_lines=%d\nlid_closed=%d\nlid_opened=%d\nlogind_susp=%d\nsusp_entry=%d\nsusp_exit=%d\nsusp_fail=%d\nlab_timeout=%d\nmodes=%s\n", \
          logind_lines, lid_closed, lid_opened, logind_susp, susp_entry, susp_exit, susp_fail, lab_timeout, modes
      }
    '
    if ((journal_explicit)); then
      j_stats=$(awk "$j_awk" "$journal_file")
    else
      j_stats=$(awk "$j_awk" <<<"$journal_text")
    fi
    logind_lines=$(sed -n 's/^logind_lines=//p' <<<"$j_stats")
    lid_closed=$(sed -n 's/^lid_closed=//p' <<<"$j_stats")
    lid_opened=$(sed -n 's/^lid_opened=//p' <<<"$j_stats")
    logind_susp=$(sed -n 's/^logind_susp=//p' <<<"$j_stats")
    susp_entry=$(sed -n 's/^susp_entry=//p' <<<"$j_stats")
    susp_exit=$(sed -n 's/^susp_exit=//p' <<<"$j_stats")
    susp_fail=$(sed -n 's/^susp_fail=//p' <<<"$j_stats")
    lab_timeout=$(sed -n 's/^lab_timeout=//p' <<<"$j_stats")
    modes=$(sed -n 's/^modes=//p' <<<"$j_stats")

    j_summary="source=$journal_src lid_closed=$lid_closed lid_opened=$lid_opened logind_susp=$logind_susp suspend_entry=$susp_entry(${modes:-none}) suspend_exit=$susp_exit suspend_fail=$susp_fail"
    if ((lab_timeout > 0)); then
      j_summary="$j_summary lab_agent_presleep_timeout=$lab_timeout"
    fi

    if ((susp_fail > 0)); then
      fail_check "journal_lid_suspend" "$j_summary (device/system suspend failure logged)"
    elif ((susp_entry == 0 && require_suspend_seen)); then
      fail_check "journal_lid_suspend" "$j_summary (no suspend entry seen; --require-suspend-seen)"
    elif ((logind_lines == 0 && susp_entry == 0)); then
      warn_check "journal_lid_suspend" "$j_summary (no systemd-logind entries seen — system journal may not be readable; needs wheel/adm/systemd-journal)"
    elif ((lid_closed > 0 && susp_entry == 0)); then
      warn_check "journal_lid_suspend" "$j_summary (lid closed without suspend — check external power or docked clamshell)"
    else
      pass_check "journal_lid_suspend" "$j_summary"
    fi
  else
    if ((require_suspend_seen)); then
      fail_check "journal_lid_suspend" "could not read boot journal (--require-suspend-seen)"
    else
      warn_check "journal_lid_suspend" "could not read boot journal (pass --journal PATH or run with journal access)"
    fi
  fi
fi

echo "---"
if ((fails > 0)); then
  printf 'RESULT: FAIL (%d fail, %d warn)\n' "$fails" "$warns"
  exit 1
fi
printf 'RESULT: PASS (0 fail, %d warn)\n' "$warns"
exit 0
