#!/bin/bash
# Host unit tests for tools/battery-power-profile-check.sh and
# patches/omarchy-battery-power-profile.patch (OMS-61).
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CHECK="$REPO_ROOT/tools/battery-power-profile-check.sh"
PATCH="$REPO_ROOT/patches/omarchy-battery-power-profile.patch"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0

run_case() {
  local name=$1 want_rc=$2
  shift 2
  local out err rc
  out="$TMP/stdout"
  err="$TMP/stderr"
  set +e
  "$@" >"$out" 2>"$err"
  rc=$?
  set -e
  if [[ $rc -ne $want_rc ]]; then
    echo "FAIL [$name]: expected rc=$want_rc, got rc=$rc" >&2
    echo "  stdout: $(cat "$out")" >&2
    echo "  stderr: $(cat "$err")" >&2
    fail=$((fail + 1))
    return 1
  fi
  pass=$((pass + 1))
}

assert_contains() {
  local name=$1 file=$2 needle=$3
  if ! grep -Fq -- "$needle" "$file"; then
    echo "FAIL [$name]: expected '$needle' in $file" >&2
    echo "  actual: $(cat "$file")" >&2
    fail=$((fail + 1))
    return 1
  fi
  pass=$((pass + 1))
}

assert_not_contains() {
  local name=$1 file=$2 needle=$3
  if grep -Fq -- "$needle" "$file"; then
    echo "FAIL [$name]: did not expect '$needle' in $file" >&2
    echo "  actual: $(cat "$file")" >&2
    fail=$((fail + 1))
    return 1
  fi
  pass=$((pass + 1))
}

# Fixture builders.
make_power_supply() {
  local dir=$1 ac_online=$2 bat_status=$3 bat_power_uw=${4:-7400000} bat_scope=${5:-System}
  rm -rf "$dir"
  mkdir -p "$dir/macsmc-ac" "$dir/tps6598x-source-psy-1-08" "$dir/macsmc-battery"
  printf 'Mains\n' >"$dir/macsmc-ac/type"
  printf '%s\n' "$ac_online" >"$dir/macsmc-ac/online"
  printf 'USB\n' >"$dir/tps6598x-source-psy-1-08/type"
  printf '%s\n' "$ac_online" >"$dir/tps6598x-source-psy-1-08/online"
  printf 'Battery\n' >"$dir/macsmc-battery/type"
  printf '1\n' >"$dir/macsmc-battery/present"
  printf '%s\n' "$bat_scope" >"$dir/macsmc-battery/scope"
  printf '%s\n' "$bat_status" >"$dir/macsmc-battery/status"
  printf '87\n' >"$dir/macsmc-battery/capacity"
  printf '%s\n' "$bat_power_uw" >"$dir/macsmc-battery/power_now"
  printf '80\n' >"$dir/macsmc-battery/charge_control_end_threshold"
  # Decoy serial fields that must never be read or emitted.
  printf 'SECRET_BATTERY_SN_99999\n' >"$dir/macsmc-battery/serial_number"
  printf 'POWER_SUPPLY_SERIAL_NUMBER=SECRET_BATTERY_SN_99999\n' >"$dir/macsmc-battery/uevent"
}

make_cpufreq() {
  local dir=$1 gov0=$2 gov1=$3 gov9=$4 boost=${5:-1} extra_p10_gov=${6:-}
  rm -rf "$dir"
  mkdir -p "$dir/policy0" "$dir/policy1" "$dir/policy9"
  printf '%s\n' "$boost" >"$dir/boost"

  printf 'apple-cpufreq\n' >"$dir/policy0/scaling_driver"
  printf '%s\n' "$gov0" >"$dir/policy0/scaling_governor"
  printf '1260000\n' >"$dir/policy0/scaling_min_freq"
  printf '4512000\n' >"$dir/policy0/scaling_max_freq"
  printf '%s\n' "$( [[ $gov0 == performance ]] && echo 4512000 || echo 1260000 )" >"$dir/policy0/scaling_cur_freq"

  printf 'apple-cpufreq\n' >"$dir/policy1/scaling_driver"
  printf '%s\n' "$gov1" >"$dir/policy1/scaling_governor"
  printf '1020000\n' >"$dir/policy1/scaling_min_freq"
  printf '2592000\n' >"$dir/policy1/scaling_max_freq"
  printf '%s\n' "$( [[ $gov1 == performance ]] && echo 2592000 || echo 1020000 )" >"$dir/policy1/scaling_cur_freq"

  printf 'apple-cpufreq\n' >"$dir/policy9/scaling_driver"
  printf '%s\n' "$gov9" >"$dir/policy9/scaling_governor"
  printf '1260000\n' >"$dir/policy9/scaling_min_freq"
  printf '4512000\n' >"$dir/policy9/scaling_max_freq"
  printf '%s\n' "$( [[ $gov9 == performance ]] && echo 4512000 || echo 1260000 )" >"$dir/policy9/scaling_cur_freq"

  if [[ -n $extra_p10_gov ]]; then
    mkdir -p "$dir/policy10"
    printf 'apple-cpufreq\n' >"$dir/policy10/scaling_driver"
    printf '%s\n' "$extra_p10_gov" >"$dir/policy10/scaling_governor"
    printf '1260000\n' >"$dir/policy10/scaling_min_freq"
    printf '4512000\n' >"$dir/policy10/scaling_max_freq"
    printf '1260000\n' >"$dir/policy10/scaling_cur_freq"
  fi
}

make_ppd_list() {
  local file=$1 active=$2 plat_mode=$3
  local m_perf=" " m_bal=" " m_ps=" "
  case $active in
    performance) m_perf="*" ;;
    balanced) m_bal="*" ;;
    power-saver) m_ps="*" ;;
  esac
  if [[ $plat_mode == platform_profile ]]; then
    cat >"$file" <<EOF
$m_perf performance:
    CpuDriver:	cpufreq
    PlatformDriver:	platform_profile
    Degraded:   no

$m_bal balanced:
    CpuDriver:	cpufreq
    PlatformDriver:	platform_profile

$m_ps power-saver:
    CpuDriver:	cpufreq
    PlatformDriver:	platform_profile
EOF
  elif [[ $plat_mode == placeholder ]]; then
    cat >"$file" <<EOF
$m_perf performance:
    CpuDriver:	cpufreq
    Degraded:   no

$m_bal balanced:
    CpuDriver:	cpufreq
    PlatformDriver:	placeholder

$m_ps power-saver:
    CpuDriver:	cpufreq
    PlatformDriver:	placeholder
EOF
  else
    cat >"$file" <<EOF
$m_perf performance:
    CpuDriver:	cpufreq
    Degraded:   no

$m_bal balanced:
    CpuDriver:	cpufreq
    PlatformDriver:	platform_profile

$m_ps power-saver:
    CpuDriver:	cpufreq
    PlatformDriver:	platform_profile
EOF
  fi
}

make_state_ini() {
  local file=$1 profile=$2 ba=$3 plat_drv=$4
  cat >"$file" <<EOF
[State]
battery_aware=$ba
CpuDriver=cpufreq
PlatformDriver=$plat_drv
Profile=$profile

[Actions]
trickle_charge=true
EOF
}

make_omarchy_tree() {
  local dir=$1 with_fallback=$2
  rm -rf "$dir"
  mkdir -p "$dir/bin" "$dir/default/hypr" "$dir/shell/plugins/services/battery"
  cat >"$dir/bin/omarchy-powerprofiles-init" <<'EOF'
#!/bin/bash
exec omarchy-powerprofiles-set autodetect
EOF
  if [[ $with_fallback == 1 ]]; then
    cat >"$dir/bin/omarchy-powerprofiles-set" <<'EOF'
#!/bin/bash
on_battery=$(busctl get-property org.freedesktop.UPower /org/freedesktop/UPower org.freedesktop.UPower OnBattery 2>/dev/null || true)
case "$on_battery" in
  "b true") action=battery ;;
  "b false") action=ac ;;
  *) if omarchy-battery-present && ! omarchy-power-present; then action=battery; else action=ac; fi ;;
esac
EOF
  else
    cat >"$dir/bin/omarchy-powerprofiles-set" <<'EOF'
#!/bin/bash
if [[ $(busctl get-property org.freedesktop.UPower /org/freedesktop/UPower org.freedesktop.UPower OnBattery 2>/dev/null) == "b true" ]]; then
  action=battery
else
  action=ac
fi
EOF
  fi
  cat >"$dir/default/hypr/autostart.lua" <<'EOF'
hl.on("hyprland.start", function()
  hl.exec_cmd("omarchy-powerprofiles-init")
end)
EOF
  cat >"$dir/shell/plugins/services/battery/Service.qml" <<'EOF'
Connections {
  target: UPower
  function onOnBatteryChanged() {
    root.applyPowerProfile()
  }
}
EOF
}

TMPFILES_OK="$TMP/omarchy-power-profiles.conf"
cat >"$TMPFILES_OK" <<'EOF'
d /var/lib/power-profiles-daemon 0755 root root -
f /var/lib/power-profiles-daemon/state.ini 0644 root root - [State]\nbattery_aware=false\n
EOF

UDEV_EMPTY="$TMP/udev-empty"
mkdir -p "$UDEV_EMPTY"

BA_FALSE="$TMP/ba-false"
echo "Dynamic changes from charger and battery events: False" >"$BA_FALSE"
BA_TRUE="$TMP/ba-true"
echo "Dynamic changes from charger and battery events: True" >"$BA_TRUE"

UPOWER_TRUE="$TMP/upower-true"
echo "b true" >"$UPOWER_TRUE"
UPOWER_FALSE="$TMP/upower-false"
echo "b false" >"$UPOWER_FALSE"

# 1. Healthy battery fixture (3.1 + OMS-58 platform_profile + OMS-61 sysfs fallback + numeric policy sort + zero serial leakage).
make_power_supply "$TMP/ps1" 0 Discharging 7400000
make_cpufreq "$TMP/cpu1" schedutil schedutil schedutil 1 schedutil
make_ppd_list "$TMP/ppd1" balanced platform_profile
make_state_ini "$TMP/ini1" balanced false platform_profile
make_omarchy_tree "$TMP/omarchy1" 1
mkdir -p "$TMP/state1"

run_case "healthy battery 3.1 + OMS-61" 0 \
  bash "$CHECK" --require-platform-profile --require-sysfs-fallback \
    --power-supply-dir "$TMP/ps1" --cpufreq-dir "$TMP/cpu1" \
    --state-ini "$TMP/ini1" --ppd-output "$TMP/ppd1" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_TRUE" \
    --omarchy-state-dir "$TMP/state1" --omarchy-dir "$TMP/omarchy1" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "healthy battery PASS" "$TMP/stdout" "PASS:"
assert_contains "healthy battery on_battery=yes" "$TMP/stdout" "on_battery=yes ac_online=no upower_on_battery=true"
assert_contains "healthy battery power formatted" "$TMP/stdout" "power=7.40W charge_limit=80%"
assert_contains "healthy battery ba intentional note" "$TMP/stdout" "battery_aware=false (intentional via omarchy-settings; no-op on apple-cpufreq/apple-clpc)"
assert_contains "healthy battery numeric sort policy9 before policy10" "$TMP/stdout" "policy9(drv=apple-cpufreq,gov=schedutil,cur=1260000,range=1260000-4512000) policy10("
assert_contains "healthy battery default state" "$TMP/stdout" "ac=default(performance) battery=default(balanced)"
assert_contains "healthy battery sysfs_fallback=present" "$TMP/stdout" "sysfs_fallback=present"
assert_not_contains "zero battery serial leak stdout" "$TMP/stdout" "SECRET_BATTERY_SN_99999"
assert_not_contains "zero battery serial leak stderr" "$TMP/stderr" "SECRET_BATTERY_SN_99999"

# 2. Healthy AC fixture (performance on AC, battery saved as balanced).
make_power_supply "$TMP/ps2" 1 Full 0
make_cpufreq "$TMP/cpu2" performance performance performance 1
make_ppd_list "$TMP/ppd2" performance platform_profile
make_state_ini "$TMP/ini2" performance false platform_profile
mkdir -p "$TMP/state2"
printf 'balanced\n' >"$TMP/state2/battery"

run_case "healthy AC performance with battery=balanced" 0 \
  bash "$CHECK" --require-platform-profile --require-sysfs-fallback \
    --power-supply-dir "$TMP/ps2" --cpufreq-dir "$TMP/cpu2" \
    --state-ini "$TMP/ini2" --ppd-output "$TMP/ppd2" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_FALSE" \
    --omarchy-state-dir "$TMP/state2" --omarchy-dir "$TMP/omarchy1" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "healthy AC PASS" "$TMP/stdout" "PASS:"
assert_contains "healthy AC saved battery" "$TMP/stdout" "battery=balanced"

# 3. Healthy power-saver on battery fixture.
make_cpufreq "$TMP/cpu3" schedutil schedutil schedutil 0
make_ppd_list "$TMP/ppd3" power-saver placeholder
make_state_ini "$TMP/ini3" power-saver false placeholder
mkdir -p "$TMP/state3"
printf 'power-saver\n' >"$TMP/state3/battery"

run_case "healthy battery power-saver on 2.3 placeholder" 0 \
  bash "$CHECK" \
    --power-supply-dir "$TMP/ps1" --cpufreq-dir "$TMP/cpu3" \
    --state-ini "$TMP/ini3" --ppd-output "$TMP/ppd3" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_TRUE" \
    --omarchy-state-dir "$TMP/state3" --omarchy-dir "$TMP/omarchy1" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "healthy power-saver boost=0" "$TMP/stdout" "perf_gov=0 boost=0"

# 4. Bug replay: battery pinned in performance (16.0 W baseline) -> exit 1.
make_power_supply "$TMP/ps_bug" 0 Discharging 16000000
make_cpufreq "$TMP/cpu_bug" performance performance performance 1
make_ppd_list "$TMP/ppd_bug" performance placeholder
make_state_ini "$TMP/ini_bug" performance false placeholder
make_omarchy_tree "$TMP/omarchy_unpatched" 0
mkdir -p "$TMP/state_bug"
printf 'performance\n' >"$TMP/state_bug/battery"

run_case "bug baseline: battery pinned to performance" 1 \
  bash "$CHECK" \
    --power-supply-dir "$TMP/ps_bug" --cpufreq-dir "$TMP/cpu_bug" \
    --state-ini "$TMP/ini_bug" --ppd-output "$TMP/ppd_bug" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_TRUE" \
    --omarchy-state-dir "$TMP/state_bug" --omarchy-dir "$TMP/omarchy_unpatched" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "bug baseline power=16.00W" "$TMP/stdout" "power=16.00W"
assert_contains "bug baseline active profile fail" "$TMP/stderr" "active profile is 'performance' while running on battery"
assert_contains "bug baseline governor pin fail" "$TMP/stderr" "governor pinned to 'performance' on battery (3/3 policies: policy0,policy1,policy9)"
assert_contains "bug baseline saved battery fail" "$TMP/stderr" "saved Omarchy battery power profile is 'performance'"

# Even with --allow-battery-performance, active performance on battery STILL fails.
run_case "bug baseline on battery still fails with --allow-battery-performance" 1 \
  bash "$CHECK" --allow-battery-performance \
    --power-supply-dir "$TMP/ps_bug" --cpufreq-dir "$TMP/cpu_bug" \
    --state-ini "$TMP/ini_bug" --ppd-output "$TMP/ppd_bug" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_TRUE" \
    --omarchy-state-dir "$TMP/state_bug" --omarchy-dir "$TMP/omarchy_unpatched" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "still fails active on battery" "$TMP/stderr" "governor pinned to 'performance' on battery"
assert_not_contains "waived saved battery msg" "$TMP/stderr" "saved Omarchy battery power profile is 'performance'"

# 5. Live-AC trap replay: AC online, but saved battery=performance -> exit 1; waived by --allow-battery-performance.
run_case "AC online with saved battery=performance fails by default" 1 \
  bash "$CHECK" \
    --power-supply-dir "$TMP/ps2" --cpufreq-dir "$TMP/cpu_bug" \
    --state-ini "$TMP/ini_bug" --ppd-output "$TMP/ppd_bug" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_FALSE" \
    --omarchy-state-dir "$TMP/state_bug" --omarchy-dir "$TMP/omarchy_unpatched" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "AC trap flags saved battery=performance" "$TMP/stderr" "saved Omarchy battery power profile is 'performance'"

run_case "AC online with saved battery=performance passes with --allow-battery-performance" 0 \
  bash "$CHECK" --allow-battery-performance \
    --power-supply-dir "$TMP/ps2" --cpufreq-dir "$TMP/cpu_bug" \
    --state-ini "$TMP/ini_bug" --ppd-output "$TMP/ppd_bug" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_FALSE" \
    --omarchy-state-dir "$TMP/state_bug" --omarchy-dir "$TMP/omarchy_unpatched" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"

# 6. Partial governor pin on battery (active=balanced, policy9 stuck on performance).
make_cpufreq "$TMP/cpu_partial" schedutil schedutil performance 1
run_case "partial governor pin on battery" 1 \
  bash "$CHECK" \
    --power-supply-dir "$TMP/ps1" --cpufreq-dir "$TMP/cpu_partial" \
    --state-ini "$TMP/ini1" --ppd-output "$TMP/ppd1" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_TRUE" \
    --omarchy-state-dir "$TMP/state1" --omarchy-dir "$TMP/omarchy1" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "partial pin flags battery governor" "$TMP/stderr" "1/3 policies: policy9"
assert_contains "partial pin flags apple-cpufreq mismatch" "$TMP/stderr" "apple-cpufreq policies still on 'performance' governor despite active profile 'balanced'"

# 7. Governor/profile mismatch on AC (active=balanced, policy0 stuck on performance).
make_cpufreq "$TMP/cpu_ac_mismatch" performance schedutil schedutil 1
run_case "governor mismatch on AC balanced" 1 \
  bash "$CHECK" \
    --power-supply-dir "$TMP/ps2" --cpufreq-dir "$TMP/cpu_ac_mismatch" \
    --state-ini "$TMP/ini1" --ppd-output "$TMP/ppd1" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_FALSE" \
    --omarchy-state-dir "$TMP/state1" --omarchy-dir "$TMP/omarchy1" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "AC mismatch msg" "$TMP/stderr" "despite active profile 'balanced' (policy0)"

# 8. UPower vs sysfs disagreements.
run_case "UPower false while sysfs on battery fails" 1 \
  bash "$CHECK" \
    --power-supply-dir "$TMP/ps1" --cpufreq-dir "$TMP/cpu1" \
    --state-ini "$TMP/ini1" --ppd-output "$TMP/ppd1" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_FALSE" \
    --omarchy-state-dir "$TMP/state1" --omarchy-dir "$TMP/omarchy1" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "UPower false disagreement" "$TMP/stderr" "UPower reports OnBattery=false while sysfs shows battery present"

run_case "UPower true while sysfs on AC fails" 1 \
  bash "$CHECK" \
    --power-supply-dir "$TMP/ps2" --cpufreq-dir "$TMP/cpu2" \
    --state-ini "$TMP/ini2" --ppd-output "$TMP/ppd2" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_TRUE" \
    --omarchy-state-dir "$TMP/state2" --omarchy-dir "$TMP/omarchy1" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "UPower true disagreement" "$TMP/stderr" "UPower reports OnBattery=true while sysfs shows external power online"

# 9. UPower unavailable (--busctl-cmd none): sysfs still detects battery accurately.
run_case "UPower unavailable on healthy battery passes via sysfs" 0 \
  bash "$CHECK" \
    --power-supply-dir "$TMP/ps1" --cpufreq-dir "$TMP/cpu1" \
    --state-ini "$TMP/ini1" --ppd-output "$TMP/ppd1" \
    --ppd-battery-aware-output "$BA_TRUE" --busctl-cmd none \
    --omarchy-state-dir "$TMP/state1" --omarchy-dir "$TMP/omarchy1" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "UPower unavail still on_battery=yes" "$TMP/stdout" "on_battery=yes ac_online=no upower_on_battery=unavail"

run_case "UPower unavailable on bugged battery still fails via sysfs" 1 \
  bash "$CHECK" --allow-battery-performance \
    --power-supply-dir "$TMP/ps_bug" --cpufreq-dir "$TMP/cpu_bug" \
    --state-ini "$TMP/ini_bug" --ppd-output "$TMP/ppd_bug" \
    --ppd-battery-aware-output "$BA_FALSE" --busctl-cmd none \
    --omarchy-state-dir "$TMP/state_bug" --omarchy-dir "$TMP/omarchy1" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "UPower unavail catches pinned performance" "$TMP/stderr" "governor pinned to 'performance' on battery"

# 10. OMS-58 --require-platform-profile checks.
run_case "placeholder fails --require-platform-profile" 1 \
  bash "$CHECK" --require-platform-profile \
    --power-supply-dir "$TMP/ps1" --cpufreq-dir "$TMP/cpu3" \
    --state-ini "$TMP/ini3" --ppd-output "$TMP/ppd3" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_TRUE" \
    --omarchy-state-dir "$TMP/state3" --omarchy-dir "$TMP/omarchy1" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "placeholder error msg" "$TMP/stderr" "PlatformDriver: placeholder"

make_ppd_list "$TMP/ppd_partial" balanced partial
run_case "partial platform_profile fails --require-platform-profile" 1 \
  bash "$CHECK" --require-platform-profile \
    --power-supply-dir "$TMP/ps1" --cpufreq-dir "$TMP/cpu1" \
    --state-ini "$TMP/ini1" --ppd-output "$TMP/ppd_partial" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_TRUE" \
    --omarchy-state-dir "$TMP/state1" --omarchy-dir "$TMP/omarchy1" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "missing perf platform_profile msg" "$TMP/stderr" "performance:none"

run_case "--ppd-cmd none fails --require-platform-profile" 1 \
  bash "$CHECK" --require-platform-profile \
    --power-supply-dir "$TMP/ps1" --cpufreq-dir "$TMP/cpu1" \
    --state-ini "$TMP/ini1" --ppd-cmd none \
    --upower-output "$UPOWER_TRUE" \
    --omarchy-state-dir "$TMP/state1" --omarchy-dir "$TMP/omarchy1" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "ppd unavail msg" "$TMP/stderr" "powerprofilesctl unavailable"

# 11. --require-sysfs-fallback, missing Omarchy hooks, and legacy udev detection.
run_case "unpatched omarchy fails --require-sysfs-fallback" 1 \
  bash "$CHECK" --require-sysfs-fallback \
    --power-supply-dir "$TMP/ps1" --cpufreq-dir "$TMP/cpu1" \
    --state-ini "$TMP/ini1" --ppd-output "$TMP/ppd1" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_TRUE" \
    --omarchy-state-dir "$TMP/state1" --omarchy-dir "$TMP/omarchy_unpatched" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "missing sysfs fallback msg" "$TMP/stderr" "lacks UPower-unavailable sysfs fallback"

make_omarchy_tree "$TMP/omarchy_broken" 1
rm "$TMP/omarchy_broken/bin/omarchy-powerprofiles-init"
printf 'hl.on("hyprland.start", function() end)\n' >"$TMP/omarchy_broken/default/hypr/autostart.lua"
printf 'Item {}\n' >"$TMP/omarchy_broken/shell/plugins/services/battery/Service.qml"
run_case "missing Omarchy init/autostart/shell hooks fail" 1 \
  bash "$CHECK" \
    --power-supply-dir "$TMP/ps1" --cpufreq-dir "$TMP/cpu1" \
    --state-ini "$TMP/ini1" --ppd-output "$TMP/ppd1" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_TRUE" \
    --omarchy-state-dir "$TMP/state1" --omarchy-dir "$TMP/omarchy_broken" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "missing init hook" "$TMP/stderr" "missing Omarchy power-profile init script"
assert_contains "missing autostart hook" "$TMP/stderr" "missing omarchy-powerprofiles-init hook"
assert_contains "missing shell hook" "$TMP/stderr" "missing UPower onOnBatteryChanged -> applyPowerProfile hook"

UDEV_VULN="$TMP/udev-vuln"
mkdir -p "$UDEV_VULN"
cat >"$UDEV_VULN/99-power-profile.rules" <<'EOF'
SUBSYSTEM=="power_supply", ATTR{type}=="Mains", RUN+="/usr/bin/systemd-run --no-block /home/user/.local/share/omarchy/bin/omarchy-powerprofiles-set"
EOF
run_case "legacy vulnerable udev rule detected" 1 \
  bash "$CHECK" \
    --power-supply-dir "$TMP/ps1" --cpufreq-dir "$TMP/cpu1" \
    --state-ini "$TMP/ini1" --ppd-output "$TMP/ppd1" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_TRUE" \
    --omarchy-state-dir "$TMP/state1" --omarchy-dir "$TMP/omarchy1" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_VULN"
assert_contains "legacy udev fail msg" "$TMP/stderr" "legacy vulnerable Omarchy 3 power udev rule present"

# 12. Desktop with only a Device-scoped peripheral battery.
make_power_supply "$TMP/ps_desk" 0 Discharging 0 Device
rm -rf "$TMP/ps_desk/macsmc-ac" "$TMP/ps_desk/tps6598x-source-psy-1-08"
run_case "desktop with Device-scoped battery only passes on performance" 0 \
  bash "$CHECK" \
    --power-supply-dir "$TMP/ps_desk" --cpufreq-dir "$TMP/cpu2" \
    --state-ini "$TMP/ini2" --ppd-output "$TMP/ppd2" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_FALSE" \
    --omarchy-state-dir "$TMP/state1" --omarchy-dir "$TMP/omarchy1" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"
assert_contains "desktop battery present=no" "$TMP/stdout" "battery: present=no name=none"

# 13. Large state.ini (>300 KiB) must not trigger SIGPIPE under pipefail.
BIG_INI="$TMP/big-state.ini"
awk 'BEGIN {
  print "[State]"
  print "battery_aware=false"
  print "CpuDriver=cpufreq"
  print "PlatformDriver=platform_profile"
  print "Profile=balanced"
  for (i = 0; i < 6000; i++) {
    printf "# padding line %06d xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\n", i
  }
}' >"$BIG_INI"
run_case "large >300KiB state.ini without SIGPIPE" 0 \
  bash "$CHECK" --require-platform-profile --require-sysfs-fallback \
    --power-supply-dir "$TMP/ps1" --cpufreq-dir "$TMP/cpu1" \
    --state-ini "$BIG_INI" --ppd-output "$TMP/ppd1" \
    --ppd-battery-aware-output "$BA_FALSE" --upower-output "$UPOWER_TRUE" \
    --omarchy-state-dir "$TMP/state1" --omarchy-dir "$TMP/omarchy1" \
    --tmpfiles-path "$TMPFILES_OK" --udev-rules-dir "$UDEV_EMPTY"

# 14. Exit-2 usage and missing/unreadable explicit input errors.
run_case "unknown option exits 2" 2 bash "$CHECK" --unknown-flag
run_case "missing option arg exits 2" 2 bash "$CHECK" --state-ini
run_case "unreadable explicit --power-supply-dir exits 2" 2 bash "$CHECK" --power-supply-dir "$TMP/nope"
run_case "unreadable explicit --cpufreq-dir exits 2" 2 bash "$CHECK" --cpufreq-dir "$TMP/nope"
run_case "unreadable explicit --state-ini exits 2" 2 bash "$CHECK" --state-ini "$TMP/nope"
run_case "unreadable explicit --ppd-output exits 2" 2 bash "$CHECK" --ppd-output "$TMP/nope"
run_case "unreadable explicit --ppd-battery-aware-output exits 2" 2 bash "$CHECK" --ppd-battery-aware-output "$TMP/nope"
run_case "unreadable explicit --upower-output exits 2" 2 bash "$CHECK" --upower-output "$TMP/nope"
run_case "unreadable explicit --omarchy-dir exits 2" 2 bash "$CHECK" --omarchy-dir "$TMP/nope"

# 15. End-to-end verification of patches/omarchy-battery-power-profile.patch:
#     reconstruct exact upstream omarchy-powerprofiles-set (dbc2c902), apply the
#     patch cleanly with git apply, and exercise the patched script directly!
PATCH_WORK="$TMP/omarchy-patch-test"
mkdir -p "$PATCH_WORK/bin" "$PATCH_WORK/mockbin" "$PATCH_WORK/state"
cat >"$PATCH_WORK/bin/omarchy-powerprofiles-set" <<'EOF'
#!/bin/bash

# omarchy:summary=Set and remember the power profile for AC or battery use
# omarchy:args=[autodetect|ac|battery] [power-saver|balanced|performance]

action="${1:-autodetect}"
requested_profile="${2:-}"

usage() {
  echo "Usage: omarchy-powerprofiles-set [autodetect|ac|battery] [power-saver|balanced|performance]" >&2
  exit 1
}

(( $# <= 2 )) || usage

case "$action" in
  autodetect)
    # Use the same signal as the shell (UPower.onBattery) so every entry point
    # saves and restores the profile under the same ac/battery key.
    if [[ $(busctl get-property org.freedesktop.UPower /org/freedesktop/UPower org.freedesktop.UPower OnBattery 2>/dev/null) == "b true" ]]; then
      action=battery
    else
      action=ac
    fi
    ;;
  ac | battery) ;;
  *) usage ;;
esac

mapfile -t profiles < <(omarchy-powerprofiles-list)

profile_available() {
  [[ " ${profiles[*]} " == *" $1 "* ]]
}

state_dir="${OMARCHY_POWERPROFILES_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/powerprofiles}"
state_file="$state_dir/$action"

if [[ -n $requested_profile ]]; then
  profile_available "$requested_profile" || {
    echo "Power profile is not available: $requested_profile" >&2
    exit 1
  }

  profile="$requested_profile"
elif [[ -r $state_file ]]; then
  profile=$(<"$state_file")
fi

if [[ -z ${profile:-} ]] || ! profile_available "$profile"; then
  if [[ $action == "ac" ]] && profile_available performance; then
    profile=performance
  else
    profile=balanced
  fi
fi

powerprofilesctl set "$profile" || exit
omarchy-shell -q battery refreshPowerProfile >/dev/null 2>&1 || true

if [[ -n $requested_profile ]]; then
  mkdir -p "$state_dir"
  printf '%s\n' "$requested_profile" >"$state_file"
fi
EOF
cat >"$PATCH_WORK/bin/omarchy-powerprofiles-list" <<'EOF'
#!/bin/bash
printf 'power-saver\nbalanced\nperformance\n'
EOF
cat >"$PATCH_WORK/bin/omarchy-battery-present" <<'EOF'
#!/bin/bash
power_supply_path="${OMARCHY_POWER_SUPPLY_PATH:-/sys/class/power_supply}"
for bat in "$power_supply_path"/*; do
  [[ -r $bat/present && $(<"$bat/present") == "1" ]] || continue
  [[ -r $bat/type && $(<"$bat/type") == "Battery" ]] || continue
  [[ -r $bat/scope && $(<"$bat/scope") == "Device" ]] && continue
  exit 0
done
exit 1
EOF
cat >"$PATCH_WORK/bin/omarchy-power-present" <<'EOF'
#!/bin/bash
power_supply_path="${OMARCHY_POWER_SUPPLY_PATH:-/sys/class/power_supply}"
for supply in "$power_supply_path"/*; do
  [[ -r $supply/online && -r $supply/type ]] || continue
  type=$(<"$supply/type")
  [[ $type == "Mains" || $type == "USB" ]] || continue
  [[ $(<"$supply/online") == "1" ]] && exit 0
done
exit 1
EOF
chmod +x "$PATCH_WORK"/bin/*

cat >"$PATCH_WORK/mockbin/powerprofilesctl" <<'EOF'
#!/bin/bash
if [[ $1 == set ]]; then
  printf '%s\n' "$2" >>"$MOCK_PPD_LOG"
fi
EOF
cat >"$PATCH_WORK/mockbin/busctl" <<'EOF'
#!/bin/bash
if [[ ${MOCK_BUSCTL_FAIL:-0} == 1 ]]; then
  exit 1
elif [[ ${MOCK_ON_BATTERY:-0} == 1 ]]; then
  echo "b true"
else
  echo "b false"
fi
EOF
cat >"$PATCH_WORK/mockbin/omarchy-shell" <<'EOF'
#!/bin/bash
exit 0
EOF
chmod +x "$PATCH_WORK"/mockbin/*

run_case "patch applies cleanly to bin/omarchy-powerprofiles-set" 0 \
  bash -c 'cd "$1" && git apply --include="bin/omarchy-powerprofiles-set" "$2"' _ "$PATCH_WORK" "$PATCH"
assert_contains "patched script contains sysfs fallback" "$PATCH_WORK/bin/omarchy-powerprofiles-set" "omarchy-battery-present"
run_case "patched omarchy-powerprofiles-set passes bash -n" 0 \
  bash -n "$PATCH_WORK/bin/omarchy-powerprofiles-set"

MOCK_PPD_LOG="$PATCH_WORK/calls"
PATCH_PATH="$PATCH_WORK/mockbin:$PATCH_WORK/bin:$PATH"

# 15a. UPower fails while on battery -> selects balanced (never performance).
run_case "patched script: UPower fail on battery -> balanced" 0 \
  env PATH="$PATCH_PATH" MOCK_PPD_LOG="$MOCK_PPD_LOG" MOCK_BUSCTL_FAIL=1 \
    OMARCHY_POWERPROFILES_STATE_DIR="$PATCH_WORK/state" \
    OMARCHY_POWER_SUPPLY_PATH="$TMP/ps1" \
    "$PATCH_WORK/bin/omarchy-powerprofiles-set" autodetect
last_call=$(awk 'END { print }' "$MOCK_PPD_LOG")
if [[ $last_call != balanced ]]; then
  echo "FAIL [patched script: UPower fail on battery -> balanced]: got '$last_call'" >&2
  fail=$((fail + 1))
else
  pass=$((pass + 1))
fi

# 15b. Explicit AC choice preserved across AC -> battery -> AC switch.
run_case "patched script: explicit AC performance stored" 0 \
  env PATH="$PATCH_PATH" MOCK_PPD_LOG="$MOCK_PPD_LOG" MOCK_BUSCTL_FAIL=0 MOCK_ON_BATTERY=0 \
    OMARCHY_POWERPROFILES_STATE_DIR="$PATCH_WORK/state" \
    OMARCHY_POWER_SUPPLY_PATH="$TMP/ps2" \
    "$PATCH_WORK/bin/omarchy-powerprofiles-set" ac performance
run_case "patched script: UPower fail on battery saves battery override without clobbering AC" 0 \
  env PATH="$PATCH_PATH" MOCK_PPD_LOG="$MOCK_PPD_LOG" MOCK_BUSCTL_FAIL=1 \
    OMARCHY_POWERPROFILES_STATE_DIR="$PATCH_WORK/state" \
    OMARCHY_POWER_SUPPLY_PATH="$TMP/ps1" \
    "$PATCH_WORK/bin/omarchy-powerprofiles-set" autodetect power-saver
assert_contains "saved battery power-saver" "$PATCH_WORK/state/battery" "power-saver"
assert_contains "preserved AC performance" "$PATCH_WORK/state/ac" "performance"

# 15c. UPower fails while on AC -> restores saved AC performance.
run_case "patched script: UPower fail on AC -> performance" 0 \
  env PATH="$PATCH_PATH" MOCK_PPD_LOG="$MOCK_PPD_LOG" MOCK_BUSCTL_FAIL=1 \
    OMARCHY_POWERPROFILES_STATE_DIR="$PATCH_WORK/state" \
    OMARCHY_POWER_SUPPLY_PATH="$TMP/ps2" \
    "$PATCH_WORK/bin/omarchy-powerprofiles-set" autodetect
last_call=$(awk 'END { print }' "$MOCK_PPD_LOG")
if [[ $last_call != performance ]]; then
  echo "FAIL [patched script: UPower fail on AC -> performance]: got '$last_call'" >&2
  fail=$((fail + 1))
else
  pass=$((pass + 1))
fi

# 15d. UPower fails on desktop (Device-scoped peripheral battery only) -> AC performance.
run_case "patched script: UPower fail on desktop -> performance" 0 \
  env PATH="$PATCH_PATH" MOCK_PPD_LOG="$MOCK_PPD_LOG" MOCK_BUSCTL_FAIL=1 \
    OMARCHY_POWERPROFILES_STATE_DIR="$PATCH_WORK/state" \
    OMARCHY_POWER_SUPPLY_PATH="$TMP/ps_desk" \
    "$PATCH_WORK/bin/omarchy-powerprofiles-set" autodetect
last_call=$(awk 'END { print }' "$MOCK_PPD_LOG")
if [[ $last_call != performance ]]; then
  echo "FAIL [patched script: UPower fail on desktop -> performance]: got '$last_call'" >&2
  fail=$((fail + 1))
else
  pass=$((pass + 1))
fi

# 15e. When UPower answers b false, UPower remains authoritative.
run_case "patched script: UPower b false stays authoritative" 0 \
  env PATH="$PATCH_PATH" MOCK_PPD_LOG="$MOCK_PPD_LOG" MOCK_BUSCTL_FAIL=0 MOCK_ON_BATTERY=0 \
    OMARCHY_POWERPROFILES_STATE_DIR="$PATCH_WORK/state" \
    OMARCHY_POWER_SUPPLY_PATH="$TMP/ps1" \
    "$PATCH_WORK/bin/omarchy-powerprofiles-set" autodetect
last_call=$(awk 'END { print }' "$MOCK_PPD_LOG")
if [[ $last_call != performance ]]; then
  echo "FAIL [patched script: UPower b false stays authoritative]: got '$last_call'" >&2
  fail=$((fail + 1))
else
  pass=$((pass + 1))
fi

# 15f. Patch also applies cleanly to a copy of installed /usr/share/omarchy if present.
if [[ -r /usr/share/omarchy/bin/omarchy-powerprofiles-set ]]; then
  INST_COPY="$TMP/inst-copy"
  mkdir -p "$INST_COPY/bin"
  cp /usr/share/omarchy/bin/omarchy-powerprofiles-set "$INST_COPY/bin/"
  run_case "patch applies cleanly to copy of installed omarchy-powerprofiles-set" 0 \
    bash -c 'cd "$1" && git apply --include="bin/omarchy-powerprofiles-set" "$2"' _ "$INST_COPY" "$PATCH"
  assert_contains "installed copy patched cleanly" "$INST_COPY/bin/omarchy-powerprofiles-set" "omarchy-battery-present"
fi

echo "battery-power-profile-check-test: $pass passed, $fail failed"
((fail == 0))
