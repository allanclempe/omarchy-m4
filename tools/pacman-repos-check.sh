#!/bin/bash
# Read-only diagnostic check for Omarchy Mac pacman repository configuration
# and omarchy-m-test / lab test retired [asahi-alarm] handling (OMS-67, JOURNEY 9.116).
#
# Never runs sudo, never modifies /etc/pacman.conf or installed packages, and
# never prints Server/Include URLs, mirrorlists, credentials, or comments.
#
# Usage:
#   bash tools/pacman-repos-check.sh \
#     [--pacman-conf PATH] [--pacman-conf-bin PATH] [--drop-done PATH] \
#     [--pkg-dir PATH ...] [--repos-only] [--require-cli-fix] \
#     [--forbid-asahi-alarm]
#
# Exit codes:
#   0  all required checks pass
#   1  one or more required checks failed
#   2  usage error
set -euo pipefail

pacman_conf=${PACMAN_CONF:-/etc/pacman.conf}
pacman_conf_bin=${PACMAN_CONF_BIN:-pacman-conf}
drop_done_path=${ASAHI_ALARM_DROP_DONE:-/var/lib/omarchy/mac-drop-asahi-alarm/done}
repos_only=0
require_cli_fix=0
forbid_asahi_alarm=0
declare -a pkg_dirs=()

usage() {
  cat >&2 <<'EOF'
usage: pacman-repos-check.sh [--pacman-conf PATH] [--pacman-conf-bin PATH]
         [--drop-done PATH] [--pkg-dir PATH ...] [--repos-only]
         [--require-cli-fix] [--forbid-asahi-alarm]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --pacman-conf)
      (($# >= 2)) || usage
      pacman_conf=$2
      shift
      ;;
    --pacman-conf-bin)
      (($# >= 2)) || usage
      pacman_conf_bin=$2
      shift
      ;;
    --drop-done)
      (($# >= 2)) || usage
      drop_done_path=$2
      shift
      ;;
    --pkg-dir)
      (($# >= 2)) || usage
      pkg_dirs+=("$2")
      shift
      ;;
    --repos-only)
      repos_only=1
      ;;
    --require-cli-fix)
      require_cli_fix=1
      ;;
    --forbid-asahi-alarm)
      forbid_asahi_alarm=1
      ;;
    -h|--help)
      usage
      ;;
    *)
      printf 'unknown option: %s\n' "$1" >&2
      usage
      ;;
  esac
  shift
done

issues=0

# Parse only [section] headers (excluding [options]) when pacman-conf is unavailable.
# Never reads or outputs Server/Include directives or comments.
parse_pacman_conf_headers() {
  awk '
    {
      line = $0
      sub(/#.*$/, "", line)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      if (line ~ /^\[[^][[:space:]]+\]$/) {
        name = substr(line, 2, length(line) - 2)
        if (name != "options") print name
      }
    }
  ' "$1"
}

join_comma() {
  local IFS=,
  printf '%s' "$*"
}

# --- 1. /etc/pacman.conf repository check ---
declare -a repos=()
repo_source="none"
repo_read_ok=0
repo_read_err=""

if [[ ! -r $pacman_conf ]]; then
  repo_read_err="unreadable_pacman_conf"
elif [[ -n $pacman_conf_bin && $pacman_conf_bin != "none" ]] && command -v "$pacman_conf_bin" >/dev/null 2>&1; then
  repo_source="pacman-conf"
  pc_rc=0
  pc_out=$("$pacman_conf_bin" --config "$pacman_conf" --repo-list 2>/dev/null) || pc_rc=$?
  if (( pc_rc != 0 )); then
    repo_read_err="pacman_conf_rc_${pc_rc}"
  else
    while IFS= read -r line; do
      line=$(printf '%s' "$line" | awk '{ gsub(/^[[:space:]]+|[[:space:]]+$/, ""); print }')
      [[ -n $line ]] && repos+=("$line")
    done <<<"$pc_out"
    repo_read_ok=1
  fi
else
  repo_source="header-parse"
  while IFS= read -r line; do
    [[ -n $line ]] && repos+=("$line")
  done < <(parse_pacman_conf_headers "$pacman_conf")
  repo_read_ok=1
fi

drop_done_str="no"
[[ -e $drop_done_path ]] && drop_done_str="yes"

if (( ! repo_read_ok )); then
  printf 'pacman_repos: FAIL (path=%s source=%s reason=%s)\n' "$pacman_conf" "$repo_source" "$repo_read_err"
  issues=$((issues + 1))
else
  omarchy_idx=-1
  core_idx=-1
  extra_idx=-1
  alarm_idx=-1
  has_asahi_alarm=0
  has_aurora=0

  for i in "${!repos[@]}"; do
    case ${repos[$i]} in
      omarchy) (( omarchy_idx < 0 )) && omarchy_idx=$i ;;
      core) (( core_idx < 0 )) && core_idx=$i ;;
      extra) (( extra_idx < 0 )) && extra_idx=$i ;;
      alarm) (( alarm_idx < 0 )) && alarm_idx=$i ;;
      asahi-alarm) has_asahi_alarm=1 ;;
      aurora) has_aurora=1 ;;
    esac
  done

  declare -a missing=()
  (( omarchy_idx < 0 )) && missing+=("omarchy")
  (( core_idx < 0 )) && missing+=("core")
  (( extra_idx < 0 )) && missing+=("extra")
  (( alarm_idx < 0 )) && missing+=("alarm")

  repos_csv="none"
  (( ${#repos[@]} > 0 )) && repos_csv=$(join_comma "${repos[@]}")

  extra_fields=""
  (( has_aurora )) && extra_fields+=" aurora=present"

  if (( ${#missing[@]} > 0 )); then
    printf 'pacman_repos: FAIL (source=%s repos=%s missing=%s reason=missing_required_repos%s)\n' \
      "$repo_source" "$repos_csv" "$(join_comma "${missing[@]}")" "$extra_fields"
    issues=$((issues + 1))
  elif (( omarchy_idx > core_idx || omarchy_idx > extra_idx || omarchy_idx > alarm_idx )); then
    printf 'pacman_repos: FAIL (source=%s repos=%s omarchy_first_over_alarm=no reason=omarchy_after_base_repos%s)\n' \
      "$repo_source" "$repos_csv" "$extra_fields"
    issues=$((issues + 1))
  else
    printf 'pacman_repos: PASS (source=%s repos=%s omarchy_first_over_alarm=yes%s)\n' \
      "$repo_source" "$repos_csv" "$extra_fields"
  fi

  if (( has_asahi_alarm )); then
    asahi_state="cleanup_pending"
    [[ $drop_done_str == "yes" ]] && asahi_state="returned_after_cleanup"
    if (( forbid_asahi_alarm )); then
      printf 'retired_repo: FAIL (repo=asahi-alarm state=%s drop_done=%s)\n' "$asahi_state" "$drop_done_str"
      issues=$((issues + 1))
    else
      printf 'retired_repo: WARN (repo=asahi-alarm state=%s drop_done=%s)\n' "$asahi_state" "$drop_done_str"
    fi
  else
    printf 'retired_repo: PASS (repo=asahi-alarm state=absent drop_done=%s)\n' "$drop_done_str"
  fi
fi

# --- 2. Installed omarchy_m_test / lab test engine checks ---
if (( ${#pkg_dirs[@]} == 0 )); then
  if [[ -n ${OMARCHY_M_TEST_PKG_DIR:-} ]]; then
    pkg_dirs+=("$OMARCHY_M_TEST_PKG_DIR")
  else
    home_dir=${HOME:-/root}
    shopt -s nullglob
    for d in "$home_dir"/.local/share/lab/engine/*/omarchy-m-test/omarchy_m_test; do
      [[ -d $d ]] && pkg_dirs+=("$d")
    done
    shopt -u nullglob
    if [[ -d "$home_dir/.local/share/omarchy-m-test/omarchy_m_test" ]]; then
      pkg_dirs+=("$home_dir/.local/share/omarchy-m-test/omarchy_m_test")
    fi
  fi
fi

check_mac_check_demands_asahi() {
  local path=$1
  [[ -r $path ]] || { printf 'missing'; return 0; }
  awk '
    BEGIN { saw_loop = 0; demands_asahi = 0 }
    /^[[:space:]]*for[[:space:]]+repo[[:space:]]+in[[:space:]]+/ {
      line = $0
      sub(/#.*$/, "", line)
      saw_loop = 1
      if (line ~ /(^|[[:space:]])asahi-alarm([[:space:];]|$)/) {
        demands_asahi = 1
      }
    }
    END {
      if (!saw_loop) {
        print "unrecognized"
      } else if (demands_asahi) {
        print "demands_asahi_alarm"
      } else {
        print "ok"
      }
    }
  ' "$path"
}

check_scripts_py_drops_asahi() {
  local path=$1
  [[ -r $path ]] || { printf 'missing'; return 0; }
  awk '
    BEGIN { has_retired = 0; has_fn = 0; has_call = 0; in_mac_check = 0 }
    /^[[:space:]]*def mac_check\(/ { in_mac_check = 1; next }
    in_mac_check && /^def / { in_mac_check = 0 }
    {
      line = $0
      sub(/#.*$/, "", line)
      if (line ~ /RETIRED_REPO[[:space:]]*=[[:space:]]*["'\'']asahi-alarm["'\'']/) has_retired = 1
      if (line ~ /^[[:space:]]*def _repos\(/) has_fn = 1
      if (in_mac_check && line ~ /_repos\(/) has_call = 1
    }
    END {
      if (has_retired && has_fn && has_call) {
        print "ok"
      } else {
        print "unpatched"
      }
    }
  ' "$path"
}

emit_cli_status() {
  local state=$1 detail=$2
  if [[ $state == "ok" ]]; then
    printf 'omarchy_m_test: PASS (%s)\n' "$detail"
  elif (( repos_only && ! require_cli_fix )); then
    printf 'omarchy_m_test: INFO (%s repos_only=yes)\n' "$detail"
  else
    printf 'omarchy_m_test: FAIL (%s)\n' "$detail"
    issues=$((issues + 1))
  fi
}

if (( ${#pkg_dirs[@]} == 0 )); then
  if (( require_cli_fix )); then
    printf 'omarchy_m_test: FAIL (missing=no_installed_package_dir_found)\n'
    issues=$((issues + 1))
  else
    printf 'omarchy_m_test: INFO (missing=no_installed_package_dir_found)\n'
  fi
else
  for dir in "${pkg_dirs[@]}"; do
    scripts_path="$dir/scripts.py"
    mac_check_path="$dir/vendor/omarchy-mac/mac-check"

    scripts_state=$(check_scripts_py_drops_asahi "$scripts_path")
    mc_state=$(check_mac_check_demands_asahi "$mac_check_path")

    if [[ $scripts_state == "ok" ]]; then
      emit_cli_status "ok" "path=$dir handler=scripts_py_repos_filter mac_check=$mc_state"
    elif [[ $mc_state == "ok" ]]; then
      emit_cli_status "ok" "path=$dir handler=vendored_mac_check_updated scripts_py=$scripts_state"
    elif [[ $scripts_state == "missing" && $mc_state == "missing" ]]; then
      emit_cli_status "missing" "path=$dir reason=missing_scripts_and_mac_check"
    else
      emit_cli_status "demands_asahi_alarm" "path=$dir mac_check=$mc_state scripts_py=$scripts_state reason=demands_retired_asahi_alarm"
    fi
  done
fi

if (( issues == 0 )); then
  printf 'result: PASS (0 issues)\n'
  exit 0
else
  printf 'result: FAIL (%d issues)\n' "$issues"
  exit 1
fi
