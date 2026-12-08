#!/bin/bash
# Host unit tests for tools/growfs-luks-check.sh and
# patches/omarchy-mac-boot-growfs-luks.patch (OMS-68).
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CHECK="$REPO_ROOT/tools/growfs-luks-check.sh"
PATCH="$REPO_ROOT/patches/omarchy-mac-boot-growfs-luks.patch"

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

make_sys_luks() {
  local dir=$1 dm_uuid=$2 dm_name=$3 dm_sec=$4 slave=$5 slave_sec=$6
  rm -rf "$dir"
  mkdir -p "$dir/dm-0/dm" "$dir/dm-0/slaves" "$dir/$slave"
  printf '%s\n' "$dm_uuid" >"$dir/dm-0/dm/uuid"
  printf '%s\n' "$dm_name" >"$dir/dm-0/dm/name"
  printf '%s\n' "$dm_sec" >"$dir/dm-0/size"
  printf '%s\n' "$slave_sec" >"$dir/$slave/size"
  ln -sfn "$dir/$slave" "$dir/dm-0/slaves/$slave"
}

make_systemctl_stub() {
  local path=$1 list_out=$2 show_out=$3
  cat >"$path" <<EOF
#!/bin/bash
if [[ \$1 == list-units ]]; then
  cat <<'LIST_EOF'
$list_out
LIST_EOF
  exit 0
fi
if [[ \$1 == show ]]; then
  cat <<'SHOW_EOF'
$show_out
SHOW_EOF
  exit 0
fi
exit 0
EOF
  chmod +x "$path"
}

make_findmnt_stub() {
  local path=$1 src=$2
  cat >"$path" <<EOF
#!/bin/bash
printf '%s\n' '$src'
EOF
  chmod +x "$path"
}

# ── 1. Patch format and clean application ─────────────────────────────────
run_case "patch file exists and is non-empty" 0 test -s "$PATCH"
assert_contains "patch has standard a/b diff header" "$PATCH" "diff --git a/omarchy-mac-boot/files/usr/lib/omarchy/initcpio/omarchy-mac-encrypt b/omarchy-mac-boot/files/usr/lib/omarchy/initcpio/omarchy-mac-encrypt"
assert_contains "patch touches factory-reset.sh" "$PATCH" "diff --git a/omarchy-mac-boot/lib/factory-reset.sh b/omarchy-mac-boot/lib/factory-reset.sh"
assert_contains "patch touches omarchy-mac-snapshot-check" "$PATCH" "diff --git a/omarchy-mac-boot/bin/omarchy-mac-snapshot-check b/omarchy-mac-boot/bin/omarchy-mac-snapshot-check"
assert_contains "patch updates mac-manual 10-boot.md" "$PATCH" "diff --git a/mac-manual/content/10-boot.md b/mac-manual/content/10-boot.md"
assert_contains "patch updates mac-encrypt-test.sh" "$PATCH" "diff --git a/omarchy-mac-boot/test/mac-encrypt-test.sh b/omarchy-mac-boot/test/mac-encrypt-test.sh"
assert_contains "patch updates mac-reset-test.sh" "$PATCH" "diff --git a/omarchy-mac-boot/test/mac-reset-test.sh b/omarchy-mac-boot/test/mac-reset-test.sh"
assert_contains "patch updates snapshot-check-test.sh" "$PATCH" "diff --git a/omarchy-mac-boot/test/snapshot-check-test.sh b/omarchy-mac-boot/test/snapshot-check-test.sh"
if grep -Eq '^diff --git [^a]/|^--- [^a/]|^\+\+\+ [^b/]' "$PATCH"; then
  echo "FAIL [patch prefixes]: non-standard diff prefix found" >&2
  fail=$((fail + 1))
else
  pass=$((pass + 1))
fi

# ── 2. Behavioral verification of patched upstream scripts in temp dir ────
if [[ -r /usr/lib/omarchy/initcpio/omarchy-mac-encrypt &&
      -r /usr/lib/omarchy-mac/boot/factory-reset.sh &&
      -r /usr/bin/omarchy-mac-snapshot-check ]]; then
  LIVE_STAGE="$TMP/live-stage"
  mkdir -p "$LIVE_STAGE/omarchy-mac-boot/files/usr/lib/omarchy/initcpio" \
           "$LIVE_STAGE/omarchy-mac-boot/lib" \
           "$LIVE_STAGE/omarchy-mac-boot/bin"
  cp /usr/lib/omarchy/initcpio/omarchy-mac-encrypt "$LIVE_STAGE/omarchy-mac-boot/files/usr/lib/omarchy/initcpio/omarchy-mac-encrypt"
  cp /usr/lib/omarchy-mac/boot/factory-reset.sh "$LIVE_STAGE/omarchy-mac-boot/lib/factory-reset.sh"
  cp /usr/bin/omarchy-mac-snapshot-check "$LIVE_STAGE/omarchy-mac-boot/bin/omarchy-mac-snapshot-check"

  # Unpatched copies fail --require-script-fix
  printf 'UUID=11111111-2222-3333-4444-555555555555 / btrfs noatime,subvol=@ 0 0\n' >"$TMP/clean-fstab"
  : >"$TMP/empty.log"
  run_case "unpatched scripts fail --require-script-fix" 1 \
    bash "$CHECK" --fstab "$TMP/clean-fstab" --log "$TMP/empty.log" --require-script-fix \
      --encrypt-script "$LIVE_STAGE/omarchy-mac-boot/files/usr/lib/omarchy/initcpio/omarchy-mac-encrypt" \
      --factory-reset-lib "$LIVE_STAGE/omarchy-mac-boot/lib/factory-reset.sh" \
      --snapshot-check-cmd "$LIVE_STAGE/omarchy-mac-boot/bin/omarchy-mac-snapshot-check"
  assert_contains "unpatched scripts reported" "$TMP/stdout" "scripts: encrypt=unpatched factory_reset=unpatched snapshot_check=unpatched"

  # Apply patch to temp copies (cd into non-git temp dir; never touches host files)
  run_case "patch applies cleanly to installed omarchy-mac-boot scripts" 0 \
    bash -c 'cd "$1" && git apply \
      --include="omarchy-mac-boot/files/usr/lib/omarchy/initcpio/omarchy-mac-encrypt" \
      --include="omarchy-mac-boot/lib/factory-reset.sh" \
      --include="omarchy-mac-boot/bin/omarchy-mac-snapshot-check" \
      "$2"' bash "$LIVE_STAGE" "$PATCH"

  PATCHED_ENC="$LIVE_STAGE/omarchy-mac-boot/files/usr/lib/omarchy/initcpio/omarchy-mac-encrypt"
  PATCHED_RST="$LIVE_STAGE/omarchy-mac-boot/lib/factory-reset.sh"
  PATCHED_SNP="$LIVE_STAGE/omarchy-mac-boot/bin/omarchy-mac-snapshot-check"

  run_case "bash -n patched omarchy-mac-encrypt" 0 bash -n "$PATCHED_ENC"
  run_case "bash -n patched factory-reset.sh" 0 bash -n "$PATCHED_RST"
  run_case "bash -n patched omarchy-mac-snapshot-check" 0 bash -n "$PATCHED_SNP"

  run_case "patched scripts pass --require-script-fix" 0 \
    bash "$CHECK" --fstab "$TMP/clean-fstab" --log "$TMP/empty.log" --require-script-fix \
      --encrypt-script "$PATCHED_ENC" \
      --factory-reset-lib "$PATCHED_RST" \
      --snapshot-check-cmd "$PATCHED_SNP"
  assert_contains "patched scripts reported" "$TMP/stdout" "scripts: encrypt=patched factory_reset=patched snapshot_check=patched"

  # Execute patched omarchy_mac_encrypt_drop_growfs directly in a temp root
  ENC_TEST="$TMP/enc-test"
  mkdir -p "$ENC_TEST/etc"
  cat >"$ENC_TEST/etc/fstab" <<'EOF'
# /etc/fstab — generated by the Omarchy Mac image builder
UUID=4f4d5801-524f-4f54-8000-000000000001  /                      btrfs  noatime,compress=zstd:1,x-systemd.growfs,subvol=@       0 0
UUID=4f4d5801-524f-4f54-8000-000000000001  /home                  btrfs  noatime,compress=zstd:1,x-systemd.growfs,subvol=@home   0 0
UUID=4f4d5801-424f-4f54-8000-000000000001  /boot                  ext4   defaults,noatime       0 2
# UUID=4f4d5801-524f-4f54-8000-000000000001  /  btrfs  x-systemd.growfs,subvol=@  0 0
EOF
  chmod 0644 "$ENC_TEST/etc/fstab"
  run_case "patched omarchy_mac_encrypt_drop_growfs removes root x-systemd.growfs" 0 \
    bash -c 'set -euo pipefail; source "$1"; ROOT_MNT=$2; BOOT_MNT=""; omarchy_mac_encrypt_drop_growfs' \
      bash "$PATCHED_ENC" "$ENC_TEST"
  assert_contains "root line keeps spacing and other options" "$ENC_TEST/etc/fstab" \
    "UUID=4f4d5801-524f-4f54-8000-000000000001  /                      btrfs  noatime,compress=zstd:1,subvol=@       0 0"
  assert_contains "non-root /home x-systemd.growfs untouched" "$ENC_TEST/etc/fstab" \
    "/home                  btrfs  noatime,compress=zstd:1,x-systemd.growfs,subvol=@home"
  assert_contains "commented root row untouched" "$ENC_TEST/etc/fstab" \
    "# UUID=4f4d5801-524f-4f54-8000-000000000001  /  btrfs  x-systemd.growfs,subvol=@  0 0"

  # Sole option falls back to defaults
  printf 'UUID=r / btrfs x-systemd.growfs 0 0\n' >"$ENC_TEST/etc/fstab"
  run_case "patched drop_growfs sole option -> defaults" 0 \
    bash -c 'set -euo pipefail; source "$1"; ROOT_MNT=$2; BOOT_MNT=""; omarchy_mac_encrypt_drop_growfs' \
      bash "$PATCHED_ENC" "$ENC_TEST"
  assert_contains "sole option replaced with defaults" "$ENC_TEST/etc/fstab" "UUID=r / btrfs defaults 0 0"

  # Symlink refusal
  rm -f "$ENC_TEST/etc/fstab"
  ln -s /etc/hosts "$ENC_TEST/etc/fstab"
  run_case "patched drop_growfs refuses symlink" 1 \
    bash -c 'set -euo pipefail; source "$1"; ROOT_MNT=$2; BOOT_MNT=""; OMARCHY_MAC_ENCRYPT_FAILED_FILE=$3; omarchy_mac_encrypt_drop_growfs' \
      bash "$PATCHED_ENC" "$ENC_TEST" "$TMP/enc-failed"

  # Execute patched factory-reset.sh fstab_drop_growfs directly
  RST_FSTAB="$TMP/reset-fstab"
  printf 'UUID=r  /  btrfs  x-systemd.growfs,subvol=@  0 0\nUUID=r  /home  btrfs  x-systemd.growfs,subvol=@home  0 0\n' >"$RST_FSTAB"
  run_case "patched factory-reset fstab_drop_growfs strips root only" 0 \
    bash -c 'set -euo pipefail; MAC_BOOT_ROOT=/nonexistent; log_step() { :; }; source "$1"; fstab_drop_growfs "$2"' \
      bash "$PATCHED_RST" "$RST_FSTAB"
  assert_contains "reset fstab root stripped" "$RST_FSTAB" "UUID=r  /  btrfs  subvol=@  0 0"
  assert_contains "reset fstab /home kept" "$RST_FSTAB" "UUID=r  /home  btrfs  x-systemd.growfs,subvol=@home  0 0"

  # Execute patched snapshot-check fstab_root directly (extract function)
  SNP_A="$TMP/snp-a"
  SNP_B="$TMP/snp-b"
  SNP_C="$TMP/snp-c"
  printf 'UUID=r / btrfs noatime,compress=zstd:1,subvol=@ 0 0\n' >"$SNP_A"
  printf '# omarchy-mac-snapshot-overlay: UUID=r / btrfs noatime,compress=zstd:1,x-systemd.growfs,subvol=@ 0 0\n' >"$SNP_B"
  printf 'UUID=r / btrfs noatime,compress=zstd:1,x-systemd.growfs,subvol=/@old 0 0\n' >"$SNP_C"
  run_case "patched snapshot-check fstab_root normalizes x-systemd.growfs" 0 \
    bash -c '
      set -euo pipefail
      eval "$(awk "/^fstab_root\(\) \{/,/^\}/" "$1")"
      a=$(fstab_root "$2")
      b=$(fstab_root "$3")
      c=$(fstab_root "$4")
      [[ $a == "UUID=r btrfs noatime,compress=zstd:1,subvol=@" ]]
      [[ $a == "$b" ]]
      [[ $a != "$c" ]]
    ' bash "$PATCHED_SNP" "$SNP_A" "$SNP_B" "$SNP_C"
fi

# ── 3. Healthy encrypted root (fixed fstab, clean journal, healthy unit) ──
CLEAN_FSTAB="$TMP/healthy.fstab"
cat >"$CLEAN_FSTAB" <<'EOF'
# /etc/fstab
UUID=4f4d5801-524f-4f54-8000-000000000001  /          btrfs  noatime,compress=zstd:1,subvol=@      0 0
UUID=4f4d5801-524f-4f54-8000-000000000001  /home      btrfs  noatime,compress=zstd:1,subvol=@home  0 0
UUID=4f4d5801-424f-4f54-8000-000000000001  /boot      ext4   defaults,noatime                      0 2
UUID=4F4D-5801                             /boot/efi  vfat   umask=0077                            0 2
EOF
CRYPTTAB_OK="$TMP/crypttab.ok"
printf 'root UUID=deadbeef-1111-2222-3333-444455556666 none luks\n' >"$CRYPTTAB_OK"
CMDLINE_OK="$TMP/cmdline.ok"
printf 'root=UUID=4f4d5801-524f-4f54-8000-000000000001 rw rd.luks.name=deadbeef-1111-2222-3333-444455556666=root quiet\n' >"$CMDLINE_OK"
SYS_LUKS="$TMP/sys-luks"
make_sys_luks "$SYS_LUKS" "CRYPT-LUKS2-deadbeef111122223333444455556666-root" "root" 519901184 "nvme0n1p6" 519933952
CLEAN_LOG="$TMP/clean.log"
: >"$CLEAN_LOG"
make_systemctl_stub "$TMP/systemctl-clean" "" $'LoadState=loaded\nActiveState=inactive\nSubState=dead\nResult=success\nExecMainStatus=0'
make_findmnt_stub "$TMP/findmnt-luks" "/dev/mapper/root[/@]"

run_case "healthy LUKS root without x-systemd.growfs passes" 0 \
  bash "$CHECK" \
    --fstab "$CLEAN_FSTAB" \
    --crypttab "$CRYPTTAB_OK" \
    --proc-cmdline "$CMDLINE_OK" \
    --sys-block-dir "$SYS_LUKS" \
    --log "$CLEAN_LOG" \
    --systemctl-cmd "$TMP/systemctl-clean" \
    --findmnt-cmd "$TMP/findmnt-luks" \
    --require-luks
assert_contains "healthy reports PASS" "$TMP/stdout" "result: PASS (0 issues)"
assert_contains "healthy reports root_luks=yes" "$TMP/stdout" "root_luks=yes"
assert_contains "healthy reports root_growfs=no" "$TMP/stdout" "root_growfs=no"
assert_contains "healthy reports header=16.0MiB" "$TMP/stdout" "header=16.0MiB"
assert_contains "healthy reports CRYPT-LUKS2" "$TMP/stdout" "dm_type=CRYPT-LUKS2"

# ── 4. Broken J616c replay (LUKS root + x-systemd.growfs + EPERM journal) ─
BROKEN_FSTAB="$TMP/broken.fstab"
cat >"$BROKEN_FSTAB" <<'EOF'
# /etc/fstab — generated by the Omarchy Mac image builder
UUID=4f4d5801-524f-4f54-8000-000000000001  /                      btrfs  noatime,compress=zstd:1,x-systemd.growfs,subvol=@       0 0
UUID=4f4d5801-524f-4f54-8000-000000000001  /home                  btrfs  noatime,compress=zstd:1,subvol=@home   0 0
EOF
BROKEN_LOG="$TMP/broken.log"
cat >"$BROKEN_LOG" <<'EOF'
Dec 02 21:21:45 test-host systemd-growfs[958]: crypt_resize() of /dev/nvme0n1p6 failed: Operation not permitted
Dec 02 21:21:45 test-host systemd-growfs[958]: Unable to resize underlying device of "/", proceeding anyway: Operation not permitted
Dec 02 21:21:45 test-host systemd-growfs[958]: Successfully resized "/" to 247.9G bytes.
EOF
make_systemctl_stub "$TMP/systemctl-exited" \
  "systemd-growfs-root.service loaded active exited Grow Root File System" \
  $'LoadState=loaded\nActiveState=active\nSubState=exited\nResult=success\nExecMainStatus=0'

run_case "broken J616c LUKS root with x-systemd.growfs and EPERM fails" 1 \
  bash "$CHECK" \
    --fstab "$BROKEN_FSTAB" \
    --crypttab "$CRYPTTAB_OK" \
    --proc-cmdline "$CMDLINE_OK" \
    --sys-block-dir "$SYS_LUKS" \
    --log "$BROKEN_LOG" \
    --systemctl-cmd "$TMP/systemctl-exited" \
    --findmnt-cmd "$TMP/findmnt-luks"
assert_contains "broken flags fstab x-systemd.growfs" "$TMP/stdout" "ISSUE: x-systemd.growfs is set on LUKS-backed root"
assert_contains "broken flags crypt_resize EPERM" "$TMP/stdout" "ISSUE: journal has 1 systemd-growfs crypt_resize() EPERM error(s) (device=/dev/nvme0n1p6)"
assert_contains "broken reports 2 issues" "$TMP/stdout" "result: FAIL (2 issue(s))"
assert_contains "broken reports last_resized=247.9G" "$TMP/stdout" "last_resized=247.9G"
assert_contains "broken shows active/exited/success unit" "$TMP/stdout" "root_service=loaded/active/exited/success failed=none"

# ── 5. /dev/mapper/* in fstab alone detects LUKS root ─────────────────────
MAPPER_FSTAB="$TMP/mapper.fstab"
printf '/dev/mapper/cryptroot / btrfs noatime,x-systemd.growfs,subvol=@ 0 0\n' >"$MAPPER_FSTAB"
run_case "mapper root in fstab with x-systemd.growfs fails" 1 \
  bash "$CHECK" --fstab "$MAPPER_FSTAB" --log "$CLEAN_LOG"
assert_contains "mapper signal detected" "$TMP/stdout" "signals=fstab-mapper"
assert_contains "mapper source sanitized" "$TMP/stdout" "source=mapper:cryptroot"

# ── 6. Unencrypted (encrypt=0) root WITH x-systemd.growfs passes ──────────
PLAIN_FSTAB="$TMP/plain.fstab"
printf 'UUID=4f4d5801-524f-4f54-8000-000000000001 / btrfs noatime,compress=zstd,x-systemd.growfs,subvol=@ 0 0\n' >"$PLAIN_FSTAB"
PLAIN_LOG="$TMP/plain.log"
printf 'Dec 02 10:00:01 test-host systemd-growfs[500]: Successfully resized "/" to 119.9G bytes.\n' >"$PLAIN_LOG"
run_case "unencrypted root with x-systemd.growfs and clean growfs passes" 0 \
  bash "$CHECK" --fstab "$PLAIN_FSTAB" --log "$PLAIN_LOG"
assert_contains "unencrypted reports root_luks=no" "$TMP/stdout" "root_luks=no"
assert_contains "unencrypted reports root_growfs=yes" "$TMP/stdout" "root_growfs=yes"
assert_contains "unencrypted reports PASS" "$TMP/stdout" "result: PASS (0 issues)"

run_case "unencrypted root fails --require-luks" 1 \
  bash "$CHECK" --fstab "$PLAIN_FSTAB" --log "$PLAIN_LOG" --require-luks
assert_contains "require-luks issue reported" "$TMP/stdout" "--require-luks set but no LUKS/dm-crypt root detected"

# ── 7. Fixed fstab but stale EPERM in current boot journal still fails ────
run_case "clean fstab with current-boot EPERM still fails until reboot" 1 \
  bash "$CHECK" --fstab "$CLEAN_FSTAB" --crypttab "$CRYPTTAB_OK" --log "$BROKEN_LOG"
assert_contains "stale EPERM caught" "$TMP/stdout" "ISSUE: journal has 1 systemd-growfs crypt_resize() EPERM error(s)"
assert_contains "stale EPERM reports 1 issue" "$TMP/stdout" "result: FAIL (1 issue(s))"

# ── 8. Failed systemd-growfs* units (systemctl plain & bullet + journal) ──
make_systemctl_stub "$TMP/systemctl-failed-bullet" \
  $'● systemd-growfs-root.service loaded failed failed Grow Root File System\n● systemd-growfs@home.service loaded failed failed Grow File System on /home' \
  $'LoadState=loaded\nActiveState=failed\nSubState=failed\nResult=exit-code\nExecMainStatus=1'
run_case "failed systemd-growfs units via systemctl bullet output fail" 1 \
  bash "$CHECK" --fstab "$CLEAN_FSTAB" --log "$CLEAN_LOG" --systemctl-cmd "$TMP/systemctl-failed-bullet"
assert_contains "failed root unit listed" "$TMP/stdout" "systemd-growfs-root.service"
assert_contains "failed @home unit listed" "$TMP/stdout" "systemd-growfs@home.service"
assert_contains "failed units issue reported" "$TMP/stdout" "ISSUE: failed systemd-growfs unit(s):"

UNIT_FAIL_LOG="$TMP/unit-fail.log"
cat >"$UNIT_FAIL_LOG" <<'EOF'
Dec 02 21:21:45 test-host systemd[1]: Failed to start Grow Root File System.
Dec 02 21:21:45 test-host systemd[1]: systemd-growfs-root.service: Failed with result 'exit-code'.
EOF
run_case "unit failure in journal fails" 1 \
  bash "$CHECK" --fstab "$CLEAN_FSTAB" --log "$UNIT_FAIL_LOG"
assert_contains "unit_failed count reported" "$TMP/stdout" "unit_failed=2"
assert_contains "unit failure issue reported" "$TMP/stdout" "ISSUE: journal has 2 systemd-growfs unit start failure(s)"

# ── 9. Non-root / commented / prefix-collision fstab edge cases ───────────
EDGE_FSTAB="$TMP/edge.fstab"
cat >"$EDGE_FSTAB" <<'EOF'
# UUID=r / btrfs x-systemd.growfs,subvol=@ 0 0
UUID=r / btrfs noatime,x-systemd.growfs-custom,subvol=@ 0 0
UUID=r /home btrfs noatime,x-systemd.growfs,subvol=@home 0 0
EOF
run_case "non-root, commented, and prefix-collision x-systemd.growfs pass on LUKS" 0 \
  bash "$CHECK" --fstab "$EDGE_FSTAB" --crypttab "$CRYPTTAB_OK" --log "$CLEAN_LOG"
assert_contains "edge case root_growfs=no" "$TMP/stdout" "root_growfs=no"

NO_ROOT_FSTAB="$TMP/no-root.fstab"
printf 'UUID=boot /boot ext4 defaults 0 2\n' >"$NO_ROOT_FSTAB"
run_case "fstab missing active root row fails" 1 \
  bash "$CHECK" --fstab "$NO_ROOT_FSTAB" --log "$CLEAN_LOG"
assert_contains "missing root row reported" "$TMP/stdout" "ISSUE: fstab has no active root (/) mount entry"

# ── 10. Large journal (>350 KiB) SIGPIPE safety under set -euo pipefail ───
BIG_LOG="$TMP/big.log"
python3 - "$BIG_LOG" <<'PY'
import sys
line = "Dec 02 21:21:00 host kernel: padding line to test >350KiB streaming without SIGPIPE 0123456789abcdef\n"
with open(sys.argv[1], "w") as f:
    for _ in range(4000):
        f.write(line)
PY
cat >"$TMP/journalctl-big-clean" <<EOF
#!/bin/bash
cat "$BIG_LOG"
EOF
chmod +x "$TMP/journalctl-big-clean"
run_case "large >350KiB journalctl stream clean (no SIGPIPE)" 0 \
  bash "$CHECK" --fstab "$CLEAN_FSTAB" --journalctl-cmd "$TMP/journalctl-big-clean"
assert_contains "large clean stream passes" "$TMP/stdout" "result: PASS (0 issues)"

BIG_ERR_LOG="$TMP/big-err.log"
cp "$BIG_LOG" "$BIG_ERR_LOG"
printf 'Dec 02 21:21:45 host systemd-growfs[999]: crypt_resize() of /dev/nvme0n1p6 failed: Operation not permitted\n' >>"$BIG_ERR_LOG"
cat >"$TMP/journalctl-big-err" <<EOF
#!/bin/bash
cat "$BIG_ERR_LOG"
EOF
chmod +x "$TMP/journalctl-big-err"
run_case "large >350KiB journalctl stream with trailing EPERM fails (no SIGPIPE)" 1 \
  bash "$CHECK" --fstab "$CLEAN_FSTAB" --journalctl-cmd "$TMP/journalctl-big-err"
assert_contains "trailing EPERM detected after >350KiB" "$TMP/stdout" "crypt_resize_eperm=1"

# ── 11. Zero private UUID / secret / personal mount leakage ───────────────
SECRET_FSTAB="$TMP/secret.fstab"
cat >"$SECRET_FSTAB" <<'EOF'
UUID=cafebabe-9999-8888-7777-666655554444  /          btrfs  noatime,x-systemd.growfs,subvol=@  0 0
secretuser@secret-nas.tail99999.ts.net:/mnt/private/vault  /mnt/vault  fuse.sshfs  noauto,IdentityFile=/home/secretuser/.ssh/secret_ed25519  0 0
EOF
SECRET_CRYPTTAB="$TMP/secret.crypttab"
printf 'root UUID=deadbeef-1111-2222-3333-444455556666 /etc/secret-luks.key luks\n' >"$SECRET_CRYPTTAB"
SECRET_CMDLINE="$TMP/secret.cmdline"
printf 'root=UUID=cafebabe-9999-8888-7777-666655554444 rd.luks.name=deadbeef-1111-2222-3333-444455556666=root rd.luks.key=deadbeef-1111-2222-3333-444455556666=/secret/keyfile\n' >"$SECRET_CMDLINE"
SECRET_LOG="$TMP/secret.log"
cat >"$SECRET_LOG" <<'EOF'
Dec 02 21:21:42 secret-mac-hostname systemd-cryptsetup[346]: Set cipher aes for /dev/disk/by-uuid/deadbeef-1111-2222-3333-444455556666.
Dec 02 21:21:45 secret-mac-hostname systemd-growfs[958]: crypt_resize() of /dev/disk/by-uuid/deadbeef-1111-2222-3333-444455556666 failed: Operation not permitted
EOF

run_case "decoy secret inputs run and report fail without leaking" 1 \
  bash "$CHECK" \
    --fstab "$SECRET_FSTAB" \
    --crypttab "$SECRET_CRYPTTAB" \
    --proc-cmdline "$SECRET_CMDLINE" \
    --sys-block-dir "$SYS_LUKS" \
    --log "$SECRET_LOG"
cat "$TMP/stdout" "$TMP/stderr" >"$TMP/combined"
assert_contains "by-uuid device redacted to disk-by-id" "$TMP/stdout" "device=disk-by-id"
for secret in \
  "cafebabe-9999-8888-7777-666655554444" \
  "deadbeef-1111-2222-3333-444455556666" \
  "deadbeef111122223333444455556666" \
  "secretuser" \
  "secret-nas" \
  "tail99999" \
  "secret_ed25519" \
  "secret-luks.key" \
  "/secret/keyfile" \
  "secret-mac-hostname"; do
  assert_not_contains "no leak of $secret" "$TMP/combined" "$secret"
done

# ── 12. Exit-2 error handling ─────────────────────────────────────────────
run_case "help exits 2" 2 bash "$CHECK" --help
run_case "unknown flag exits 2" 2 bash "$CHECK" --bogus-flag
run_case "missing flag arg exits 2" 2 bash "$CHECK" --fstab
run_case "unreadable --fstab exits 2" 2 bash "$CHECK" --fstab "$TMP/does-not-exist"
run_case "unreadable --crypttab exits 2" 2 bash "$CHECK" --crypttab "$TMP/does-not-exist"
run_case "unreadable --proc-cmdline exits 2" 2 bash "$CHECK" --proc-cmdline "$TMP/does-not-exist"
run_case "unreadable --log exits 2" 2 bash "$CHECK" --log "$TMP/does-not-exist"
run_case "unreadable --sys-block-dir exits 2" 2 bash "$CHECK" --sys-block-dir "$TMP/does-not-exist"
run_case "unreadable --encrypt-script exits 2" 2 bash "$CHECK" --encrypt-script "$TMP/does-not-exist"
run_case "unreadable --factory-reset-lib exits 2" 2 bash "$CHECK" --factory-reset-lib "$TMP/does-not-exist"
run_case "unreadable --snapshot-check-cmd exits 2" 2 bash "$CHECK" --snapshot-check-cmd "$TMP/does-not-exist"

echo "growfs-luks-check-test: $pass passed, $fail failed"
(( fail == 0 ))
