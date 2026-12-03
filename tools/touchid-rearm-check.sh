#!/bin/bash
# Read-only diagnostic check for Touch ID password re-arm (pam_aurora_touchid.so)
# across PAM stacks, omarchy-apply-lock durability, omarchy-mac touchid-pam
# coverage, and the aurora-touchid-rearm socket (OMS-40, JOURNEY 9.49, 9.112).
#
# Inspects:
#   - PAM module presence (/usr/lib/security/pam_aurora_touchid.so)
#   - /run/aurora-touchid-rearm.sock mode/ownership (stat only; never connects)
#     and /etc/omarchy-mac/touchid-on state
#   - PAM stacks in --pam-dir (/etc/pam.d):
#       * omarchy-lock-password (required when present)
#       * sudo, polkit-1 (required when present)
#       * greetd, login (checked when present; local root logins)
#       * system-auth (validated whenever wired; required only with
#         --require-system-auth because per-service wiring avoids sshd remote
#         re-arm and trailing-2FA bypass)
#     Validates PAM control-flag safety on every wired stack:
#       * leading '-' present (-auth) so missing module never breaks auth/logs
#       * control is 'optional' (never required/requisite/sufficient)
#       * single entry (no duplicates within a stack or via system-auth include)
#       * placed as the last auth line (no trailing auth factor after re-arm)
#       * not unreachable behind 'sufficient' password auth (pam_unix/pam_permit)
#         or '[success=done ...]'
#       * does not fall inside an earlier '[success=N ...]' jump window
#       * not exposed behind bare 'auth required pam_unix.so' without a
#         [default=die] / requisite failure guard, nor behind 'substack'
#       * for greetd, checks omarchy-login and greetd-greeter wrappers if present
#   - omarchy-apply-lock durability (whether its embedded omarchy-lock-password
#     heredoc preserves a safe -auth optional pam_aurora_touchid.so line)
#
# Usage:
#   bash tools/touchid-rearm-check.sh \
#     [--pam-dir PATH] [--module-path PATH] [--apply-lock PATH] \
#     [--touchid-pam PATH] [--socket-path PATH] [--touchid-on PATH] \
#     [--require-system-auth] [--require-login-stacks] \
#     [--require-lock-socket-user-reachable]
#
# Exit codes:
#   0  all required checks pass with zero PAM safety or durability issues
#   1  one or more missing, unsafe, or non-durable re-arm configurations found
#   2  usage error or explicit input path missing/unreadable
set -euo pipefail

pam_dir=${PAM_DIR:-/etc/pam.d}

module_path=${TOUCHID_PAM_MODULE:-/usr/lib/security/pam_aurora_touchid.so}

apply_lock_path=${APPLY_LOCK_PATH:-/usr/bin/omarchy-apply-lock}
apply_lock_explicit=0
[[ -n ${APPLY_LOCK_PATH:-} ]] && apply_lock_explicit=1

touchid_pam_path=${TOUCHID_PAM_HELPER:-/usr/lib/omarchy-mac/touchid-pam}
touchid_pam_explicit=0
[[ -n ${TOUCHID_PAM_HELPER:-} ]] && touchid_pam_explicit=1

socket_path=${REARM_SOCKET_PATH:-/run/aurora-touchid-rearm.sock}

touchid_on_path=${TOUCHID_ON_PATH:-/etc/omarchy-mac/touchid-on}

require_system_auth=0
require_login_stacks=0
require_lock_socket_user_reachable=0

usage() {
  cat >&2 <<'EOF'
usage: touchid-rearm-check.sh [--pam-dir PATH] [--module-path PATH]
         [--apply-lock PATH] [--touchid-pam PATH]
         [--socket-path PATH] [--touchid-on PATH]
         [--require-system-auth] [--require-login-stacks]
         [--require-lock-socket-user-reachable]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --pam-dir)
      (($# >= 2)) || usage
      pam_dir=$2
      shift
      ;;
    --module-path)
      (($# >= 2)) || usage
      module_path=$2
      shift
      ;;
    --apply-lock)
      (($# >= 2)) || usage
      apply_lock_path=$2
      apply_lock_explicit=1
      shift
      ;;
    --touchid-pam)
      (($# >= 2)) || usage
      touchid_pam_path=$2
      touchid_pam_explicit=1
      shift
      ;;
    --socket-path)
      (($# >= 2)) || usage
      socket_path=$2
      shift
      ;;
    --touchid-on)
      (($# >= 2)) || usage
      touchid_on_path=$2
      shift
      ;;
    --require-system-auth)
      require_system_auth=1
      ;;
    --require-login-stacks)
      require_login_stacks=1
      ;;
    --require-lock-socket-user-reachable)
      require_lock_socket_user_reachable=1
      ;;
    -h|--help)
      usage
      ;;
    *)
      usage
      ;;
  esac
  shift
done

if [[ ! -d $pam_dir || ! -r $pam_dir ]]; then
  echo "error: PAM directory not readable: $pam_dir" >&2
  exit 2
fi
if (( apply_lock_explicit )) && [[ ! -f $apply_lock_path || ! -r $apply_lock_path ]]; then
  echo "error: omarchy-apply-lock path not readable: $apply_lock_path" >&2
  exit 2
fi
if (( touchid_pam_explicit )) && [[ ! -f $touchid_pam_path || ! -r $touchid_pam_path ]]; then
  echo "error: touchid-pam helper path not readable: $touchid_pam_path" >&2
  exit 2
fi

issues=0
add_issue() {
  issues=$((issues + 1))
}

# Analyze a single PAM stack (passed on stdin) for pam_aurora_touchid.so
# presence, placement, and Linux-PAM control-flag safety.
# Prints one machine-readable summary line:
#   STATUS|REARM_COUNT|DETAILS
# where STATUS is one of: OK, MISSING, UNSAFE.
analyze_pam_stack() {
  local expected_include=${1:-}
  awk -v expected_include="$expected_include" '
    function trim(s) {
      sub(/^[[:space:]]+/, "", s)
      sub(/[[:space:]]+$/, "", s)
      return s
    }
    function parse_auth(line, idx,    rest, tok_type, tok_ctrl, tok_mod, pos, n) {
      rest = trim(line)
      # Type token (auth or -auth, case-insensitive)
      if (!match(rest, /^[[:graph:]]+/)) return
      tok_type = tolower(substr(rest, RSTART, RLENGTH))
      if (tok_type != "auth" && tok_type != "-auth") return

      rest = trim(substr(rest, RSTART + RLENGTH))
      if (rest == "") return

      # Control field: either [...] or a single keyword
      if (substr(rest, 1, 1) == "[") {
        pos = index(rest, "]")
        if (pos == 0) return
        tok_ctrl = tolower(substr(rest, 1, pos))
        rest = trim(substr(rest, pos + 1))
      } else {
        if (!match(rest, /^[[:graph:]]+/)) return
        tok_ctrl = tolower(substr(rest, RSTART, RLENGTH))
        rest = trim(substr(rest, RSTART + RLENGTH))
      }

      # Module or include target
      if (!match(rest, /^[[:graph:]]+/)) return
      tok_mod = substr(rest, RSTART, RLENGTH)
      rest = trim(substr(rest, RSTART + RLENGTH))

      auth_n++
      a_type[auth_n] = tok_type
      a_ctrl[auth_n] = tok_ctrl
      a_mod[auth_n] = tok_mod
      a_mod_lc[auth_n] = tolower(tok_mod)
      a_args[auth_n] = tolower(rest)
      a_nr[auth_n] = NR
    }
    /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
    { parse_auth($0) }
    END {
      rearm_n = 0
      rearm_idx = 0
      for (i = 1; i <= auth_n; i++) {
        if (a_mod_lc[i] ~ /(^|\/)pam_aurora_touchid\.so$/) {
          rearm_n++
          rearm_idx = i
        }
      }

      if (rearm_n == 0) {
        print "MISSING|0|pam_aurora_touchid.so not present"
        exit 0
      }

      errs = ""
      if (rearm_n > 1) {
        errs = errs (errs ? "; " : "") "duplicate pam_aurora_touchid.so entries (" rearm_n ")"
      }

      # Check every occurrence for leading "-" and optional control
      for (i = 1; i <= auth_n; i++) {
        if (a_mod_lc[i] ~ /(^|\/)pam_aurora_touchid\.so$/) {
          if (a_type[i] != "-auth") {
            errs = errs (errs ? "; " : "") "missing leading hyphen (-auth) on line " a_nr[i]
          }
          if (a_ctrl[i] != "optional") {
            errs = errs (errs ? "; " : "") "control is \"" a_ctrl[i] "\" instead of \"optional\" on line " a_nr[i]
          }
        }
      }

      # Trailing auth lines after re-arm (could bypass a later factor or run before password)
      if (rearm_idx < auth_n) {
        errs = errs (errs ? "; " : "") "auth line(s) follow pam_aurora_touchid.so (line " a_nr[rearm_idx] " is #" rearm_idx " of " auth_n ")"
      }

      # Relative success jumps [success=N ...] or [new_authtok_reqd=N ...] from earlier
      # auth lines must not jump over or be shifted by pam_aurora_touchid.so.
      for (i = 1; i < rearm_idx; i++) {
        if (substr(a_ctrl[i], 1, 1) == "[") {
          tmp = a_ctrl[i]
          while (match(tmp, /(success|new_authtok_reqd)=[0-9]+/)) {
            pair = substr(tmp, RSTART, RLENGTH)
            sub(/^[^=]+=/, "", pair)
            jump = pair + 0
            if (rearm_idx <= i + jump) {
              errs = errs (errs ? "; " : "") "sits inside success jump window of " a_mod[i] " (line " a_nr[i] ")"
              break
            }
            tmp = substr(tmp, RSTART + RLENGTH)
          }
        }
      }

      # Check whether an earlier sufficient/done password verifier short-circuits before re-arm.
      # Note: sufficient pam_fprintd.so or pam_u2f.so before system-auth is intentional
      # (biometric/token success must skip password and re-arm). Only password/permit
      # short-circuits (pam_unix, pam_systemd_home, pam_permit) make re-arm unreachable.
      has_include_before = 0
      has_substack_before = 0
      has_unix_before = 0
      has_die_guard = 0
      expected_include_found = 0
      for (i = 1; i < rearm_idx; i++) {
        if (a_ctrl[i] == "include") {
          has_include_before = 1
          if (expected_include != "" && a_mod_lc[i] == tolower(expected_include)) {
            expected_include_found = 1
          }
        }
        if (a_ctrl[i] == "substack") {
          has_substack_before = 1
        }
        if (a_mod_lc[i] ~ /(^|\/)pam_unix\.so$/) {
          has_unix_before = 1
          if (a_ctrl[i] == "sufficient" || a_ctrl[i] ~ /success=done/) {
            errs = errs (errs ? "; " : "") "unreachable on password success after " a_ctrl[i] " " a_mod[i] " (line " a_nr[i] ")"
          }
          if (a_ctrl[i] == "requisite" || a_ctrl[i] ~ /default=die/ || a_ctrl[i] ~ /auth_err=die/) {
            has_die_guard = 1
          }
        }
        if (a_mod_lc[i] ~ /(^|\/)pam_permit\.so$/ && (a_ctrl[i] == "sufficient" || a_ctrl[i] ~ /success=done/)) {
          errs = errs (errs ? "; " : "") "unreachable after " a_ctrl[i] " pam_permit.so (line " a_nr[i] ")"
        }
        if (a_mod_lc[i] ~ /(^|\/)pam_faillock\.so$/ && a_args[i] ~ /authfail/ && a_ctrl[i] ~ /default=die/) {
          has_die_guard = 1
        }
        if (a_mod_lc[i] ~ /(^|\/)pam_deny\.so$/ && (a_ctrl[i] == "requisite" || a_ctrl[i] ~ /default=die/)) {
          has_die_guard = 1
        }
      }

      if (!has_include_before && !has_unix_before && !has_substack_before) {
        errs = errs (errs ? "; " : "") "no password module or include precedes pam_aurora_touchid.so"
      }
      if (has_substack_before && !has_include_before && !has_unix_before) {
        errs = errs (errs ? "; " : "") "follows substack (default=die inside substack does not skip pam_aurora_touchid.so on failure)"
      }
      if (has_unix_before && !has_include_before && !has_die_guard) {
        errs = errs (errs ? "; " : "") "follows pam_unix.so without a [default=die]/requisite failure guard"
      }
      if (expected_include != "" && !expected_include_found && !has_unix_before) {
        errs = errs (errs ? "; " : "") "does not follow auth include " expected_include
      }

      # For explicit Arch/Omarchy system-auth/omarchy-lock-password jump stacks, verify
      # pam_systemd_home [success=2] and pam_unix [success=1] still land on pam_permit.so.
      homed_i = 0; unix_i = 0; permit_i = 0
      for (i = 1; i <= auth_n; i++) {
        if (a_mod_lc[i] ~ /(^|\/)pam_systemd_home\.so$/ && a_ctrl[i] ~ /success=2/) homed_i = i
        if (a_mod_lc[i] ~ /(^|\/)pam_unix\.so$/ && a_ctrl[i] ~ /success=1/) unix_i = i
        if (a_mod_lc[i] ~ /(^|\/)pam_permit\.so$/) permit_i = i
      }
      if (unix_i > 0 && permit_i > 0 && permit_i != unix_i + 2) {
        errs = errs (errs ? "; " : "") "pam_unix.so [success=1] jump no longer lands on pam_permit.so"
      }
      if (homed_i > 0 && permit_i > 0 && permit_i != homed_i + 3) {
        errs = errs (errs ? "; " : "") "pam_systemd_home.so [success=2] jump no longer lands on pam_permit.so"
      }

      if (errs != "") {
        print "UNSAFE|" rearm_n "|" errs
      } else {
        print "OK|" rearm_n "|last auth line (#" rearm_idx " of " auth_n ", -auth optional)"
      }
    }
  '
}

# Check whether a stack includes a given target as its single last auth line
# (used to check wrapper stacks like omarchy-login -> greetd, or inheritance via system-auth).
stack_ends_with_include() {
  local file=$1 target=$2
  [[ -f $file && ! -L $file && -r $file ]] || return 1
  awk -v target="$(printf '%s' "$target" | tr '[:upper:]' '[:lower:]')" '
    /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
    {
      line = tolower($0)
      sub(/^[[:space:]]+/, "", line)
      if (line ~ /^-?auth[[:space:]]/) {
        last = NR
        if (line ~ ("^auth[[:space:]]+include[[:space:]]+" target "[[:space:]]*$")) {
          inc++
          at = NR
        }
      }
    }
    END { exit !(inc == 1 && last == at) }
  ' "$file"
}

# 1. Module check
if [[ -f $module_path && -r $module_path ]]; then
  printf 'module: PASS (%s)\n' "$module_path"
else
  printf 'module: FAIL (missing or unreadable: %s)\n' "$module_path"
  add_issue
fi

# 2. Socket & Touch ID opt-in check (stat only; never opens/connects to socket)
touchid_on=absent
[[ -e $touchid_on_path ]] && touchid_on=present
if [[ -S $socket_path || -e $socket_path ]]; then
  sock_stat=$(stat -c '%a %u' "$socket_path" 2>/dev/null || echo "unknown unknown")
  sock_mode=${sock_stat%% *}
  sock_uid=${sock_stat#* }
  if [[ $sock_mode == "600" && $sock_uid == "0" ]]; then
    sock_scope="root-only"
  elif [[ $sock_mode == "600" ]]; then
    sock_scope="owner-only"
  elif [[ $sock_mode == "666" || $sock_mode == "660" ]]; then
    sock_scope="shared"
  else
    sock_scope="mode-$sock_mode"
  fi
  printf 'socket: INFO (present=yes mode=%s owner_uid=%s scope=%s touchid_on=%s)\n' \
    "$sock_mode" "$sock_uid" "$sock_scope" "$touchid_on"
  if [[ $sock_scope == "root-only" || $sock_scope == "owner-only" ]]; then
    printf 'lock_socket_note: %s socket (0%s); sudo/polkit-1/greetd/login (uid 0) can reach a root socket, while unprivileged lock-screen PAM cannot until delegated to a root helper or faillock-guarded user access\n' \
      "$sock_scope" "$sock_mode"
    if (( require_lock_socket_user_reachable )); then
      printf 'socket_user_access: FAIL (socket is %s 0%s)\n' "$sock_scope" "$sock_mode"
      add_issue
    fi
  fi
else
  if [[ $touchid_on == "present" ]] || (( require_lock_socket_user_reachable )); then
    printf 'socket: FAIL (missing: %s; touchid_on=%s)\n' "$socket_path" "$touchid_on"
    add_issue
  else
    printf 'socket: INFO (present=no touchid_on=%s)\n' "$touchid_on"
  fi
fi

# 3. Inspect system-auth first so we know if per-service stacks inherit or duplicate it
checked_stacks=0
sysauth_file=$pam_dir/system-auth
sysauth_state=ABSENT
if [[ -f $sysauth_file && -r $sysauth_file ]]; then
  checked_stacks=$((checked_stacks + 1))
  IFS='|' read -r sysauth_state _ sysauth_detail < <(analyze_pam_stack "" <"$sysauth_file")
  case $sysauth_state in
    OK)
      printf 'pam[system-auth]: PASS (%s; note: remote sshd/system-remote-login also inherit system-auth)\n' "$sysauth_detail"
      ;;
    UNSAFE)
      printf 'pam[system-auth]: FAIL (%s)\n' "$sysauth_detail"
      add_issue
      ;;
    MISSING)
      if (( require_system_auth )); then
        printf 'pam[system-auth]: FAIL (%s)\n' "$sysauth_detail"
        add_issue
      else
        printf 'pam[system-auth]: INFO (not wired; per-service wiring on sudo/polkit-1/greetd/login avoids sshd remote re-arm and trailing-2FA bypass)\n'
      fi
      ;;
  esac
elif (( require_system_auth )); then
  printf 'pam[system-auth]: FAIL (file absent: %s)\n' "$sysauth_file"
  add_issue
else
  printf 'pam[system-auth]: INFO (absent)\n'
fi

# Helper to check a per-service PAM stack
check_service_stack() {
  local service=$1 expected_include=$2 required_if_missing=$3 inherits_sysauth=$4
  local file=$pam_dir/$service
  local state detail

  if [[ -L $file ]]; then
    printf 'pam[%s]: INFO (symlink skipped)\n' "$service"
    return 0
  fi
  if [[ ! -f $file || ! -r $file ]]; then
    if (( required_if_missing )); then
      printf 'pam[%s]: FAIL (file absent: %s)\n' "$service" "$file"
      add_issue
    else
      printf 'pam[%s]: INFO (absent)\n' "$service"
    fi
    return 0
  fi

  checked_stacks=$((checked_stacks + 1))
  IFS='|' read -r state _ detail < <(analyze_pam_stack "$expected_include" <"$file")
  case $state in
    OK)
      if [[ $inherits_sysauth == "1" && $sysauth_state == "OK" ]]; then
        printf 'pam[%s]: FAIL (duplicates pam_aurora_touchid.so already present in system-auth)\n' "$service"
        add_issue
        return 0
      fi
      if [[ $service == "greetd" ]]; then
        local wrapper
        for wrapper in omarchy-login greetd-greeter; do
          if [[ -e $pam_dir/$wrapper || -L $pam_dir/$wrapper ]]; then
            if ! stack_ends_with_include "$pam_dir/$wrapper" greetd; then
              printf 'pam[greetd]: FAIL (wrapper %s has auth lines outside "auth include greetd" or is a symlink)\n' "$wrapper"
              add_issue
              return 0
            fi
          fi
        done
      fi
      printf 'pam[%s]: PASS (%s)\n' "$service" "$detail"
      ;;
    UNSAFE)
      printf 'pam[%s]: FAIL (%s)\n' "$service" "$detail"
      add_issue
      ;;
    MISSING)
      if [[ $inherits_sysauth == "1" && $sysauth_state == "OK" ]] &&
        [[ -n $expected_include ]] && stack_ends_with_include "$file" "$expected_include"; then
        printf 'pam[%s]: PASS (inherits safe pam_aurora_touchid.so via auth include %s -> system-auth)\n' \
          "$service" "$expected_include"
      else
        printf 'pam[%s]: FAIL (%s)\n' "$service" "$detail"
        add_issue
      fi
      ;;
  esac
}

# sudo, polkit-1, omarchy-lock-password, greetd, login
check_service_stack "sudo" "system-auth" 0 1
check_service_stack "polkit-1" "system-auth" 0 1
check_service_stack "greetd" "system-local-login" "$require_login_stacks" 1
check_service_stack "login" "system-local-login" "$require_login_stacks" 1
check_service_stack "omarchy-lock-password" "" 0 0

if (( checked_stacks == 0 )); then
  printf 'pam: FAIL (no known PAM stacks found in %s)\n' "$pam_dir"
  add_issue
fi

# 4. omarchy-apply-lock durability check
if [[ -f $apply_lock_path && -r $apply_lock_path ]]; then
  embedded=$(awk '
    /tee[[:space:]]+\/etc\/pam\.d\/omarchy-lock-password/ { inside = 1; next }
    inside && /^[[:space:]]*EOF[[:space:]]*$/ { exit }
    inside { print }
  ' "$apply_lock_path")
  if [[ -z $embedded ]]; then
    printf 'apply_lock_durability: FAIL (could not locate embedded omarchy-lock-password heredoc in %s)\n' "$apply_lock_path"
    add_issue
  else
    IFS='|' read -r al_state _ al_detail < <(analyze_pam_stack "" <<<"$embedded")
    case $al_state in
      OK)
        printf 'apply_lock_durability: PASS (%s preserves safe -auth optional pam_aurora_touchid.so)\n' "$apply_lock_path"
        ;;
      MISSING)
        printf 'apply_lock_durability: FAIL (%s overwrites /etc/pam.d/omarchy-lock-password without pam_aurora_touchid.so)\n' "$apply_lock_path"
        add_issue
        ;;
      UNSAFE)
        printf 'apply_lock_durability: FAIL (%s writes unsafe pam_aurora_touchid.so: %s)\n' "$apply_lock_path" "$al_detail"
        add_issue
        ;;
    esac
  fi
else
  printf 'apply_lock_durability: INFO (omarchy-apply-lock absent: %s)\n' "$apply_lock_path"
fi

# 5. omarchy-mac touchid-pam coverage (informational)
if [[ -f $touchid_pam_path && -r $touchid_pam_path ]]; then
  managed=$(awk '
    /for[[:space:]]+(service|spec)[[:space:]]+in[[:space:]]+/ {
      sub(/^.*in[[:space:]]+/, "")
      sub(/;.*$/, "")
      print
      exit
    }
  ' "$touchid_pam_path")
  printf 'touchid_pam_helper: INFO (path=%s managed="%s")\n' "$touchid_pam_path" "${managed:-unknown}"
fi

if (( issues == 0 )); then
  printf 'result: PASS (0 issues)\n'
  exit 0
else
  printf 'result: FAIL (%d issues)\n' "$issues"
  exit 1
fi
