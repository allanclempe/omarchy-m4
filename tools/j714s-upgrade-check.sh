#!/bin/bash
# Read-only upgrade safety and readiness audit for the M5 Pro (J714s) running
# an Omarchy M5 test/candidate image (JOURNEY-M5.md).
#
# Inspects:
#   - M5 boot guard hook and helper (00-omarchy-m5-boot-guard.hook, m5-boot-guard)
#   - J714s confined Stage 2 hook and helper (96-omarchy-j714s-boot-ctxr.hook,
#     update-boot-ctxr)
#   - Installed M5 boot packages carry M5 build markers ([.](v272|up273|j714s))
#   - /etc/pacman.conf IgnorePkg covers all installed M5 runtime packages
#   - hyprland-m5 shared-library SONAME compatibility against sync DB
#     (libhyprgraphics.so, libaquamarine.so) and required companion holds
#     (hyprgraphics, hyprtoolkit, hyprland-guiutils, xdg-desktop-portal-hyprland,
#     omarchy-hyprland-titlebars)
#   - Omarchy core packages (omarchy, omarchy-settings, omarchy-mac,
#     omarchy-mac-boot) hold state and SDDM -> greetd/sway two-card DCP display
#     readiness when unheld
#   - pacman -Sup dry-run resolution (optional via --skip-pacman-sim) and
#     avd-fw / omarchy-aurora-firmware file-conflict advisory
#
# Usage:
#   bash tools/j714s-upgrade-check.sh \
#     [--pacman-conf PATH] [--pacman-cmd CMD] \
#     [--boot-guard-hook PATH] [--boot-guard-bin PATH] \
#     [--ctxr-hook PATH] [--ctxr-bin PATH] \
#     [--display-env PATH] [--sddm-display-conf PATH] \
#     [--greetd-dir PATH] [--profile-dir PATH] [--avd-fw-file PATH] \
#     [--skip-pacman-sim] [--require-greetd-ready] [--print-fix]
#
# Exit codes:
#   0  ready for a safe `omarchy update` with zero blockers
#   1  one or more upgrade blockers or missing safety guards found
#   2  usage error or explicit input path missing/unreadable
set -euo pipefail

pacman_conf=${J714S_PACMAN_CONF:-/etc/pacman.conf}
pacman_conf_explicit=0
[[ -n ${J714S_PACMAN_CONF:-} ]] && pacman_conf_explicit=1

pacman_cmd=${J714S_PACMAN_CMD:-pacman}

boot_guard_hook=${J714S_BOOT_GUARD_HOOK:-/usr/share/libalpm/hooks/00-omarchy-m5-boot-guard.hook}
boot_guard_bin=${J714S_BOOT_GUARD_BIN:-/usr/lib/omarchy-aurora/m5-boot-guard}

ctxr_hook=${J714S_CTXR_HOOK:-/etc/pacman.d/hooks/96-omarchy-j714s-boot-ctxr.hook}
ctxr_bin=${J714S_CTXR_BIN:-/usr/local/lib/omarchy-j714s/update-boot-ctxr}

display_env=${J714S_DISPLAY_ENV:-/usr/lib/omarchy-aurora/aurora-m5-display-env}
sddm_display_conf=${J714S_SDDM_DISPLAY_CONF:-/etc/sddm.conf.d/60-aurora-m5-display.conf}
greetd_dir=${J714S_GREETD_DIR:-/etc/greetd}
profile_dir=${J714S_PROFILE_DIR:-/etc/profile.d}
avd_fw_file=${J714S_AVD_FW_FILE:-/usr/lib/firmware/apple/avd-fw-v5-t2.bin}
j714_ucm_file=${J714S_UCM_FILE:-/usr/share/alsa/ucm2/conf.d/macaudio/MacBook Pro J714.conf}

skip_pacman_sim=0
require_greetd_ready=0
print_fix=0

usage() {
  cat >&2 <<'EOF'
usage: j714s-upgrade-check.sh [--pacman-conf PATH] [--pacman-cmd CMD]
         [--boot-guard-hook PATH] [--boot-guard-bin PATH]
         [--ctxr-hook PATH] [--ctxr-bin PATH]
         [--display-env PATH] [--sddm-display-conf PATH]
         [--greetd-dir PATH] [--profile-dir PATH] [--avd-fw-file PATH] [--j714-ucm-file PATH]
         [--skip-pacman-sim] [--require-greetd-ready] [--print-fix]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --pacman-conf)
      (($# >= 2)) || usage
      pacman_conf=$2
      pacman_conf_explicit=1
      shift
      ;;
    --pacman-cmd)
      (($# >= 2)) || usage
      pacman_cmd=$2
      shift
      ;;
    --boot-guard-hook)
      (($# >= 2)) || usage
      boot_guard_hook=$2
      shift
      ;;
    --boot-guard-bin)
      (($# >= 2)) || usage
      boot_guard_bin=$2
      shift
      ;;
    --ctxr-hook)
      (($# >= 2)) || usage
      ctxr_hook=$2
      shift
      ;;
    --ctxr-bin)
      (($# >= 2)) || usage
      ctxr_bin=$2
      shift
      ;;
    --display-env)
      (($# >= 2)) || usage
      display_env=$2
      shift
      ;;
    --sddm-display-conf)
      (($# >= 2)) || usage
      sddm_display_conf=$2
      shift
      ;;
    --greetd-dir)
      (($# >= 2)) || usage
      greetd_dir=$2
      shift
      ;;
    --profile-dir)
      (($# >= 2)) || usage
      profile_dir=$2
      shift
      ;;
    --avd-fw-file)
      (($# >= 2)) || usage
      avd_fw_file=$2
      shift
      ;;
    --j714-ucm-file)
      (($# >= 2)) || usage
      j714_ucm_file=$2
      shift
      ;;
    --skip-pacman-sim)
      skip_pacman_sim=1
      ;;
    --require-greetd-ready)
      require_greetd_ready=1
      ;;
    --print-fix)
      print_fix=1
      ;;
    -h | --help)
      usage
      ;;
    *)
      echo "error: unknown option: $1" >&2
      usage
      ;;
  esac
  shift
done

if [[ ! -r $pacman_conf ]]; then
  echo "error: pacman.conf unreadable or missing: $pacman_conf" >&2
  exit 2
fi
if ! command -v "$pacman_cmd" >/dev/null 2>&1; then
  echo "error: pacman command not found: $pacman_cmd" >&2
  exit 2
fi
if (( pacman_conf_explicit )) && [[ ! -f $pacman_conf ]]; then
  echo "error: explicit --pacman-conf is not a regular file: $pacman_conf" >&2
  exit 2
fi

export LC_ALL=C

issues=0
warnings=0
add_holds=()

add_hold_unique() {
  local pkg=$1 existing
  for existing in "${add_holds[@]+"${add_holds[@]}"}"; do
    [[ $existing == "$pkg" ]] && return 0
  done
  add_holds+=("$pkg")
}

# Parse IgnorePkg tokens inside [options] of pacman.conf, and detect whether
# [omarchy-m5] is configured above [omarchy] (directly or via Include = ...).
declare -A ignored=()
declare -A m5_repo_pkgs=()
m5_repo_present=0
m5_repo_above_omarchy=0

parse_pacman_conf() {
  local in_options=0 seen_omarchy=0 line val tok inc inc_line
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line%%#*}
    line=$(printf '%s' "$line" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
    [[ -n $line ]] || continue
    if [[ $line == \[*\] ]]; then
      if [[ $line == "[options]" ]]; then
        in_options=1
      else
        in_options=0
      fi
      if [[ $line == "[omarchy-m5]" ]]; then
        m5_repo_present=1
        (( ! seen_omarchy )) && m5_repo_above_omarchy=1
      elif [[ $line == "[omarchy]" ]]; then
        seen_omarchy=1
      fi
      continue
    fi
    if [[ $line =~ ^Include[[:space:]]*=[[:space:]]*(.*)$ ]]; then
      inc=${BASH_REMATCH[1]}
      if [[ -r $inc ]]; then
        while IFS= read -r inc_line || [[ -n $inc_line ]]; do
          inc_line=${inc_line%%#*}
          inc_line=$(printf '%s' "$inc_line" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
          if [[ $inc_line == "[omarchy-m5]" ]]; then
            m5_repo_present=1
            (( ! seen_omarchy )) && m5_repo_above_omarchy=1
          fi
        done < "$inc"
      fi
      continue
    fi
    (( in_options )) || continue
    if [[ $line =~ ^IgnorePkg[[:space:]]*=[[:space:]]*(.*)$ ]]; then
      val=${BASH_REMATCH[1]}
      val=${val//,/ }
      for tok in $val; do
        ignored[$tok]=1
      done
    fi
  done < "$pacman_conf"
}

load_m5_repo_pkgs() {
  local repo pkg
  (( m5_repo_above_omarchy )) || return 0
  while read -r repo pkg _; do
    [[ $repo == "omarchy-m5" && -n $pkg ]] && m5_repo_pkgs[$pkg]=1
  done < <("$pacman_cmd" --config "$pacman_conf" -Sl omarchy-m5 2>/dev/null || true)
}

is_ignored() {
  [[ -n ${ignored[$1]:-} ]]
}

is_served_by_m5_repo() {
  (( m5_repo_above_omarchy )) && [[ -n ${m5_repo_pkgs[$1]:-} ]]
}

is_m5_protected() {
  is_ignored "$1" || is_served_by_m5_repo "$1"
}

pkg_installed_ver() {
  "$pacman_cmd" -Q "$1" 2>/dev/null | awk '{print $2; exit}'
}

pkg_repo_ver() {
  "$pacman_cmd" -Si "$1" 2>/dev/null | awk -F' *: ' '$1 ~ /^Version/ {print $2; exit}'
}

pkg_info_field() {
  local op=$1 pkg=$2 field=$3
  "$pacman_cmd" "$op" "$pkg" 2>/dev/null | awk -v f="$field" '
    /^[A-Za-z][^:]*:[[:space:]]/ {
      if (in_f) exit
      key = $0
      sub(/[[:space:]]*:.*/, "", key)
      if (key == f) {
        in_f = 1
        val = $0
        sub(/^[^:]*:[[:space:]]*/, "", val)
        printf "%s", val
      }
      next
    }
    in_f && /^[[:space:]]+/ {
      sub(/^[[:space:]]+/, "")
      printf " %s", $0
    }
    END { if (in_f) printf "\n" }
  '
}

extract_soname_ver() {
  local text=$1 prefix=$2 tok
  for tok in $text; do
    if [[ $tok == "${prefix}"=* ]]; then
      printf '%s\n' "${tok#*=}"
      return 0
    fi
  done
  return 1
}

is_m5_build_ver() {
  [[ $1 =~ [.](v272|up273|j714s) ]]
}

parse_pacman_conf
load_m5_repo_pkgs

# 1. Boot guard and Stage 2 ctxr hook checks
guard_ok=1
guard_detail=()
if [[ -r $boot_guard_hook ]]; then
  guard_detail+=("hook=present")
else
  guard_ok=0
  guard_detail+=("hook=missing")
fi
if [[ -x $boot_guard_bin ]]; then
  guard_detail+=("bin=exec")
else
  guard_ok=0
  guard_detail+=("bin=missing_or_nonexec")
fi
if (( guard_ok )); then
  echo "boot_guard: PASS (${guard_detail[*]})"
else
  echo "boot_guard: FAIL (${guard_detail[*]})"
  issues=$((issues + 1))
fi

ctxr_ok=1
ctxr_detail=()
if [[ -r $ctxr_hook ]]; then
  ctxr_detail+=("hook=present")
else
  ctxr_ok=0
  ctxr_detail+=("hook=missing")
fi
if [[ -x $ctxr_bin ]]; then
  ctxr_detail+=("bin=exec")
else
  ctxr_ok=0
  ctxr_detail+=("bin=missing_or_nonexec")
fi
if (( ctxr_ok )); then
  echo "stage2_ctxr: PASS (${ctxr_detail[*]})"
else
  echo "stage2_ctxr: FAIL (${ctxr_detail[*]})"
  issues=$((issues + 1))
fi

# 2. Installed M5 boot package versions and IgnorePkg holds
m5_boot_pkgs=(linux-aurora m1n1-aurora uboot-aurora omarchy-aurora-firmware)
boot_bad=()
boot_summary=()
missing_m5_holds=()

for pkg in "${m5_boot_pkgs[@]}"; do
  ver=$(pkg_installed_ver "$pkg" || true)
  if [[ -z $ver ]]; then
    boot_bad+=("$pkg=missing")
  elif ! is_m5_build_ver "$ver"; then
    boot_bad+=("$pkg=$ver(non-m5)")
  else
    boot_summary+=("$pkg=$ver")
  fi
  if [[ -n $ver ]] && ! is_m5_protected "$pkg"; then
    missing_m5_holds+=("$pkg")
    add_hold_unique "$pkg"
  fi
done

if (( ${#boot_bad[@]} == 0 )); then
  echo "m5_boot_pkgs: PASS (${boot_summary[*]})"
else
  echo "m5_boot_pkgs: FAIL (${boot_bad[*]})"
  issues=$((issues + 1))
fi

m5_extra_pkgs=(hyprland-m5 aurora-sep libfprint-aurora aurora-speaker-upgrade speakerguardd-v2 omarchy-brightness-auto wluma)
installed_m5_extras=()
served_by_repo_count=0
for pkg in "${m5_boot_pkgs[@]}"; do
  is_served_by_m5_repo "$pkg" && served_by_repo_count=$((served_by_repo_count + 1))
done
for pkg in "${m5_extra_pkgs[@]}"; do
  ver=$(pkg_installed_ver "$pkg" || true)
  if [[ -n $ver ]]; then
    installed_m5_extras+=("$pkg")
    if is_served_by_m5_repo "$pkg"; then
      served_by_repo_count=$((served_by_repo_count + 1))
    fi
    if ! is_m5_protected "$pkg"; then
      missing_m5_holds+=("$pkg")
      add_hold_unique "$pkg"
    fi
  fi
done

if (( m5_repo_present )); then
  if (( m5_repo_above_omarchy )); then
    echo "m5_repo: PASS ([omarchy-m5] above [omarchy]; serves=${#m5_repo_pkgs[@]} packages)"
  else
    echo "m5_repo: FAIL ([omarchy-m5] is listed after [omarchy] in $pacman_conf; generic packages will shadow it)"
    issues=$((issues + 1))
  fi
else
  echo "m5_repo: INFO ([omarchy-m5] not configured; relying on IgnorePkg)"
fi

if (( ${#missing_m5_holds[@]} == 0 )); then
  echo "ignorepkg_m5: PASS (all installed M5 runtime packages protected: ${#m5_boot_pkgs[@]} boot + ${#installed_m5_extras[@]} extra, repo_served=$served_by_repo_count)"
else
  echo "ignorepkg_m5: FAIL (unheld M5 packages in $pacman_conf: ${missing_m5_holds[*]})"
  issues=$((issues + 1))
fi

# 3. hyprland-m5 ABI compatibility & companion holds
hypr_m5_ver=$(pkg_installed_ver hyprland-m5 || true)
if [[ -n $hypr_m5_ver ]]; then
  hypr_deps=$(pkg_info_field -Qi hyprland-m5 "Depends On" || true)
  need_hg=$(extract_soname_ver "$hypr_deps" "libhyprgraphics.so" || true)
  need_aq=$(extract_soname_ver "$hypr_deps" "libaquamarine.so" || true)

  repo_hg_prov=$(pkg_info_field -Si hyprgraphics "Provides" || true)
  repo_hg_so=$(extract_soname_ver "$repo_hg_prov" "libhyprgraphics.so" || true)
  repo_hg_ver=$(pkg_repo_ver hyprgraphics || true)

  repo_aq_prov=$(pkg_info_field -Si aquamarine "Provides" || true)
  repo_aq_so=$(extract_soname_ver "$repo_aq_prov" "libaquamarine.so" || true)
  repo_aq_ver=$(pkg_repo_ver aquamarine || true)

  hypr_abi_issues=()
  if [[ -n $need_hg && -n $repo_hg_so && $need_hg != "$repo_hg_so" ]]; then
    # Companion chain built against the newer libhyprgraphics.so / libhyprtoolkit.so
    for comp in hyprgraphics hyprtoolkit hyprland-guiutils xdg-desktop-portal-hyprland; do
      cver=$(pkg_installed_ver "$comp" || true)
      if [[ -n $cver ]] && ! is_ignored "$comp"; then
        hypr_abi_issues+=("$comp(needs-hold:libhyprgraphics.so=$need_hg!=$repo_hg_so)")
        add_hold_unique "$comp"
      fi
    done
  fi
  if [[ -n $need_aq && -n $repo_aq_so && $need_aq != "$repo_aq_so" ]]; then
    aq_ver=$(pkg_installed_ver aquamarine || true)
    if [[ -n $aq_ver ]] && ! is_ignored aquamarine; then
      hypr_abi_issues+=("aquamarine(needs-hold:libaquamarine.so=$need_aq!=$repo_aq_so)")
      add_hold_unique aquamarine
    fi
  fi

  titlebars_ver=$(pkg_installed_ver omarchy-hyprland-titlebars || true)
  if [[ -n $titlebars_ver ]] && ! is_ignored omarchy-hyprland-titlebars; then
    repo_tb_ver=$(pkg_repo_ver omarchy-hyprland-titlebars || true)
    if [[ -n $repo_tb_ver && $repo_tb_ver != "$titlebars_ver" ]]; then
      hypr_abi_issues+=("omarchy-hyprland-titlebars(plugin-abi-risk:${titlebars_ver}->${repo_tb_ver})")
      add_hold_unique omarchy-hyprland-titlebars
    fi
  fi

  if (( ${#hypr_abi_issues[@]} == 0 )); then
    echo "hyprland_m5_abi: PASS (hyprland-m5=$hypr_m5_ver libhyprgraphics.so=${need_hg:-none}/repo=${repo_hg_so:-none}@${repo_hg_ver:-none} libaquamarine.so=${need_aq:-none}/repo=${repo_aq_so:-none}@${repo_aq_ver:-none})"
  else
    echo "hyprland_m5_abi: FAIL (${hypr_abi_issues[*]})"
    issues=$((issues + 1))
  fi
else
  echo "hyprland_m5_abi: INFO (hyprland-m5 not installed)"
fi

# 4. Omarchy core hold state & SDDM -> greetd two-card DCP readiness
omarchy_core_pkgs=(omarchy omarchy-settings omarchy-mac omarchy-mac-boot)
core_held=()
core_unheld=()
for pkg in "${omarchy_core_pkgs[@]}"; do
  ver=$(pkg_installed_ver "$pkg" || true)
  [[ -n $ver ]] || continue
  rver=$(pkg_repo_ver "$pkg" || true)
  if is_ignored "$pkg"; then
    core_held+=("${pkg}=${ver}->${rver:-?}[held]")
  else
    core_unheld+=("${pkg}=${ver}->${rver:-?}[unheld]")
  fi
done
core_parts=("held=${#core_held[@]}" "unheld=${#core_unheld[@]}")
(( ${#core_held[@]} )) && core_parts+=("${core_held[@]}")
(( ${#core_unheld[@]} )) && core_parts+=("${core_unheld[@]}")
echo "omarchy_core: INFO (${core_parts[*]})"

m5_display_env_present=0
[[ -x $display_env ]] && m5_display_env_present=1
sddm_wrapper_present=0
[[ -r $sddm_display_conf ]] && grep -q 'start-hyprland-m5' "$sddm_display_conf" 2>/dev/null && sddm_wrapper_present=1

greetd_m5_ready=0
greetd_source_profile=1
if [[ -r $greetd_dir/config.toml ]] && grep -Eq '^[[:space:]]*source_profile[[:space:]]*=[[:space:]]*false([[:space:]]|#|$)' "$greetd_dir/config.toml" 2>/dev/null; then
  greetd_source_profile=0
fi
if [[ -d $greetd_dir ]] && grep -rqE 'WLR_DRM_DEVICES|aurora-m5-display-env|start-hyprland-m5' "$greetd_dir" 2>/dev/null; then
  greetd_m5_ready=1
elif (( greetd_source_profile )) && [[ -d $profile_dir ]]; then
  for pfile in "$profile_dir"/*.sh; do
    [[ -r $pfile ]] || continue
    if grep -qE 'aurora-m5-display-env|AQ_DRM_DEVICES' "$pfile" 2>/dev/null; then
      greetd_m5_ready=1
      break
    fi
  done
fi

repo_omarchy_deps=$(pkg_info_field -Si omarchy "Depends On" || true)
repo_uses_greetd=0
if [[ " $repo_omarchy_deps " == *" greetd "* ]]; then
  repo_uses_greetd=1
fi

if (( m5_display_env_present && repo_uses_greetd )) && ! is_ignored omarchy && (( ! greetd_m5_ready )); then
  if (( require_greetd_ready )); then
    echo "greetd_m5_display: FAIL (omarchy is unheld and migrates SDDM->greetd/sway, but no M5 two-card DCP env wrapper found in $greetd_dir)"
    issues=$((issues + 1))
  else
    echo "greetd_m5_display: WARN (omarchy is unheld and migrates SDDM->greetd/sway; SDDM wrapper=$sddm_wrapper_present, greetd M5 wrapper=absent in $greetd_dir)"
    warnings=$((warnings + 1))
  fi
else
  echo "greetd_m5_display: PASS (omarchy_held=$(is_ignored omarchy && echo yes || echo no) sddm_wrapper=$sddm_wrapper_present greetd_m5_ready=$greetd_m5_ready)"
fi

# 5. pacman -Sup simulation + omarchy-aurora-firmware file-overlap check
if (( skip_pacman_sim )); then
  echo "pacman_sim: INFO (skipped)"
else
  sim_out=""
  sim_rc=0
  sim_out=$("$pacman_cmd" --config "$pacman_conf" -Sup 2>&1) || sim_rc=$?
  if (( sim_rc == 0 )); then
    pkg_count=$(printf '%s\n' "$sim_out" | grep -cE '^https?://|^file://|\.pkg\.tar' || true)
    echo "pacman_sim: PASS (transaction resolves cleanly; pending_packages=$pkg_count)"
    overlap_issues=()
    if [[ -e $avd_fw_file ]] && printf '%s\n' "$sim_out" | grep -q '/avd-fw-'; then
      overlap_issues+=("avd-fw(overlaps:$avd_fw_file)")
      add_hold_unique avd-fw
    fi
    if [[ -e $j714_ucm_file ]] && printf '%s\n' "$sim_out" | grep -q '/alsa-ucm-conf-aurora-'; then
      overlap_issues+=("alsa-ucm-conf-aurora(overlaps:$j714_ucm_file)")
      add_hold_unique alsa-ucm-conf-aurora
      if [[ -n $(pkg_installed_ver aurora-audio || true) ]] && ! is_ignored aurora-audio; then
        overlap_issues+=("aurora-audio(depends-on:alsa-ucm-conf-aurora)")
        add_hold_unique aurora-audio
      fi
    fi
    if (( ${#overlap_issues[@]} > 0 )); then
      echo "firmware_file_overlap: FAIL (${overlap_issues[*]})"
      issues=$((issues + 1))
    else
      echo "firmware_file_overlap: PASS (no queued package overlaps omarchy-aurora-firmware files)"
    fi
  else
    first_err=$(printf '%s\n' "$sim_out" | grep -m1 -E '^error:|^::' || printf '%s\n' "$sim_out" | head -n1)
    echo "pacman_sim: FAIL (exit=$sim_rc; $first_err)"
    issues=$((issues + 1))
  fi
fi

if (( print_fix && ${#add_holds[@]} > 0 )); then
  holds_str="${add_holds[*]}"
  if grep -qE '^[[:space:]]*IgnorePkg[[:space:]]*=' "$pacman_conf"; then
    edit_cmd="sudo sed -i '/^[[:space:]]*IgnorePkg[[:space:]]*=/ s/\$/ $holds_str/' $pacman_conf"
  else
    edit_cmd="sudo sed -i '/^\[options\]/a IgnorePkg = $holds_str' $pacman_conf"
  fi
  cat <<EOF

# Suggested remediation (backup, add missing IgnorePkg holds, verify, then update):
sudo cp $pacman_conf ${pacman_conf}.bak-j714s
$edit_cmd
grep '^IgnorePkg' $pacman_conf
bash tools/j714s-upgrade-check.sh
omarchy update
# Undo:
# sudo cp ${pacman_conf}.bak-j714s $pacman_conf
EOF
fi

if (( issues == 0 )); then
  echo "result: PASS (0 issues, $warnings warnings)"
  exit 0
else
  echo "result: FAIL ($issues issues, $warnings warnings)"
  exit 1
fi
