#!/bin/bash
# Host unit tests for tools/pacman-repos-check.sh (OMS-67, JOURNEY 9.116).
# Plain Bash, runs on Linux without root or host writes.
set -euo pipefail

REPO_ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
CHECK="$REPO_ROOT/tools/pacman-repos-check.sh"

pass=0
fail=0

assert_eq() {
  local name=$1 want=$2 got=$3
  if [[ $want == "$got" ]]; then
    pass=$((pass + 1))
  else
    printf 'FAIL: %s: expected %q, got %q\n' "$name" "$want" "$got" >&2
    fail=$((fail + 1))
  fi
}

assert_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ $haystack == *"$needle"* ]]; then
    pass=$((pass + 1))
  else
    printf 'FAIL: %s: expected output to contain %q\n--- output ---\n%s\n' "$name" "$needle" "$haystack" >&2
    fail=$((fail + 1))
  fi
}

assert_not_contains() {
  local name=$1 needle=$2 haystack=$3
  if [[ $haystack != *"$needle"* ]]; then
    pass=$((pass + 1))
  else
    printf 'FAIL: %s: did not expect output to contain %q\n--- output ---\n%s\n' "$name" "$needle" "$haystack" >&2
    fail=$((fail + 1))
  fi
}

run_check() {
  local rc=0
  out=$(bash "$CHECK" "$@" 2>&1) || rc=$?
  last_rc=$rc
  last_out=$out
}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

make_pacman_conf_stub() {
  local path=$1 mode=$2
  shift 2
  local body="$*"
  cat >"$path" <<SH
#!/bin/bash
if [[ '$mode' == "fail" ]]; then
  printf 'error: private mirror https://secret.example.invalid/token123 unreachable\n' >&2
  exit 1
fi
for r in $body; do
  printf '%s\n' "\$r"
done
exit 0
SH
  chmod +x "$path"
}

make_pkg_dir() {
  local dir=$1 mc_mode=$2 scripts_mode=$3
  mkdir -p "$dir/vendor/omarchy-mac"
  case $mc_mode in
    demands_asahi)
      cat >"$dir/vendor/omarchy-mac/mac-check" <<'SH'
#!/bin/bash
repos=$(pacman-conf --repo-list 2>/dev/null)
missing=()
for repo in core extra alarm asahi-alarm; do
  grep -qx -- "$repo" <<<"$repos" || missing+=("[$repo]")
done
SH
      ;;
    updated)
      cat >"$dir/vendor/omarchy-mac/mac-check" <<'SH'
#!/bin/bash
repos=$(pacman-conf --repo-list 2>/dev/null)
missing=()
for repo in core extra alarm; do
  grep -qx -- "$repo" <<<"$repos" || missing+=("[$repo]")
done
SH
      ;;
    missing)
      ;;
  esac

  case $scripts_mode in
    patched)
      cat >"$dir/scripts.py" <<'PY'
RETIRED_REPO = "asahi-alarm"
REQUIRED_REPOS = ("core", "extra", "alarm")

def _repos(host, lines):
    return lines

def mac_check(host):
    found = {}
    if "repos" in found:
        found["repos"] = _repos(host, found["repos"])
    return found
PY
      ;;
    unpatched)
      cat >"$dir/scripts.py" <<'PY'
def mac_check(host):
    found = {}
    if "boot-check" in found:
        found["boot-check"] = found["boot-check"]
    return found
PY
      ;;
    commented)
      cat >"$dir/scripts.py" <<'PY'
# RETIRED_REPO = "asahi-alarm"
# def _repos(host, lines):
def mac_check(host):
    # _repos(host, found["repos"])
    return {}
PY
      ;;
    missing)
      ;;
  esac
}

# --- Fixture 1: Healthy current Omarchy Mac with patched omarchy_m_test + privacy guard ---
f1="$tmp/f1"
mkdir -p "$f1/bin"
cat >"$f1/pacman.conf" <<'CONF'
# Private comment: https://internal.corp.invalid/secret-token
[options]
HoldPkg = pacman glibc

[omarchy]
Server = https://private-mirror.example.invalid/secret-edge/$arch

[core]
Server = https://user:supersecret@mirror.home.invalid/$arch/$repo

[extra]
Include = /etc/pacman.d/private-mirrorlist

[alarm]
Include = /etc/pacman.d/private-mirrorlist
CONF
: >"$f1/done"
make_pacman_conf_stub "$f1/bin/pacman-conf" ok omarchy core extra alarm
make_pkg_dir "$f1/pkg" demands_asahi patched

run_check \
  --pacman-conf "$f1/pacman.conf" \
  --pacman-conf-bin "$f1/bin/pacman-conf" \
  --drop-done "$f1/done" \
  --pkg-dir "$f1/pkg" \
  --require-cli-fix \
  --forbid-asahi-alarm

assert_eq "healthy current install exits 0" "0" "$last_rc"
assert_contains "healthy repos pass" "pacman_repos: PASS (source=pacman-conf repos=omarchy,core,extra,alarm omarchy_first_over_alarm=yes)" "$last_out"
assert_contains "healthy retired repo absent with drop_done=yes" "retired_repo: PASS (repo=asahi-alarm state=absent drop_done=yes)" "$last_out"
assert_contains "healthy patched scripts.py passes" "omarchy_m_test: PASS (path=$f1/pkg handler=scripts_py_repos_filter mac_check=demands_asahi_alarm)" "$last_out"
assert_contains "healthy summary" "result: PASS (0 issues)" "$last_out"
assert_not_contains "never leaks Server URL" "private-mirror.example.invalid" "$last_out"
assert_not_contains "never leaks credentials" "supersecret" "$last_out"
assert_not_contains "never leaks comment URL" "internal.corp.invalid" "$last_out"
assert_not_contains "never leaks Include path" "private-mirrorlist" "$last_out"

# --- Fixture 2: Header-parse fallback when pacman-conf binary is unavailable (still zero URL leakage) ---
run_check \
  --pacman-conf "$f1/pacman.conf" \
  --pacman-conf-bin none \
  --drop-done "$f1/done" \
  --pkg-dir "$f1/pkg"

assert_eq "header-parse fallback exits 0" "0" "$last_rc"
assert_contains "header-parse source reported" "pacman_repos: PASS (source=header-parse repos=omarchy,core,extra,alarm omarchy_first_over_alarm=yes)" "$last_out"
assert_not_contains "header-parse never leaks Server URL" "private-mirror.example.invalid" "$last_out"
assert_not_contains "header-parse never leaks credentials" "supersecret" "$last_out"

# --- Fixture 3: Optional [aurora] ahead of [omarchy] passes ---
f3="$tmp/f3"
mkdir -p "$f3/bin"
printf '[options]\n[aurora]\n[omarchy]\n[core]\n[extra]\n[alarm]\n' >"$f3/pacman.conf"
make_pacman_conf_stub "$f3/bin/pacman-conf" ok aurora omarchy core extra alarm
make_pkg_dir "$f3/pkg" updated unpatched

run_check \
  --pacman-conf "$f3/pacman.conf" \
  --pacman-conf-bin "$f3/bin/pacman-conf" \
  --drop-done "$f3/no-done" \
  --pkg-dir "$f3/pkg" \
  --require-cli-fix

assert_eq "aurora ahead of omarchy exits 0" "0" "$last_rc"
assert_contains "aurora reported and omarchy precedes alarm repos" \
  "pacman_repos: PASS (source=pacman-conf repos=aurora,omarchy,core,extra,alarm omarchy_first_over_alarm=yes aurora=present)" "$last_out"
assert_contains "drop_done=no reported when marker absent" "retired_repo: PASS (repo=asahi-alarm state=absent drop_done=no)" "$last_out"
assert_contains "updated vendored mac-check passes even without scripts.py filter" \
  "omarchy_m_test: PASS (path=$f3/pkg handler=vendored_mac_check_updated scripts_py=unpatched)" "$last_out"

# --- Fixture 4: Older install with [asahi-alarm] still configured (WARN by default, FAIL with --forbid-asahi-alarm) ---
f4="$tmp/f4"
mkdir -p "$f4/bin"
printf '[options]\n[omarchy]\n[asahi-alarm]\n[core]\n[extra]\n[alarm]\n' >"$f4/pacman.conf"
make_pacman_conf_stub "$f4/bin/pacman-conf" ok omarchy asahi-alarm core extra alarm

run_check \
  --pacman-conf "$f4/pacman.conf" \
  --pacman-conf-bin "$f4/bin/pacman-conf" \
  --drop-done "$f4/no-done" \
  --pkg-dir "$f1/pkg"

assert_eq "legacy asahi-alarm warns without failing by default" "0" "$last_rc"
assert_contains "legacy asahi-alarm reports cleanup_pending WARN" "retired_repo: WARN (repo=asahi-alarm state=cleanup_pending drop_done=no)" "$last_out"

: >"$f4/done"
run_check \
  --pacman-conf "$f4/pacman.conf" \
  --pacman-conf-bin "$f4/bin/pacman-conf" \
  --drop-done "$f4/done" \
  --pkg-dir "$f1/pkg" \
  --forbid-asahi-alarm

assert_eq "asahi-alarm fails under --forbid-asahi-alarm" "1" "$last_rc"
assert_contains "returned asahi-alarm reports returned_after_cleanup FAIL" \
  "retired_repo: FAIL (repo=asahi-alarm state=returned_after_cleanup drop_done=yes)" "$last_out"

# --- Fixture 5: Missing required repositories ---
f5="$tmp/f5"
mkdir -p "$f5/bin"
printf '[options]\n[core]\n[extra]\n' >"$f5/pacman.conf"
make_pacman_conf_stub "$f5/bin/pacman-conf" ok core extra

run_check \
  --pacman-conf "$f5/pacman.conf" \
  --pacman-conf-bin "$f5/bin/pacman-conf" \
  --drop-done "$f5/no-done" \
  --pkg-dir "$f1/pkg"

assert_eq "missing omarchy and alarm exits 1" "1" "$last_rc"
assert_contains "missing repos listed" "pacman_repos: FAIL (source=pacman-conf repos=core,extra missing=omarchy,alarm reason=missing_required_repos)" "$last_out"

# --- Fixture 6: Wrong repository ordering ([omarchy] after [core]/[extra]/[alarm]) ---
f6="$tmp/f6"
mkdir -p "$f6/bin"
printf '[options]\n[core]\n[extra]\n[alarm]\n[omarchy]\n' >"$f6/pacman.conf"
make_pacman_conf_stub "$f6/bin/pacman-conf" ok core extra alarm omarchy

run_check \
  --pacman-conf "$f6/pacman.conf" \
  --pacman-conf-bin "$f6/bin/pacman-conf" \
  --drop-done "$f6/no-done" \
  --pkg-dir "$f1/pkg"

assert_eq "omarchy after base repos exits 1" "1" "$last_rc"
assert_contains "omarchy ordering failure reported" \
  "pacman_repos: FAIL (source=pacman-conf repos=core,extra,alarm,omarchy omarchy_first_over_alarm=no reason=omarchy_after_base_repos)" "$last_out"

# --- Fixture 7: Unpatched omarchy_m_test (default vs --repos-only vs --require-cli-fix) and commented false-positive guard ---
f7="$tmp/f7"
make_pkg_dir "$f7/unpatched" demands_asahi unpatched
make_pkg_dir "$f7/commented" demands_asahi commented
make_pkg_dir "$f7/empty" missing missing

run_check \
  --pacman-conf "$f1/pacman.conf" \
  --pacman-conf-bin "$f1/bin/pacman-conf" \
  --drop-done "$f1/done" \
  --pkg-dir "$f7/unpatched" \
  --pkg-dir "$f7/commented"

assert_eq "unpatched and commented omarchy_m_test exit 1" "1" "$last_rc"
assert_contains "unpatched reports demands_retired_asahi_alarm" \
  "omarchy_m_test: FAIL (path=$f7/unpatched mac_check=demands_asahi_alarm scripts_py=unpatched reason=demands_retired_asahi_alarm)" "$last_out"
assert_contains "commented-out code does not fool scripts.py check" \
  "omarchy_m_test: FAIL (path=$f7/commented mac_check=demands_asahi_alarm scripts_py=unpatched reason=demands_retired_asahi_alarm)" "$last_out"
assert_contains "two failing pkg dirs count 2 issues" "result: FAIL (2 issues)" "$last_out"

run_check \
  --pacman-conf "$f1/pacman.conf" \
  --pacman-conf-bin "$f1/bin/pacman-conf" \
  --drop-done "$f1/done" \
  --pkg-dir "$f7/unpatched" \
  --repos-only

assert_eq "--repos-only passes when repos are clean" "0" "$last_rc"
assert_contains "--repos-only downgrades CLI failure to INFO" "omarchy_m_test: INFO (" "$last_out"

run_check \
  --pacman-conf "$f1/pacman.conf" \
  --pacman-conf-bin "$f1/bin/pacman-conf" \
  --drop-done "$f1/done" \
  --pkg-dir "$f7/unpatched" \
  --repos-only \
  --require-cli-fix

assert_eq "--require-cli-fix overrides --repos-only" "1" "$last_rc"
assert_contains "--require-cli-fix fails unpatched dir" "omarchy_m_test: FAIL (" "$last_out"

run_check \
  --pacman-conf "$f1/pacman.conf" \
  --pacman-conf-bin "$f1/bin/pacman-conf" \
  --drop-done "$f1/done" \
  --pkg-dir "$f7/empty"

assert_eq "missing scripts and mac-check fails" "1" "$last_rc"
assert_contains "missing files reason reported" "reason=missing_scripts_and_mac_check" "$last_out"

# --- Fixture 8: No installed package dirs discovered (INFO by default, FAIL with --require-cli-fix) ---
HOME="$tmp/empty-home" OMARCHY_M_TEST_PKG_DIR="" run_check \
  --pacman-conf "$f1/pacman.conf" \
  --pacman-conf-bin "$f1/bin/pacman-conf" \
  --drop-done "$f1/done"

assert_eq "no discovered pkg dirs passes by default" "0" "$last_rc"
assert_contains "no discovered pkg dirs logs INFO" "omarchy_m_test: INFO (missing=no_installed_package_dir_found)" "$last_out"

HOME="$tmp/empty-home" OMARCHY_M_TEST_PKG_DIR="" run_check \
  --pacman-conf "$f1/pacman.conf" \
  --pacman-conf-bin "$f1/bin/pacman-conf" \
  --drop-done "$f1/done" \
  --require-cli-fix

assert_eq "no discovered pkg dirs fails with --require-cli-fix" "1" "$last_rc"
assert_contains "no discovered pkg dirs logs FAIL when required" "omarchy_m_test: FAIL (missing=no_installed_package_dir_found)" "$last_out"

# --- Fixture 9: pacman-conf failure and missing /etc/pacman.conf (never leaks stderr URL) ---
make_pacman_conf_stub "$f1/bin/pacman-conf-fail" fail
run_check \
  --pacman-conf "$f1/pacman.conf" \
  --pacman-conf-bin "$f1/bin/pacman-conf-fail" \
  --drop-done "$f1/done" \
  --pkg-dir "$f1/pkg"

assert_eq "pacman-conf non-zero exits 1" "1" "$last_rc"
assert_contains "pacman-conf error code reported" "reason=pacman_conf_rc_1" "$last_out"
assert_not_contains "pacman-conf failure never leaks stderr URL" "secret.example.invalid" "$last_out"

run_check \
  --pacman-conf "$tmp/nonexistent-pacman.conf" \
  --pacman-conf-bin "$f1/bin/pacman-conf" \
  --drop-done "$f1/done" \
  --pkg-dir "$f1/pkg"

assert_eq "unreadable pacman.conf exits 1" "1" "$last_rc"
assert_contains "unreadable pacman.conf reason reported" "reason=unreadable_pacman_conf" "$last_out"

# --- Fixture 10: CLI argument validation ---
run_check --unknown-flag
assert_eq "unknown option exits 2" "2" "$last_rc"

run_check --pacman-conf
assert_eq "missing option value exits 2" "2" "$last_rc"

printf 'pacman-repos-check-test: %d passed, %d failed\n' "$pass" "$fail"
(( fail == 0 ))
