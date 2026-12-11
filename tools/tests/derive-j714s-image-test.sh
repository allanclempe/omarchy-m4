#!/bin/bash
# Offline unit tests for tools/derive-j714s-image (OMS-83).
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
script=$here/../derive-j714s-image
img_dir=$here/../image

pass=0
fail=0
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

assert_eq() {
  local desc=$1 want=$2 got=$3
  if [[ $want == "$got" ]]; then
    echo "ok: $desc"
    pass=$((pass + 1))
  else
    echo "FAIL: $desc (want '$want', got '$got')" >&2
    fail=$((fail + 1))
  fi
}

assert_contains() {
  local desc=$1 needle=$2 haystack=$3
  if [[ $haystack == *"$needle"* ]]; then
    echo "ok: $desc"
    pass=$((pass + 1))
  else
    echo "FAIL: $desc (missing '$needle')" >&2
    echo "  output: $haystack" >&2
    fail=$((fail + 1))
  fi
}

make_base_root() {
  local dir=$1
  mkdir -p "$dir/usr/share/libalpm/hooks" \
           "$dir/usr/lib/omarchy-aurora" \
           "$dir/etc/pacman.d/hooks" \
           "$dir/usr/local/lib/omarchy-j714s" \
           "$dir/etc/greetd"
  : > "$dir/usr/share/libalpm/hooks/00-omarchy-m5-boot-guard.hook"
  printf '#!/bin/sh\nexit 0\n' > "$dir/usr/lib/omarchy-aurora/m5-boot-guard"
  chmod +x "$dir/usr/lib/omarchy-aurora/m5-boot-guard"
  : > "$dir/etc/pacman.d/hooks/96-omarchy-j714s-boot-ctxr.hook"
  printf '#!/bin/sh\nexit 0\n' > "$dir/usr/local/lib/omarchy-j714s/update-boot-ctxr"
  chmod +x "$dir/usr/local/lib/omarchy-j714s/update-boot-ctxr"
  printf '#!/bin/sh\nexit 0\n' > "$dir/usr/lib/omarchy-aurora/aurora-m5-display-env"
  chmod +x "$dir/usr/lib/omarchy-aurora/aurora-m5-display-env"
  cat > "$dir/etc/greetd/config.toml" <<'TOML'
[terminal]
vt = 1
[default_session]
command = "uwsm start -- hyprland-uwsm.desktop"
user = "greeter"
TOML
  cat > "$dir/etc/pacman.conf" <<'CONF'
[options]
HoldPkg = pacman glibc
IgnorePkg = uboot-aurora wluma

[omarchy]
Server = https://pkgs.omarchy.org/edge/$arch

[asahi-alarm]
Server = https://example.invalid/asahi-alarm

[core]
Include = /etc/pacman.d/mirrorlist
CONF
}

# 1. --dry-run makes zero changes (byte-for-byte pacman.conf check)
r1="$work/r1"
make_base_root "$r1"
sha_before=$(sha256sum "$r1/etc/pacman.conf" | awk '{print $1}')
out=$(bash "$script" --root "$r1" --dry-run 2>&1); rc=$?
sha_after=$(sha256sum "$r1/etc/pacman.conf" | awk '{print $1}')
assert_eq "dry-run exits 0" "0" "$rc"
assert_contains "dry-run mentions profile drop-in" "60-aurora-m5-display.sh" "$out"
assert_eq "dry-run does not create profile drop-in" "0" "$([[ -e $r1/etc/profile.d/60-aurora-m5-display.sh ]] && echo 1 || echo 0)"
assert_eq "dry-run leaves pacman.conf byte-identical" "$sha_before" "$sha_after"

# 2. Full apply + verification + 0644 modes + byte-for-byte idempotency across 3 runs
r2="$work/r2"
make_base_root "$r2"
out=$(bash "$script" --root "$r2" 2>&1); rc=$?
assert_eq "apply exits 0" "0" "$rc"
assert_contains "apply reports PASS" "derive-j714s-image: PASS (0 issues)" "$out"
assert_eq "profile drop-in matches repo asset" "0" "$(cmp -s "$img_dir/60-aurora-m5-display.sh" "$r2/etc/profile.d/60-aurora-m5-display.sh" && echo 0 || echo 1)"
assert_eq "profile drop-in mode is 644" "644" "$(stat -c '%a' "$r2/etc/profile.d/60-aurora-m5-display.sh")"
assert_eq "wait drop-in matches repo asset" "0" "$(cmp -s "$img_dir/20-aurora-m5-wait-for-display.conf" "$r2/etc/systemd/system/greetd.service.d/20-aurora-m5-wait-for-display.conf" && echo 0 || echo 1)"
assert_eq "wait drop-in mode is 644" "644" "$(stat -c '%a' "$r2/etc/systemd/system/greetd.service.d/20-aurora-m5-wait-for-display.conf")"
assert_eq "omarchy-m5.conf mode is 644" "644" "$(stat -c '%a' "$r2/etc/pacman.d/omarchy-m5.conf")"
assert_eq "asahi-alarm removed" "0" "$(grep -c '\[asahi-alarm\]' "$r2/etc/pacman.conf" || true)"

# Byte-for-byte idempotency across 2nd and 3rd runs
cp "$r2/etc/pacman.conf" "$work/r2_run1.conf"
out2=$(bash "$script" --root "$r2" 2>&1); rc2=$?
assert_eq "re-run #2 exits 0" "0" "$rc2"
assert_eq "pacman.conf byte-identical after run #2" "0" "$(cmp -s "$work/r2_run1.conf" "$r2/etc/pacman.conf" && echo 0 || echo 1)"
out3=$(bash "$script" --root "$r2" 2>&1); rc3=$?
assert_eq "re-run #3 exits 0" "0" "$rc3"
assert_eq "pacman.conf byte-identical after run #3" "0" "$(cmp -s "$work/r2_run1.conf" "$r2/etc/pacman.conf" && echo 0 || echo 1)"
assert_eq "exactly one omarchy-m5.conf Include" "1" "$(grep -c '/etc/pacman\.d/omarchy-m5\.conf' "$r2/etc/pacman.conf")"

# 3. --check passes on applied root
out_chk=$(bash "$script" --root "$r2" --check 2>&1); rc_chk=$?
assert_eq "check exits 0 on valid root" "0" "$rc_chk"
assert_contains "check verifies repo order" "check:m5_repo_order: PASS" "$out_chk"

# 4. Release 11 retired holds are stripped on apply and flagged by --check if re-added
r4="$work/r4"
make_base_root "$r4"
cat > "$r4/etc/pacman.conf" <<'CONF'
[options]
IgnorePkg = hyprland-m5 hyprgraphics hyprtoolkit hyprland-guiutils xdg-desktop-portal-hyprland omarchy-hyprland-titlebars linux-aurora m1n1-aurora omarchy-aurora-firmware aurora-sep omarchy omarchy-settings omarchy-mac omarchy-mac-boot alsa-ucm-conf-aurora aurora-audio avd-fw uboot-aurora wluma custom-keep

[omarchy]
Server = https://pkgs.omarchy.org/edge/$arch
CONF
out4=$(bash "$script" --root "$r4" 2>&1); rc4=$?
assert_eq "Release 11 hold list apply exits 0" "0" "$rc4"
ig4=$(grep '^IgnorePkg' "$r4/etc/pacman.conf")
assert_eq "Release 11 retired holds stripped, custom + MIN_M5_HOLDS kept" \
  "IgnorePkg = uboot-aurora wluma custom-keep aurora-speaker-upgrade libfprint-aurora omarchy-brightness-auto speakerguardd-v2" \
  "$ig4"
sed -i 's/^IgnorePkg =.*/& hyprland-m5/' "$r4/etc/pacman.conf"
set +e; out4b=$(bash "$script" --root "$r4" --check 2>&1); rc4b=$?; set -e
assert_eq "check fails when retired hold present" "1" "$rc4b"
assert_contains "check reports retired hold" "retired holds still present: hyprland-m5" "$out4b"

# 5. Inline # comment on IgnorePkg + multiple IgnorePkg lines
r5="$work/r5"
make_base_root "$r5"
cat > "$r5/etc/pacman.conf" <<'CONF'
[options]
IgnorePkg = uboot-aurora # keep uboot-aurora speakerguardd-v2
IgnorePkg = wluma # trailing comment

[omarchy]
Server = https://pkgs.omarchy.org/edge/$arch
CONF
out5=$(bash "$script" --root "$r5" 2>&1); rc5=$?
assert_eq "inline # comment + multiple IgnorePkg exits 0" "0" "$rc5"
assert_eq "speakerguardd-v2 added before comment (not duplicated)" "1" \
  "$(awk '/^IgnorePkg/{sub(/#.*/,""); print}' "$r5/etc/pacman.conf" | grep -o 'speakerguardd-v2' | wc -l)"
assert_contains "trailing comment preserved" "# trailing comment" "$(cat "$r5/etc/pacman.conf")"

# 6. No IgnorePkg / commented #IgnorePkg under [options]
r6="$work/r6"
make_base_root "$r6"
cat > "$r6/etc/pacman.conf" <<'CONF'
[options]
#IgnorePkg =
HoldPkg = pacman glibc

[omarchy]
Server = https://pkgs.omarchy.org/edge/$arch
CONF
out6=$(bash "$script" --root "$r6" 2>&1); rc6=$?
assert_eq "commented #IgnorePkg apply exits 0" "0" "$rc6"
assert_eq "IgnorePkg inserted with exact MIN_M5_HOLDS" \
  "IgnorePkg = aurora-speaker-upgrade libfprint-aurora omarchy-brightness-auto speakerguardd-v2 uboot-aurora wluma" \
  "$(grep '^IgnorePkg' "$r6/etc/pacman.conf")"

# 7. Tab-separated IgnorePkg passes --check
r7="$work/r7"
make_base_root "$r7"
bash "$script" --root "$r7" >/dev/null
printf '[options]\nIgnorePkg =\taurora-speaker-upgrade\tlibfprint-aurora\tomarchy-brightness-auto\tspeakerguardd-v2\tuboot-aurora\twluma\n\nInclude = /etc/pacman.d/omarchy-m5.conf\n\n[omarchy]\nServer = https://pkgs.omarchy.org/edge/$arch\n' > "$r7/etc/pacman.conf"
out7=$(bash "$script" --root "$r7" --check 2>&1); rc7=$?
assert_eq "tab-separated IgnorePkg passes check" "0" "$rc7"

# 8. Inline [omarchy-m5] section and non-canonical Include= below [omarchy] are deduplicated
r8="$work/r8"
make_base_root "$r8"
cat > "$r8/etc/pacman.conf" <<'CONF'
[options]
IgnorePkg = uboot-aurora

[omarchy-m5]
SigLevel = Required
Server = https://example.invalid/old

[omarchy]
Server = https://pkgs.omarchy.org/edge/$arch

Include=/etc/pacman.d/omarchy-m5.conf
CONF
out8=$(bash "$script" --root "$r8" 2>&1); rc8=$?
assert_eq "inline [omarchy-m5] + bottom Include= exits 0" "0" "$rc8"
assert_eq "inline [omarchy-m5] removed" "0" "$(grep -c '\[omarchy-m5\]' "$r8/etc/pacman.conf" || true)"
assert_eq "single canonical Include remains" "1" "$(grep -c '/etc/pacman\.d/omarchy-m5\.conf' "$r8/etc/pacman.conf")"

# 9. Tampered drop-in content fails --check
r9="$work/r9"
make_base_root "$r9"
bash "$script" --root "$r9" >/dev/null
printf '# stale\n' > "$r9/etc/profile.d/60-aurora-m5-display.sh"
set +e; out9=$(bash "$script" --root "$r9" --check 2>&1); rc9=$?; set -e
assert_eq "stale profile drop-in fails check" "1" "$rc9"
assert_contains "check reports content mismatch" "content mismatch" "$out9"

# 10. greetd source_profile = false fails --check
r10="$work/r10"
make_base_root "$r10"
bash "$script" --root "$r10" >/dev/null
printf 'source_profile = false\n' >> "$r10/etc/greetd/config.toml"
set +e; out10=$(bash "$script" --root "$r10" --check 2>&1); rc10=$?; set -e
assert_eq "source_profile=false fails check" "1" "$rc10"
assert_contains "check flags source_profile=false" "check:greetd_source_profile: FAIL" "$out10"

# 11. Missing boot guard fails --check
r11="$work/r11"
make_base_root "$r11"
bash "$script" --root "$r11" >/dev/null
rm -f "$r11/usr/share/libalpm/hooks/00-omarchy-m5-boot-guard.hook"
set +e; out11=$(bash "$script" --root "$r11" --check 2>&1); rc11=$?; set -e
assert_eq "missing boot guard fails check" "1" "$rc11"
assert_contains "check flags boot_guard_hook" "check:boot_guard_hook: FAIL" "$out11"

# 12. --root / is accepted (not rejected with exit 2 as missing --root)
set +e; out12=$(bash "$script" --root / --dry-run 2>&1); rc12=$?; set -e
assert_eq "--root / --dry-run exits 0 (not usage error 2)" "0" "$rc12"
assert_contains "--root / resolves /etc/pacman.conf" "/etc/pacman.conf" "$out12"

# 13. Usage errors exit 2
set +e; bash "$script" --bogus >/dev/null 2>&1; rc13=$?; set -e
assert_eq "unknown option exits 2" "2" "$rc13"
set +e; bash "$script" --root "$work/does-not-exist" >/dev/null 2>&1; rc14=$?; set -e
assert_eq "non-existent root exits 2" "2" "$rc14"

echo "derive-j714s-image-test: $pass passed, $fail failed"
(( fail == 0 ))
