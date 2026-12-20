#!/bin/bash
# Offline unit tests for tools/j714s-upgrade-check.sh.
# Runs as a normal user on Linux without sudo or pacman databases.
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
script=$here/../j714s-upgrade-check.sh

work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT

pass=0
fail=0

ok() {
  echo "ok: $1"
  pass=$((pass + 1))
}

bad() {
  echo "FAIL: $1" >&2
  fail=$((fail + 1))
}

assert_eq() {
  local label=$1 got=$2 want=$3
  if [[ $got == "$want" ]]; then
    ok "$label"
  else
    bad "$label (got '$got', want '$want')"
  fi
}

assert_contains() {
  local label=$1 haystack=$2 needle=$3
  if grep -Fq -- "$needle" <<<"$haystack"; then
    ok "$label"
  else
    bad "$label (missing '$needle' in output)"
  fi
}

# Build a synthetic fixture root under $work/$name.
# Environment variables control overrides per scenario:
#   FIX_IGNOREPKG, FIX_KERNEL_VER, FIX_REPO_HG_SO, FIX_REPO_AQ_SO,
#   FIX_SIM_RC, FIX_SIM_OUT, FIX_WITH_GREETD_M5, FIX_WITH_GUARD, FIX_WITH_CTXR,
#   FIX_WITH_AVD_FILE, FIX_OMARCHY_GREETD, FIX_NO_HYPRLAND_M5
make_fixture() {
  local dir=$1
  mkdir -p "$dir/hooks" "$dir/bin" "$dir/sddm" "$dir/greetd" "$dir/profile.d" "$dir/fw"

  local ig=${FIX_IGNOREPKG-"aurora-sep aurora-speaker-upgrade hyprland-m5 libfprint-aurora linux-aurora m1n1-aurora omarchy omarchy-aurora-firmware omarchy-brightness-auto omarchy-mac omarchy-mac-boot omarchy-settings speakerguardd-v2 uboot-aurora wluma hyprgraphics hyprtoolkit hyprland-guiutils xdg-desktop-portal-hyprland omarchy-hyprland-titlebars"}
  {
    echo "[options]"
    if [[ -n $ig ]]; then
      echo "IgnorePkg = $ig"
    fi
    if [[ ${FIX_M5_REPO:-0} == "above" ]]; then
      printf '[omarchy-m5]\nSigLevel = Required\nServer = https://example.invalid/m5\n' > "$dir/omarchy-m5.conf"
      echo "Include = $dir/omarchy-m5.conf"
    fi
    echo "[omarchy]"
    echo "Server = https://pkgs.omarchy.org/edge/\$arch"
    if [[ ${FIX_M5_REPO:-0} == "below" ]]; then
      printf '[omarchy-m5]\nSigLevel = Required\nServer = https://example.invalid/m5\n' > "$dir/omarchy-m5.conf"
      echo "Include = $dir/omarchy-m5.conf"
    fi
  } > "$dir/pacman.conf"

  if [[ ${FIX_WITH_GUARD:-1} == 1 ]]; then
    echo "[Trigger]" > "$dir/hooks/00-omarchy-m5-boot-guard.hook"
    printf '#!/bin/sh\nexit 0\n' > "$dir/bin/m5-boot-guard"
    chmod +x "$dir/bin/m5-boot-guard"
  fi
  if [[ ${FIX_WITH_CTXR:-1} == 1 ]]; then
    echo "[Trigger]" > "$dir/hooks/96-omarchy-j714s-boot-ctxr.hook"
    printf '#!/bin/sh\nexit 0\n' > "$dir/bin/update-boot-ctxr"
    chmod +x "$dir/bin/update-boot-ctxr"
  fi

  printf '#!/bin/sh\necho AQ_DRM_DEVICES=/dev/dri/by-path/platform-display-subsystem-card\n' > "$dir/bin/aurora-m5-display-env"
  chmod +x "$dir/bin/aurora-m5-display-env"
  printf '[Wayland]\nCompositorCommand=/usr/lib/omarchy-aurora/start-hyprland-m5\n' > "$dir/sddm/60-aurora-m5-display.conf"

  if [[ ${FIX_WITH_GREETD_M5:-0} == 1 ]]; then
    echo "WLR_DRM_DEVICES=/dev/dri/by-path/platform-display-subsystem-card" > "$dir/greetd/m5-env.conf"
  fi
  if [[ ${FIX_WITH_PROFILE_M5:-0} == 1 ]]; then
    echo "for kv in \$(/usr/lib/omarchy-aurora/aurora-m5-display-env); do export \"\$kv\"; done" > "$dir/profile.d/60-aurora-m5-display.sh"
  fi
  if [[ ${FIX_GREETD_NO_PROFILE:-0} == 1 ]]; then
    printf '[general]\nsource_profile = false\n' > "$dir/greetd/config.toml"
  fi
  if [[ ${FIX_WITH_AVD_FILE:-0} == 1 ]]; then
    : > "$dir/fw/avd-fw-v5-t2.bin"
  fi
  if [[ ${FIX_WITH_UCM_FILE:-0} == 1 ]]; then
    : > "$dir/fw/MacBook Pro J714.conf"
  fi

  local kver=${FIX_KERNEL_VER:-7.3.0.aurora17.v272-23}
  local hm5_ver=${FIX_HYPRLAND_M5_VER:-0.57.2-5}
  local hm5_hg_so=${FIX_HYPRLAND_M5_HG_SO:-6-64}
  local hg_ver=${FIX_HG_VER:-0.7.0-1}
  local ht_ver=${FIX_HT_VER:-0.7.0-1}
  local tb_ver=${FIX_TITLEBARS_VER:-0.4.0-6}
  local repo_tb_ver=${FIX_REPO_TB_VER:-0.7.4-5}
  local hg_so=${FIX_REPO_HG_SO:-7-64}
  local aq_so=${FIX_REPO_AQ_SO:-15-64}
  local sim_rc=${FIX_SIM_RC:-0}
  local sim_out=${FIX_SIM_OUT:-"https://pkgs.omarchy.org/edge/aarch64/mesa-aurora-1-1-aarch64.pkg.tar.zst"}
  local om_deps="omarchy-settings=4.6.0 hyprland"
  [[ ${FIX_OMARCHY_GREETD:-1} == 1 ]] && om_deps="$om_deps greetd sway wlroots0.20"
  local no_hm5=${FIX_NO_HYPRLAND_M5:-0}

  cat > "$dir/bin/fake-pacman" <<EOF
#!/bin/bash
set -euo pipefail
# Strip optional --config PATH
if [[ \${1:-} == "--config" ]]; then
  shift 2
fi
op=\${1:-}
pkg=\${2:-}
case "\$op" in
  -Q)
    case "\$pkg" in
      linux-aurora) echo "linux-aurora $kver" ;;
      m1n1-aurora) echo "m1n1-aurora 1.6.1.aurora24.v272-4" ;;
      uboot-aurora) echo "uboot-aurora 2026.07.aurora6.j714s3-1" ;;
      omarchy-aurora-firmware) echo "omarchy-aurora-firmware 20261014.j714s16-4" ;;
      hyprland-m5) [[ $no_hm5 == 1 ]] && exit 1; echo "hyprland-m5 $hm5_ver" ;;
      aurora-sep) echo "aurora-sep 1.17-1" ;;
      libfprint-aurora) echo "libfprint-aurora 1.94.100-1" ;;
      aurora-speaker-upgrade) echo "aurora-speaker-upgrade 0.1-16" ;;
      speakerguardd-v2) echo "speakerguardd-v2 1.0.0alpha.1-41.1" ;;
      omarchy-brightness-auto) echo "omarchy-brightness-auto 0.1.20261118-1" ;;
      wluma) echo "wluma 5.0.4-1" ;;
      hyprgraphics) echo "hyprgraphics $hg_ver" ;;
      hyprtoolkit) echo "hyprtoolkit $ht_ver" ;;
      hyprland-guiutils) echo "hyprland-guiutils 0.2.2-7" ;;
      xdg-desktop-portal-hyprland) echo "xdg-desktop-portal-hyprland 1.5.0-2" ;;
      aquamarine) echo "aquamarine 0.16.0-1.2" ;;
      omarchy-hyprland-titlebars) echo "omarchy-hyprland-titlebars $tb_ver" ;;
      omarchy) echo "omarchy 4.5.0-3.7141" ;;
      omarchy-settings) echo "omarchy-settings 4.5.0-3.7141" ;;
      omarchy-mac) echo "omarchy-mac 0.2.3-2" ;;
      omarchy-mac-boot) echo "omarchy-mac-boot 20261104-1" ;;
      aurora-audio) echo "aurora-audio 4.1.aurora3-3" ;;
      *) exit 1 ;;
    esac
    ;;
  -Qi)
    case "\$pkg" in
      hyprland-m5)
        cat <<INFO
Name            : hyprland-m5
Version         : $hm5_ver
Depends On      : aquamarine  hyprgraphics  libaquamarine.so=15-64
                  libhyprgraphics.so=$hm5_hg_so
INFO
        ;;
      *) exit 1 ;;
    esac
    ;;
  -Si)
    case "\$pkg" in
      hyprgraphics)
        cat <<'INFO'
Repository      : extra
Name            : hyprgraphics
Version         : 0.8.0-1
Provides        : libhyprgraphics.so=$hg_so
INFO
        ;;
      aquamarine)
        cat <<'INFO'
Repository      : omarchy
Name            : aquamarine
Version         : 0.16.0-1.5
Provides        : libaquamarine.so=$aq_so
INFO
        ;;
      omarchy-hyprland-titlebars)
        cat <<INFO
Repository      : omarchy
Name            : omarchy-hyprland-titlebars
Version         : $repo_tb_ver
INFO
        ;;
      omarchy)
        cat <<'INFO'
Repository      : omarchy
Name            : omarchy
Version         : 4.6.0-2
Depends On      : $om_deps
INFO
        ;;
      omarchy-settings)
        echo "Version         : 4.6.0-3" ;;
      omarchy-mac)
        echo "Version         : 0.2.13-4" ;;
      omarchy-mac-boot)
        echo "Version         : 20261206-1" ;;
      *) exit 1 ;;
    esac
    ;;
  -Sl)
    if [[ \$pkg == "omarchy-m5" ]]; then
      cat <<'SL'
omarchy-m5 linux-aurora 7.3.0.aurora17.v272-28 [installed]
omarchy-m5 m1n1-aurora 1.6.1.aurora25.v272-1 [installed]
omarchy-m5 omarchy-aurora-firmware 20261014.j714s16-5 [installed]
omarchy-m5 hyprland-m5 0.57.2-5 [installed]
omarchy-m5 aurora-sep 1.17.g8679514f4dff-3 [installed]
SL
    fi
    ;;
  -Sup)
    printf '%s\n' "$sim_out"
    exit $sim_rc
    ;;
  *)
    exit 1
    ;;
esac
EOF
  chmod +x "$dir/bin/fake-pacman"
}

run_check() {
  local dir=$1
  shift
  bash "$script" \
    --pacman-conf "$dir/pacman.conf" \
    --pacman-cmd "$dir/bin/fake-pacman" \
    --boot-guard-hook "$dir/hooks/00-omarchy-m5-boot-guard.hook" \
    --boot-guard-bin "$dir/bin/m5-boot-guard" \
    --ctxr-hook "$dir/hooks/96-omarchy-j714s-boot-ctxr.hook" \
    --ctxr-bin "$dir/bin/update-boot-ctxr" \
    --display-env "$dir/bin/aurora-m5-display-env" \
    --sddm-display-conf "$dir/sddm/60-aurora-m5-display.conf" \
    --greetd-dir "$dir/greetd" \
    --profile-dir "$dir/profile.d" \
    --avd-fw-file "$dir/fw/avd-fw-v5-t2.bin" \
    --j714-ucm-file "$dir/fw/MacBook Pro J714.conf" \
    "$@"
}

# 1. Clean pinned J714s passes
make_fixture "$work/clean"
rc=0
out=$(run_check "$work/clean" 2>&1) || rc=$?
assert_eq "clean fixture exits 0" "$rc" "0"
assert_contains "clean reports boot_guard PASS" "$out" "boot_guard: PASS"
assert_contains "clean reports stage2_ctxr PASS" "$out" "stage2_ctxr: PASS"
assert_contains "clean reports hyprland_m5_abi PASS" "$out" "hyprland_m5_abi: PASS"
assert_contains "clean reports pacman_sim PASS" "$out" "pacman_sim: PASS (transaction resolves cleanly; pending_packages=1)"
assert_contains "clean reports result PASS" "$out" "result: PASS (0 issues, 0 warnings)"

# 2. Missing hypr* holds on libhyprgraphics.so 6-64 -> 7-64 bump fails and suggests --print-fix
FIX_IGNOREPKG="aurora-sep aurora-speaker-upgrade hyprland-m5 libfprint-aurora linux-aurora m1n1-aurora omarchy omarchy-aurora-firmware omarchy-brightness-auto omarchy-mac omarchy-mac-boot omarchy-settings speakerguardd-v2 uboot-aurora wluma" \
FIX_SIM_RC=1 \
FIX_SIM_OUT="error: failed to prepare transaction (could not satisfy dependencies)
:: installing hyprgraphics (0.8.0-1) breaks dependency 'libhyprgraphics.so=6-64' required by hyprland-m5" \
  make_fixture "$work/hypr-break"
rc=0
out=$(run_check "$work/hypr-break" --print-fix 2>&1) || rc=$?
assert_eq "hyprgraphics break exits 1" "$rc" "1"
assert_contains "hyprgraphics break flags hyprland_m5_abi FAIL" "$out" "hyprland_m5_abi: FAIL"
assert_contains "hyprgraphics break flags hyprgraphics" "$out" "hyprgraphics(needs-hold:libhyprgraphics.so=6-64!=7-64)"
assert_contains "hyprgraphics break flags titlebars plugin ABI" "$out" "omarchy-hyprland-titlebars(plugin-abi-risk:0.4.0-6->0.7.4-5)"
assert_contains "hyprgraphics break flags pacman_sim FAIL" "$out" "pacman_sim: FAIL"
assert_contains "print-fix emits backup and sed append" "$out" "sudo sed -i '/^[[:space:]]*IgnorePkg[[:space:]]*=/ s/\$/ hyprgraphics hyprtoolkit hyprland-guiutils xdg-desktop-portal-hyprland omarchy-hyprland-titlebars/'"

# 3. Missing IgnorePkg line altogether (e.g. after omarchy refresh pacman) fails and suggests [options] insert
FIX_IGNOREPKG="" make_fixture "$work/no-ignore"
rc=0
out=$(run_check "$work/no-ignore" --print-fix --skip-pacman-sim 2>&1) || rc=$?
assert_eq "missing IgnorePkg exits 1" "$rc" "1"
assert_contains "missing IgnorePkg flags ignorepkg_m5 FAIL" "$out" "ignorepkg_m5: FAIL"
assert_contains "missing IgnorePkg suggests [options] insert" "$out" "sudo sed -i '/^\[options\]/a IgnorePkg ="
assert_contains "skip-pacman-sim logs skipped" "$out" "pacman_sim: INFO (skipped)"

# 4. Non-M5 kernel version fails m5_boot_pkgs
FIX_KERNEL_VER="7.3.0.aurora11-1" make_fixture "$work/non-m5-kernel"
rc=0
out=$(run_check "$work/non-m5-kernel" 2>&1) || rc=$?
assert_eq "non-M5 kernel exits 1" "$rc" "1"
assert_contains "non-M5 kernel flagged" "$out" "m5_boot_pkgs: FAIL (linux-aurora=7.3.0.aurora11-1(non-m5))"

# 5. Missing boot guard and ctxr hook fail
FIX_WITH_GUARD=0 FIX_WITH_CTXR=0 make_fixture "$work/no-hooks"
rc=0
out=$(run_check "$work/no-hooks" 2>&1) || rc=$?
assert_eq "missing hooks exits 1" "$rc" "1"
assert_contains "missing boot_guard flagged" "$out" "boot_guard: FAIL (hook=missing bin=missing_or_nonexec)"
assert_contains "missing stage2_ctxr flagged" "$out" "stage2_ctxr: FAIL (hook=missing bin=missing_or_nonexec)"

# 6. Unheld omarchy with greetd migration warns by default, fails under --require-greetd-ready
FIX_IGNOREPKG="aurora-sep aurora-speaker-upgrade hyprland-m5 libfprint-aurora linux-aurora m1n1-aurora omarchy-aurora-firmware omarchy-brightness-auto omarchy-mac omarchy-mac-boot omarchy-settings speakerguardd-v2 uboot-aurora wluma hyprgraphics hyprtoolkit hyprland-guiutils xdg-desktop-portal-hyprland omarchy-hyprland-titlebars" \
  make_fixture "$work/greetd-warn"
rc=0
out=$(run_check "$work/greetd-warn" 2>&1) || rc=$?
assert_eq "unheld omarchy without greetd M5 wrapper warns and exits 0" "$rc" "0"
assert_contains "greetd warning printed" "$out" "greetd_m5_display: WARN"
assert_contains "result reports 1 warning" "$out" "result: PASS (0 issues, 1 warnings)"

rc=0
out=$(run_check "$work/greetd-warn" --require-greetd-ready 2>&1) || rc=$?
assert_eq "unheld omarchy fails under --require-greetd-ready" "$rc" "1"
assert_contains "require-greetd-ready prints FAIL" "$out" "greetd_m5_display: FAIL"

# 7. Unheld omarchy WITH greetd M5 wrapper passes --require-greetd-ready
FIX_IGNOREPKG="aurora-sep aurora-speaker-upgrade hyprland-m5 libfprint-aurora linux-aurora m1n1-aurora omarchy-aurora-firmware omarchy-brightness-auto omarchy-mac omarchy-mac-boot omarchy-settings speakerguardd-v2 uboot-aurora wluma hyprgraphics hyprtoolkit hyprland-guiutils xdg-desktop-portal-hyprland omarchy-hyprland-titlebars" \
FIX_WITH_GREETD_M5=1 \
  make_fixture "$work/greetd-ok"
rc=0
out=$(run_check "$work/greetd-ok" --require-greetd-ready 2>&1) || rc=$?
assert_eq "unheld omarchy with greetd M5 wrapper passes --require-greetd-ready" "$rc" "0"
assert_contains "greetd ready logs PASS" "$out" "greetd_m5_display: PASS (omarchy_held=no sddm_wrapper=1 greetd_m5_ready=1)"

# 7b. Unheld omarchy with /etc/profile.d/60-aurora-m5-display.sh passes --require-greetd-ready
FIX_IGNOREPKG="aurora-sep aurora-speaker-upgrade hyprland-m5 libfprint-aurora linux-aurora m1n1-aurora omarchy-aurora-firmware omarchy-brightness-auto omarchy-mac omarchy-mac-boot omarchy-settings speakerguardd-v2 uboot-aurora wluma hyprgraphics hyprtoolkit hyprland-guiutils xdg-desktop-portal-hyprland omarchy-hyprland-titlebars" \
FIX_WITH_PROFILE_M5=1 \
  make_fixture "$work/greetd-profile-ok"
rc=0
out=$(run_check "$work/greetd-profile-ok" --require-greetd-ready 2>&1) || rc=$?
assert_eq "unheld omarchy with profile.d M5 display env passes --require-greetd-ready" "$rc" "0"
assert_contains "greetd profile.d ready logs PASS" "$out" "greetd_m5_display: PASS (omarchy_held=no sddm_wrapper=1 greetd_m5_ready=1)"

# 7c. /etc/profile.d/60-aurora-m5-display.sh does NOT satisfy greetd if source_profile = false
FIX_IGNOREPKG="aurora-sep aurora-speaker-upgrade hyprland-m5 libfprint-aurora linux-aurora m1n1-aurora omarchy-aurora-firmware omarchy-brightness-auto omarchy-mac omarchy-mac-boot omarchy-settings speakerguardd-v2 uboot-aurora wluma hyprgraphics hyprtoolkit hyprland-guiutils xdg-desktop-portal-hyprland omarchy-hyprland-titlebars" \
FIX_WITH_PROFILE_M5=1 \
FIX_GREETD_NO_PROFILE=1 \
  make_fixture "$work/greetd-no-profile"
rc=0
out=$(run_check "$work/greetd-no-profile" --require-greetd-ready 2>&1) || rc=$?
assert_eq "source_profile=false invalidates profile.d greetd hook" "$rc" "1"
assert_contains "source_profile=false prints FAIL" "$out" "greetd_m5_display: FAIL"

# 8. avd-fw and alsa-ucm-conf-aurora overlaps fail and emit holds via --print-fix
FIX_WITH_AVD_FILE=1 \
FIX_WITH_UCM_FILE=1 \
FIX_SIM_OUT="https://pkgs.omarchy.org/edge/aarch64/avd-fw-0.2.aurora4-1-aarch64.pkg.tar.zst
https://pkgs.omarchy.org/edge/aarch64/alsa-ucm-conf-aurora-10.aurora4-1-aarch64.pkg.tar.zst" \
  make_fixture "$work/fw-overlap"
rc=0
out=$(run_check "$work/fw-overlap" --print-fix 2>&1) || rc=$?
assert_eq "firmware file overlap exits 1" "$rc" "1"
assert_contains "firmware overlap flags avd-fw" "$out" "avd-fw(overlaps:"
assert_contains "firmware overlap flags alsa-ucm-conf-aurora" "$out" "alsa-ucm-conf-aurora(overlaps:"
assert_contains "firmware overlap flags aurora-audio companion" "$out" "aurora-audio(depends-on:alsa-ucm-conf-aurora)"
assert_contains "firmware overlap print-fix suggests all 3 holds" "$out" "avd-fw alsa-ucm-conf-aurora aurora-audio"

# 9. aquamarine SONAME bump caught when unheld
FIX_REPO_AQ_SO="16-64" make_fixture "$work/aq-bump"
rc=0
out=$(run_check "$work/aq-bump" 2>&1) || rc=$?
assert_eq "aquamarine SONAME bump exits 1" "$rc" "1"
assert_contains "aquamarine SONAME bump flagged" "$out" "aquamarine(needs-hold:libaquamarine.so=15-64!=16-64)"

# 10. [omarchy-m5] repo above [omarchy] protects served packages without IgnorePkg
FIX_M5_REPO="above" \
FIX_IGNOREPKG="aurora-speaker-upgrade libfprint-aurora omarchy omarchy-brightness-auto omarchy-mac omarchy-mac-boot omarchy-settings speakerguardd-v2 uboot-aurora wluma hyprgraphics hyprtoolkit hyprland-guiutils xdg-desktop-portal-hyprland omarchy-hyprland-titlebars" \
  make_fixture "$work/m5-repo-above"
rc=0
out=$(run_check "$work/m5-repo-above" 2>&1) || rc=$?
assert_eq "[omarchy-m5] above [omarchy] exits 0" "$rc" "0"
assert_contains "[omarchy-m5] above reports m5_repo PASS" "$out" "m5_repo: PASS ([omarchy-m5] above [omarchy]; serves=5 packages)"
assert_contains "[omarchy-m5] above reports ignorepkg_m5 PASS" "$out" "ignorepkg_m5: PASS"

# 11. [omarchy-m5] repo listed AFTER [omarchy] fails m5_repo and ignorepkg_m5
FIX_M5_REPO="below" \
FIX_IGNOREPKG="aurora-speaker-upgrade libfprint-aurora omarchy omarchy-brightness-auto omarchy-mac omarchy-mac-boot omarchy-settings speakerguardd-v2 uboot-aurora wluma hyprgraphics hyprtoolkit hyprland-guiutils xdg-desktop-portal-hyprland omarchy-hyprland-titlebars" \
  make_fixture "$work/m5-repo-below"
rc=0
out=$(run_check "$work/m5-repo-below" 2>&1) || rc=$?
assert_eq "[omarchy-m5] below [omarchy] exits 1" "$rc" "1"
assert_contains "[omarchy-m5] below reports m5_repo FAIL" "$out" "m5_repo: FAIL"
assert_contains "[omarchy-m5] below reports ignorepkg_m5 FAIL" "$out" "ignorepkg_m5: FAIL"

# 11b. Rebuilt hyprland-m5 0.57.2-6 against libhyprgraphics.so=7-64 + current titlebars passes with zero hypr* holds
FIX_M5_REPO="above" \
FIX_HYPRLAND_M5_VER="0.57.2-6" \
FIX_HYPRLAND_M5_HG_SO="7-64" \
FIX_HG_VER="0.8.0-1" \
FIX_HT_VER="0.8.0-1" \
FIX_TITLEBARS_VER="0.7.4-6" \
FIX_REPO_TB_VER="0.7.4-6" \
FIX_WITH_PROFILE_M5=1 \
FIX_IGNOREPKG="aurora-speaker-upgrade libfprint-aurora omarchy-brightness-auto speakerguardd-v2 uboot-aurora wluma" \
  make_fixture "$work/hyprland-m5-0572-6"
rc=0
out=$(run_check "$work/hyprland-m5-0572-6" --require-greetd-ready 2>&1) || rc=$?
assert_eq "rebuilt hyprland-m5 0.57.2-6 passes without hypr* holds" "$rc" "0"
assert_contains "rebuilt hyprland-m5 reports hyprland_m5_abi PASS" "$out" "hyprland_m5_abi: PASS (hyprland-m5=0.57.2-6 libhyprgraphics.so=7-64/repo=7-64@0.8.0-1"
assert_contains "rebuilt hyprland-m5 reports result PASS" "$out" "result: PASS (0 issues, 0 warnings)"

# 12. CLI usage and missing file errors exit 2
rc=0
out=$(bash "$script" --bogus 2>&1) || rc=$?
assert_eq "unknown option exits 2" "$rc" "2"

rc=0
out=$(bash "$script" --pacman-conf "$work/does-not-exist.conf" 2>&1) || rc=$?
assert_eq "missing pacman.conf exits 2" "$rc" "2"

echo "j714s-upgrade-check-test: $pass passed, $fail failed"
(( fail == 0 ))
