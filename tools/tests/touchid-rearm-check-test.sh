#!/bin/bash
# Host unit tests for tools/touchid-rearm-check.sh and the OMS-40 upstream
# patches (patches/omarchy-apply-lock-touchid-rearm.patch and
# patches/omarchy-mac-pkgs-touchid-rearm-pam.patch).
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CHECK="$REPO_ROOT/tools/touchid-rearm-check.sh"
OMARCHY_PATCH="$REPO_ROOT/patches/omarchy-apply-lock-touchid-rearm.patch"
MAC_PKGS_PATCH="$REPO_ROOT/patches/omarchy-mac-pkgs-touchid-rearm-pam.patch"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0

run_case() {
  local name=$1 want_rc=$2
  shift 2
  local out="$TMP/stdout" err="$TMP/stderr" rc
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

write_clean_fixture() {
  local dir=$1
  rm -rf "$dir"
  mkdir -p "$dir/pam.d" "$dir/bin" "$dir/lib" "$dir/run" "$dir/etc"
  touch "$dir/lib/pam_aurora_touchid.so"
  touch "$dir/etc/touchid-on"
  : >"$dir/run/aurora-touchid-rearm.sock"
  chmod 0600 "$dir/run/aurora-touchid-rearm.sock"

  cat >"$dir/pam.d/system-auth" <<'EOF'
#%PAM-1.0
auth       required                    pam_faillock.so preauth silent deny=10 unlock_time=120
-auth      [success=2 default=ignore]  pam_systemd_home.so
auth       [success=1 default=bad]     pam_unix.so          try_first_pass nullok
auth       [default=die]               pam_faillock.so authfail deny=10 unlock_time=120
auth       optional                    pam_permit.so
auth       required                    pam_env.so
auth       required                    pam_faillock.so      authsucc
account    required                    pam_unix.so
EOF

  cat >"$dir/pam.d/sudo" <<'EOF'
#%PAM-1.0
auth      [success=1 default=ignore] pam_exec.so quiet /usr/bin/omarchy-hw-laptop-closed
auth      sufficient pam_fprintd.so
auth      include    system-auth
# omarchy-mac: a password here re-arms Touch ID; turning Touch ID off removes this
-auth     optional   pam_aurora_touchid.so
account   include    system-auth
session   include    system-auth
EOF

  cat >"$dir/pam.d/polkit-1" <<'EOF'
auth      [success=1 default=ignore] pam_exec.so quiet /usr/bin/omarchy-hw-laptop-closed
auth      sufficient pam_fprintd.so
auth      include    system-auth
# omarchy-mac: a password here re-arms Touch ID; turning Touch ID off removes this
-auth     optional   pam_aurora_touchid.so
account   include    system-auth
EOF

  cat >"$dir/pam.d/greetd" <<'EOF'
#%PAM-1.0
auth       required     pam_securetty.so
auth       requisite    pam_nologin.so
auth       include      system-local-login
# omarchy-mac: a password here re-arms Touch ID; turning Touch ID off removes this
-auth      optional     pam_aurora_touchid.so
account    include      system-local-login
session    include      system-local-login
EOF

  cat >"$dir/pam.d/omarchy-login" <<'EOF'
#%PAM-1.0
auth      include   greetd
account   include   greetd
session   include   greetd
EOF

  cat >"$dir/pam.d/greetd-greeter" <<'EOF'
#%PAM-1.0
auth      include   greetd
account   include   greetd
session   include   greetd
EOF

  cat >"$dir/pam.d/login" <<'EOF'
#%PAM-1.0
auth       requisite    pam_nologin.so
auth       include      system-local-login
# omarchy-mac: a password here re-arms Touch ID; turning Touch ID off removes this
-auth      optional     pam_aurora_touchid.so
account    include      system-local-login
EOF

  cat >"$dir/pam.d/omarchy-lock-password" <<'EOF'
#%PAM-1.0
auth       required                    pam_faillock.so preauth silent deny=10 unlock_time=120
-auth      [success=2 default=ignore]  pam_systemd_home.so
auth       [success=1 default=bad]     pam_unix.so try_first_pass nullok
auth       [default=die]               pam_faillock.so authfail deny=10 unlock_time=120
auth       optional                    pam_permit.so
auth       required                    pam_env.so
auth       required                    pam_faillock.so authsucc
-auth      optional                    pam_aurora_touchid.so
account    include                     system-local-login
EOF

  cat >"$dir/bin/omarchy-apply-lock" <<'OUTER'
#!/bin/bash
as_root tee /etc/pam.d/omarchy-lock-password >/dev/null <<'EOF'
#%PAM-1.0
auth       required                    pam_faillock.so preauth silent deny=10 unlock_time=120
-auth      [success=2 default=ignore]  pam_systemd_home.so
auth       [success=1 default=bad]     pam_unix.so try_first_pass nullok
auth       [default=die]               pam_faillock.so authfail deny=10 unlock_time=120
auth       optional                    pam_permit.so
auth       required                    pam_env.so
auth       required                    pam_faillock.so authsucc
-auth      optional                    pam_aurora_touchid.so
account    include                     system-local-login
EOF
OUTER

  cat >"$dir/lib/touchid-pam" <<'EOF'
#!/bin/bash
for spec in sudo:system-auth polkit-1:system-auth greetd:system-local-login login:system-local-login; do
  :
done
EOF
}

check_fixture() {
  local dir=$1
  shift
  bash "$CHECK" \
    --pam-dir "$dir/pam.d" \
    --module-path "$dir/lib/pam_aurora_touchid.so" \
    --apply-lock "$dir/bin/omarchy-apply-lock" \
    --touchid-pam "$dir/lib/touchid-pam" \
    --socket-path "$dir/run/aurora-touchid-rearm.sock" \
    --touchid-on "$dir/etc/touchid-on" \
    "$@"
}

# ── 1. Patch format sanity (a/ and b/ prefixes, expected paths) ──────────
run_case "omarchy apply-lock patch exists" 0 test -s "$OMARCHY_PATCH"
assert_contains "omarchy patch edits bin/omarchy-apply-lock" "$OMARCHY_PATCH" "diff --git a/bin/omarchy-apply-lock b/bin/omarchy-apply-lock"
assert_contains "omarchy patch adds pam_aurora_touchid line" "$OMARCHY_PATCH" "+-auth      optional                    pam_aurora_touchid.so"
assert_contains "omarchy patch edits apply-lock-test.sh" "$OMARCHY_PATCH" "diff --git a/test/shell.d/apply-lock-test.sh b/test/shell.d/apply-lock-test.sh"

run_case "omarchy-mac-pkgs patch exists" 0 test -s "$MAC_PKGS_PATCH"
assert_contains "mac-pkgs patch edits touchid-pam" "$MAC_PKGS_PATCH" "diff --git a/omarchy-mac/lib/touchid-pam b/omarchy-mac/lib/touchid-pam"
assert_contains "mac-pkgs patch edits touchid-pam-test.sh" "$MAC_PKGS_PATCH" "diff --git a/omarchy-mac/test/touchid-pam-test.sh b/omarchy-mac/test/touchid-pam-test.sh"
assert_contains "mac-pkgs patch edits integration touchid-pam-test.sh" "$MAC_PKGS_PATCH" "diff --git a/test/integration/touchid-pam-test.sh b/test/integration/touchid-pam-test.sh"
assert_contains "mac-pkgs patch updates README.md" "$MAC_PKGS_PATCH" "diff --git a/omarchy-mac/README.md b/omarchy-mac/README.md"
assert_contains "mac-pkgs patch updates 04-security.md" "$MAC_PKGS_PATCH" "diff --git a/mac-manual/content/04-security.md b/mac-manual/content/04-security.md"

for p in "$OMARCHY_PATCH" "$MAC_PKGS_PATCH"; do
  if grep -Eq '^diff --git [^a]/|^--- [^a/]|^\+\+\+ [^b/]' "$p"; then
    echo "FAIL [patch prefixes $p]: non-standard diff prefix found" >&2
    fail=$((fail + 1))
  else
    pass=$((pass + 1))
  fi
done

# ── 2. Clean fully wired per-service fixture passes ──────────────────────
f="$TMP/clean"
write_clean_fixture "$f"
run_case "clean per-service fixture passes" 0 check_fixture "$f" --require-login-stacks
assert_contains "clean module PASS" "$TMP/stdout" "module: PASS"
assert_contains "clean sudo PASS" "$TMP/stdout" "pam[sudo]: PASS"
assert_contains "clean polkit-1 PASS" "$TMP/stdout" "pam[polkit-1]: PASS"
assert_contains "clean greetd PASS" "$TMP/stdout" "pam[greetd]: PASS"
assert_contains "clean login PASS" "$TMP/stdout" "pam[login]: PASS"
assert_contains "clean lock-password PASS" "$TMP/stdout" "pam[omarchy-lock-password]: PASS"
assert_contains "clean system-auth INFO" "$TMP/stdout" "pam[system-auth]: INFO"
assert_contains "clean apply-lock durability PASS" "$TMP/stdout" "apply_lock_durability: PASS"
assert_contains "clean result PASS" "$TMP/stdout" "result: PASS (0 issues)"

# ── 3. Socket 0600 triggers failure only when --require-lock-socket-user-reachable ─
run_case "0600 socket fails with --require-lock-socket-user-reachable" 1 \
  check_fixture "$f" --require-lock-socket-user-reachable
assert_contains "socket user access FAIL" "$TMP/stdout" "socket_user_access: FAIL"

chmod 0666 "$f/run/aurora-touchid-rearm.sock"
run_case "0666 socket passes with --require-lock-socket-user-reachable" 0 \
  check_fixture "$f" --require-lock-socket-user-reachable
assert_contains "shared socket reported" "$TMP/stdout" "scope=shared"
assert_not_contains "no root-only note for 0666 socket" "$TMP/stdout" "lock_socket_note:"

# ── 4. Missing module fails ──────────────────────────────────────────────
f="$TMP/missing-mod"
write_clean_fixture "$f"
rm -f "$f/lib/pam_aurora_touchid.so"
run_case "missing pam_aurora_touchid.so fails" 1 check_fixture "$f"
assert_contains "missing module FAIL" "$TMP/stdout" "module: FAIL"

# ── 5. Missing entries in lock/greetd/login + non-durable apply-lock ─────
f="$TMP/live-like"
write_clean_fixture "$f"
grep -Fv 'pam_aurora_touchid.so' "$f/pam.d/omarchy-lock-password" >"$f/pam.d/omarchy-lock-password.new"
mv "$f/pam.d/omarchy-lock-password.new" "$f/pam.d/omarchy-lock-password"
grep -Fv 'pam_aurora_touchid.so' "$f/pam.d/greetd" >"$f/pam.d/greetd.new"
mv "$f/pam.d/greetd.new" "$f/pam.d/greetd"
grep -Fv 'pam_aurora_touchid.so' "$f/pam.d/login" >"$f/pam.d/login.new"
mv "$f/pam.d/login.new" "$f/pam.d/login"
grep -Fv 'pam_aurora_touchid.so' "$f/bin/omarchy-apply-lock" >"$f/bin/omarchy-apply-lock.new"
mv "$f/bin/omarchy-apply-lock.new" "$f/bin/omarchy-apply-lock"
run_case "live-like gaps fail with 4 issues" 1 check_fixture "$f"
assert_contains "live-like greetd FAIL" "$TMP/stdout" "pam[greetd]: FAIL"
assert_contains "live-like login FAIL" "$TMP/stdout" "pam[login]: FAIL"
assert_contains "live-like lock FAIL" "$TMP/stdout" "pam[omarchy-lock-password]: FAIL"
assert_contains "live-like apply-lock FAIL" "$TMP/stdout" "apply_lock_durability: FAIL"
assert_contains "live-like 4 issues" "$TMP/stdout" "result: FAIL (4 issues)"

# ── 6. Missing leading hyphen (-auth) caught ─────────────────────────────
f="$TMP/no-hyphen"
write_clean_fixture "$f"
sed -i 's/^-auth/auth/' "$f/pam.d/omarchy-lock-password"
run_case "missing leading hyphen fails" 1 check_fixture "$f"
assert_contains "missing hyphen message" "$TMP/stdout" "missing leading hyphen (-auth)"

# ── 7. Wrong PAM control (required / sufficient) caught ──────────────────
f="$TMP/wrong-ctrl"
write_clean_fixture "$f"
sed -i 's/optional\([[:space:]]*pam_aurora_touchid\.so\)/required\1/' "$f/pam.d/sudo"
sed -i 's/optional\([[:space:]]*pam_aurora_touchid\.so\)/sufficient\1/' "$f/pam.d/polkit-1"
run_case "non-optional control fails" 1 check_fixture "$f"
assert_contains "required control caught" "$TMP/stdout" 'control is "required" instead of "optional"'
assert_contains "sufficient control caught" "$TMP/stdout" 'control is "sufficient" instead of "optional"'

# ── 8. Unreachable after sufficient / [success=done] pam_unix.so ─────────
f="$TMP/after-sufficient"
write_clean_fixture "$f"
cat >"$f/pam.d/omarchy-lock-password" <<'EOF'
#%PAM-1.0
auth       sufficient                  pam_unix.so try_first_pass nullok
-auth      optional                    pam_aurora_touchid.so
account    include                     system-local-login
EOF
run_case "unreachable after sufficient pam_unix.so fails" 1 check_fixture "$f"
assert_contains "sufficient pam_unix caught" "$TMP/stdout" "unreachable on password success after sufficient pam_unix.so"

cat >"$f/pam.d/omarchy-lock-password" <<'EOF'
#%PAM-1.0
auth       [success=done default=die]  pam_unix.so try_first_pass nullok
-auth      optional                    pam_aurora_touchid.so
account    include                     system-local-login
EOF
run_case "unreachable after [success=done] pam_unix.so fails" 1 check_fixture "$f"
assert_contains "success=done pam_unix caught" "$TMP/stdout" "unreachable on password success after [success=done default=die] pam_unix.so"

# ── 9. Misordered trailing auth line after pam_aurora_touchid.so ─────────
f="$TMP/trailing-auth"
write_clean_fixture "$f"
sed -i '/pam_aurora_touchid\.so/a auth      required   pam_u2f.so' "$f/pam.d/sudo"
run_case "trailing auth line after pam_aurora_touchid fails" 1 check_fixture "$f"
assert_contains "trailing auth caught" "$TMP/stdout" "auth line(s) follow pam_aurora_touchid.so"

# ── 10. Misplaced inside [success=1] / [success=2] jump window ───────────
f="$TMP/jump-broken"
write_clean_fixture "$f"
cat >"$f/pam.d/omarchy-lock-password" <<'EOF'
#%PAM-1.0
auth       required                    pam_faillock.so preauth silent deny=10 unlock_time=120
-auth      [success=2 default=ignore]  pam_systemd_home.so
auth       [success=1 default=bad]     pam_unix.so try_first_pass nullok
-auth      optional                    pam_aurora_touchid.so
auth       [default=die]               pam_faillock.so authfail deny=10 unlock_time=120
auth       optional                    pam_permit.so
auth       required                    pam_env.so
auth       required                    pam_faillock.so authsucc
account    include                     system-local-login
EOF
run_case "misplaced inside [success=1]/[success=2] jump fails" 1 check_fixture "$f"
assert_contains "jump window collision caught" "$TMP/stdout" "sits inside success jump window"
assert_contains "unix jump target break caught" "$TMP/stdout" "pam_unix.so [success=1] jump no longer lands on pam_permit.so"

# ── 11. Bare required pam_unix.so without [default=die]/requisite guard ──
f="$TMP/unguarded-required"
write_clean_fixture "$f"
cat >"$f/pam.d/omarchy-lock-password" <<'EOF'
#%PAM-1.0
auth       required                    pam_unix.so
-auth      optional                    pam_aurora_touchid.so
account    include                     system-local-login
EOF
run_case "unguarded required pam_unix.so fails" 1 check_fixture "$f"
assert_contains "unguarded required caught" "$TMP/stdout" "without a [default=die]/requisite failure guard"

cat >"$f/pam.d/omarchy-lock-password" <<'EOF'
#%PAM-1.0
auth       requisite                   pam_unix.so
-auth      optional                    pam_aurora_touchid.so
account    include                     system-local-login
EOF
run_case "requisite pam_unix.so guard passes" 0 check_fixture "$f"
assert_contains "requisite guard PASS" "$TMP/stdout" "pam[omarchy-lock-password]: PASS"

# ── 12. substack hazard caught ───────────────────────────────────────────
f="$TMP/substack"
write_clean_fixture "$f"
sed -i 's/auth      include    system-auth/auth      substack   system-auth/' "$f/pam.d/sudo"
run_case "substack before pam_aurora_touchid fails" 1 check_fixture "$f"
assert_contains "substack caught" "$TMP/stdout" "follows substack"

# ── 13. Duplicate entries in same stack caught ───────────────────────────
f="$TMP/duplicate"
write_clean_fixture "$f"
sed -i '/pam_aurora_touchid\.so/a -auth     optional   pam_aurora_touchid.so' "$f/pam.d/sudo"
run_case "duplicate pam_aurora_touchid entries fail" 1 check_fixture "$f"
assert_contains "duplicate caught" "$TMP/stdout" "duplicate pam_aurora_touchid.so entries (2)"

# ── 14. system-auth inheritance vs duplication & --require-system-auth ───
f="$TMP/sysauth-inherit"
write_clean_fixture "$f"
sed -i '/pam_faillock\.so[[:space:]]*authsucc/a -auth      optional                    pam_aurora_touchid.so' "$f/pam.d/system-auth"
# Duplicating across both system-auth and sudo/polkit-1/greetd/login must fail
run_case "system-auth plus per-service duplicates fail" 1 check_fixture "$f"
assert_contains "sudo duplicate via system-auth caught" "$TMP/stdout" "duplicates pam_aurora_touchid.so already present in system-auth"

# Removing per-service blocks lets sudo/polkit-1/greetd/login inherit cleanly
for svc in sudo polkit-1 greetd login; do
  grep -Fv 'pam_aurora_touchid.so' "$f/pam.d/$svc" >"$f/pam.d/$svc.new"
  mv "$f/pam.d/$svc.new" "$f/pam.d/$svc"
done
run_case "clean system-auth inheritance passes with --require-system-auth" 0 \
  check_fixture "$f" --require-system-auth
assert_contains "system-auth PASS" "$TMP/stdout" "pam[system-auth]: PASS"
assert_contains "sudo inherits system-auth" "$TMP/stdout" "inherits safe pam_aurora_touchid.so"

f="$TMP/sysauth-req"
write_clean_fixture "$f"
run_case "--require-system-auth fails when system-auth is unwired" 1 \
  check_fixture "$f" --require-system-auth
assert_contains "system-auth required FAIL" "$TMP/stdout" "pam[system-auth]: FAIL"

# ── 15. greetd wrapper safety checks (omarchy-login / greetd-greeter) ────
f="$TMP/wrapper-bad"
write_clean_fixture "$f"
printf 'auth include greetd\nauth required pam_u2f.so\n' >"$f/pam.d/omarchy-login"
run_case "trailing auth in omarchy-login fails greetd check" 1 check_fixture "$f"
assert_contains "omarchy-login wrapper caught" "$TMP/stdout" "wrapper omarchy-login has auth lines outside"

f="$TMP/wrapper-symlink"
write_clean_fixture "$f"
ln -sfn "$f/pam.d/omarchy-login" "$f/pam.d/greetd-greeter"
run_case "symlinked greetd-greeter wrapper fails greetd check" 1 check_fixture "$f"
assert_contains "greetd-greeter symlink caught" "$TMP/stdout" "wrapper greetd-greeter"

# ── 16. Case-insensitive and indented Linux-PAM syntax passes ────────────
f="$TMP/case-indent"
write_clean_fixture "$f"
sed -i 's/^-auth[[:space:]]*optional[[:space:]]*pam_aurora_touchid\.so/  -AUTH   OPTIONAL   pam_aurora_touchid.so/' "$f/pam.d/omarchy-lock-password"
run_case "indented uppercase -AUTH OPTIONAL passes" 0 check_fixture "$f"
assert_contains "indented uppercase PASS" "$TMP/stdout" "pam[omarchy-lock-password]: PASS"

# ── 17. Unsafe omarchy-apply-lock heredoc caught ─────────────────────────
f="$TMP/unsafe-apply-lock"
write_clean_fixture "$f"
sed -i 's/^-auth[[:space:]]*optional[[:space:]]*pam_aurora_touchid\.so/auth optional pam_aurora_touchid.so/' "$f/bin/omarchy-apply-lock"
run_case "unsafe omarchy-apply-lock heredoc fails" 1 check_fixture "$f"
assert_contains "unsafe apply-lock caught" "$TMP/stdout" "writes unsafe pam_aurora_touchid.so: missing leading hyphen (-auth)"

# ── 18. Missing socket with touchid-on vs without touchid-on ─────────────
f="$TMP/no-sock"
write_clean_fixture "$f"
rm -f "$f/run/aurora-touchid-rearm.sock"
run_case "missing socket with touchid-on fails" 1 check_fixture "$f"
assert_contains "missing socket FAIL" "$TMP/stdout" "socket: FAIL"

rm -f "$f/etc/touchid-on"
run_case "missing socket without touchid-on is INFO and passes" 0 check_fixture "$f"
assert_contains "missing socket INFO when touchid off" "$TMP/stdout" "socket: INFO (present=no touchid_on=absent)"

# ── 18b. pam_aurora_touchid placed before include & missing apply-lock heredoc ─
f="$TMP/before-include"
write_clean_fixture "$f"
cat >"$f/pam.d/sudo" <<'EOF'
#%PAM-1.0
-auth     optional   pam_aurora_touchid.so
auth      include    system-auth
account   include    system-auth
EOF
run_case "pam_aurora_touchid before include system-auth fails" 1 check_fixture "$f"
assert_contains "before-include trailing auth caught" "$TMP/stdout" "auth line(s) follow pam_aurora_touchid.so"
assert_contains "before-include no password before caught" "$TMP/stdout" "no password module or include precedes pam_aurora_touchid.so"

f="$TMP/no-heredoc"
write_clean_fixture "$f"
printf '#!/bin/bash\necho nothing\n' >"$f/bin/omarchy-apply-lock"
run_case "omarchy-apply-lock missing heredoc fails" 1 check_fixture "$f"
assert_contains "missing heredoc caught" "$TMP/stdout" "could not locate embedded omarchy-lock-password heredoc"

# ── 19. Empty --pam-dir and --require-login-stacks ───────────────────────
f="$TMP/empty-pam"
write_clean_fixture "$f"
rm -f "$f/pam.d/"*
run_case "empty pam-dir fails" 1 check_fixture "$f"
assert_contains "empty pam-dir caught" "$TMP/stdout" "no known PAM stacks found"

f="$TMP/missing-login"
write_clean_fixture "$f"
rm -f "$f/pam.d/greetd" "$f/pam.d/login"
run_case "missing greetd/login passes by default when absent" 0 check_fixture "$f"
run_case "missing greetd/login fails with --require-login-stacks" 1 \
  check_fixture "$f" --require-login-stacks
assert_contains "required greetd absent FAIL" "$TMP/stdout" "pam[greetd]: FAIL (file absent"

# ── 20. Usage & unreadable explicit input errors exit 2 ──────────────────
run_case "unknown option exits 2" 2 bash "$CHECK" --bogus-flag
run_case "nonexistent --pam-dir exits 2" 2 bash "$CHECK" --pam-dir "$TMP/no-such-dir"
run_case "nonexistent explicit --apply-lock exits 2" 2 \
  bash "$CHECK" --pam-dir "$TMP/clean/pam.d" --apply-lock "$TMP/no-such-file"
run_case "nonexistent explicit --touchid-pam exits 2" 2 \
  bash "$CHECK" --pam-dir "$TMP/clean/pam.d" --touchid-pam "$TMP/no-such-file"

echo "touchid-rearm-check-test: $pass passed, $fail failed"
(( fail == 0 ))
