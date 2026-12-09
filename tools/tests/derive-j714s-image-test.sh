#!/bin/bash
# Offline unit tests for tools/derive-j714s-image (OMS-83).
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
script=$here/../derive-j714s-image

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
    bad "$label (missing '$needle')"
  fi
}

make_base_root() {
  local dir=$1
  mkdir -p "$dir/etc/pacman.d/hooks" \
           "$dir/usr/share/libalpm/hooks" \
           "$dir/usr/lib/omarchy-aurora" \
           "$dir/usr/local/lib/omarchy-j714s"
  cat > "$dir/etc/pacman.conf" <<'EOF'
[options]
IgnorePkg = uboot-aurora wluma
Color

[omarchy]
Server = https://pkgs.omarchy.org/edge/$arch

[asahi-alarm]
Server = https://github.com/asahi-alarm/asahi-alarm/releases/download/aarch64

[core]
Include = /etc/pacman.d/mirrorlist
EOF
  echo "[Trigger]" > "$dir/usr/share/libalpm/hooks/00-omarchy-m5-boot-guard.hook"
  printf '#!/bin/sh\nexit 0\n' > "$dir/usr/lib/omarchy-aurora/m5-boot-guard"
  chmod +x "$dir/usr/lib/omarchy-aurora/m5-boot-guard"
  echo "[Trigger]" > "$dir/etc/pacman.d/hooks/96-omarchy-j714s-boot-ctxr.hook"
  printf '#!/bin/sh\nexit 0\n' > "$dir/usr/local/lib/omarchy-j714s/update-boot-ctxr"
  chmod +x "$dir/usr/local/lib/omarchy-j714s/update-boot-ctxr"
  printf '#!/bin/sh\necho AQ_DRM_DEVICES=/dev/dri/by-path/platform-display-subsystem-card\n' > "$dir/usr/lib/omarchy-aurora/aurora-m5-display-env"
  chmod +x "$dir/usr/lib/omarchy-aurora/aurora-m5-display-env"
}

# 1. Dry-run leaves rootfs untouched
make_base_root "$work/dry"
rc=0
out=$(bash "$script" --root "$work/dry" --dry-run 2>&1) || rc=$?
assert_eq "dry-run exits 0" "$rc" "0"
assert_contains "dry-run logs profile drop-in" "$out" "[dry-run] would install"
[[ ! -e "$work/dry/etc/profile.d/60-aurora-m5-display.sh" ]] && ok "dry-run does not create profile drop-in" || bad "dry-run created profile drop-in"
grep -q '^\[asahi-alarm\]' "$work/dry/etc/pacman.conf" && ok "dry-run leaves pacman.conf untouched" || bad "dry-run modified pacman.conf"

# 2. Full derivation applies overlay and passes verification
make_base_root "$work/apply"
rc=0
out=$(bash "$script" --root "$work/apply" 2>&1) || rc=$?
assert_eq "apply exits 0" "$rc" "0"
assert_contains "apply reports PASS" "$out" "derive-j714s-image: PASS (0 issues)"
[[ -r "$work/apply/etc/profile.d/60-aurora-m5-display.sh" ]] && ok "profile drop-in installed" || bad "profile drop-in missing"
[[ -r "$work/apply/etc/systemd/system/greetd.service.d/20-aurora-m5-wait-for-display.conf" ]] && ok "greetd wait drop-in installed" || bad "greetd wait drop-in missing"
[[ -r "$work/apply/etc/pacman.d/omarchy-m5.conf" ]] && ok "omarchy-m5.conf written" || bad "omarchy-m5.conf missing"
! grep -q '^\[asahi-alarm\]' "$work/apply/etc/pacman.conf" && ok "[asahi-alarm] removed" || bad "[asahi-alarm] still present"
grep -q 'speakerguardd-v2' "$work/apply/etc/pacman.conf" && ok "missing M5 holds appended" || bad "missing M5 holds not appended"

# 3. Idempotent second run keeps exactly one Include line and passes --check
rc=0
out=$(bash "$script" --root "$work/apply" 2>&1) || rc=$?
assert_eq "second apply exits 0" "$rc" "0"
inc_count=$(grep -c 'Include = /etc/pacman.d/omarchy-m5.conf' "$work/apply/etc/pacman.conf")
assert_eq "exactly one omarchy-m5.conf Include line" "$inc_count" "1"

rc=0
out=$(bash "$script" --root "$work/apply" --check 2>&1) || rc=$?
assert_eq "--check on derived root exits 0" "$rc" "0"

# 4. --check catches source_profile = false in greetd/config.toml
mkdir -p "$work/apply/etc/greetd"
printf '[general]\nsource_profile = false\n' > "$work/apply/etc/greetd/config.toml"
rc=0
out=$(bash "$script" --root "$work/apply" --check 2>&1) || rc=$?
assert_eq "--check fails when greetd disables source_profile" "$rc" "1"
assert_contains "source_profile=false flagged" "$out" "check:greetd_source_profile: FAIL"
rm -f "$work/apply/etc/greetd/config.toml"

# 5. --check catches missing boot guard
rm -f "$work/apply/usr/lib/omarchy-aurora/m5-boot-guard"
rc=0
out=$(bash "$script" --root "$work/apply" --check 2>&1) || rc=$?
assert_eq "--check fails when m5-boot-guard missing" "$rc" "1"
assert_contains "missing m5-boot-guard flagged" "$out" "check:boot_guard_bin: FAIL"

# 6. CLI usage errors exit 2
rc=0
bash "$script" >/dev/null 2>&1 || rc=$?
assert_eq "missing --root exits 2" "$rc" "2"

rc=0
bash "$script" --root "$work/nope" >/dev/null 2>&1 || rc=$?
assert_eq "nonexistent --root exits 2" "$rc" "2"

echo "derive-j714s-image-test: $pass passed, $fail failed"
(( fail == 0 ))
