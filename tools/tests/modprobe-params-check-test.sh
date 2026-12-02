#!/bin/bash
# Host unit tests for tools/modprobe-params-check.sh and the OMS-62 upstream
# patches (patches/omarchy-mac-pkgs-stale-modprobe.patch and
# patches/omarchy-m-test-display-notch-strip.patch).
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CHECK="$REPO_ROOT/tools/modprobe-params-check.sh"
MAC_PKGS_PATCH="$REPO_ROOT/patches/omarchy-mac-pkgs-stale-modprobe.patch"
MACLAB_PATCH="$REPO_ROOT/patches/omarchy-m-test-display-notch-strip.patch"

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

# ── 1. Patch format sanity (a/ and b/ prefixes, expected paths) ──────────
run_case "omarchy-mac-pkgs patch exists" 0 test -s "$MAC_PKGS_PATCH"
assert_contains "mac-pkgs patch removes vendor asahi-notch.conf" "$MAC_PKGS_PATCH" "diff --git a/omarchy-mac/vendor/modprobe.d/asahi-notch.conf b/omarchy-mac/vendor/modprobe.d/asahi-notch.conf"
assert_contains "mac-pkgs patch adds notch-modprobe-sync" "$MAC_PKGS_PATCH" "diff --git a/omarchy-mac/lib/notch-modprobe-sync b/omarchy-mac/lib/notch-modprobe-sync"
assert_contains "mac-pkgs patch adds touchid-options" "$MAC_PKGS_PATCH" "diff --git a/omarchy-mac/lib/touchid-options b/omarchy-mac/lib/touchid-options"
assert_contains "mac-pkgs patch adds pre-mkinitcpio notch hook" "$MAC_PKGS_PATCH" "diff --git a/omarchy-mac/share/libalpm/hooks/85-omarchy-mac-notch-modprobe.hook b/omarchy-mac/share/libalpm/hooks/85-omarchy-mac-notch-modprobe.hook"
assert_contains "mac-pkgs patch adds touchid-options hook" "$MAC_PKGS_PATCH" "diff --git a/omarchy-mac/share/libalpm/hooks/91-omarchy-mac-touchid-options.hook b/omarchy-mac/share/libalpm/hooks/91-omarchy-mac-touchid-options.hook"
assert_contains "mac-pkgs patch updates touchid-enable" "$MAC_PKGS_PATCH" "diff --git a/omarchy-mac/lib/touchid-enable b/omarchy-mac/lib/touchid-enable"
assert_contains "mac-pkgs patch updates enable-fingerprint" "$MAC_PKGS_PATCH" "diff --git a/omarchy-mac/entrypoints/enable-fingerprint b/omarchy-mac/entrypoints/enable-fingerprint"
assert_contains "mac-pkgs patch adds notch-modprobe-test.sh" "$MAC_PKGS_PATCH" "diff --git a/omarchy-mac/test/notch-modprobe-test.sh b/omarchy-mac/test/notch-modprobe-test.sh"
assert_contains "mac-pkgs patch updates mac-manual 11-on-disk.md" "$MAC_PKGS_PATCH" "diff --git a/mac-manual/content/11-on-disk.md b/mac-manual/content/11-on-disk.md"

run_case "omarchy-m-test patch exists" 0 test -s "$MACLAB_PATCH"
assert_contains "maclab patch updates scripts.py" "$MACLAB_PATCH" "diff --git a/cli/omarchy_m_test/scripts.py b/cli/omarchy_m_test/scripts.py"
assert_contains "maclab patch updates test_core_checks.py" "$MACLAB_PATCH" "diff --git a/cli/tests/test_core_checks.py b/cli/tests/test_core_checks.py"

for p in "$MAC_PKGS_PATCH" "$MACLAB_PATCH"; do
  if grep -Eq '^diff --git [^a]/|^--- [^a/]|^\+\+\+ [^b/]' "$p"; then
    echo "FAIL [patch prefixes $p]: non-standard diff prefix found" >&2
    fail=$((fail + 1))
  else
    pass=$((pass + 1))
  fi
done

# ── 2. Clean Linux 7.3 fixture (patched state -> exit 0) ─────────────────
CLEAN_ETC="$TMP/clean/etc-modprobe.d"
CLEAN_USR="$TMP/clean/usr-modprobe.d"
CLEAN_SYS_MOD="$TMP/clean/sys-module"
CLEAN_SYS_DRM="$TMP/clean/sys-drm"
CLEAN_DT="$TMP/clean/dt-chosen"
mkdir -p "$CLEAN_ETC" "$CLEAN_USR" "$CLEAN_SYS_MOD/appledrm/parameters" \
         "$CLEAN_SYS_DRM/card2-eDP-1" "$CLEAN_DT"

cat >"$CLEAN_ETC/omarchy-mac-touchid.conf" <<'EOF'
# The owner turned on Touch ID; omarchy-mac's disable-fingerprint removes this.
options apple_sep xart_guard=1
EOF
cat >"$CLEAN_ETC/hid_apple-swap-fn-ctrl.conf" <<'EOF'
options hid_apple swap_fn_leftctrl=1
EOF
cat >"$CLEAN_USR/bluetooth-usb.conf" <<'EOF'
options btusb reset=1
EOF
cat >"$CLEAN_USR/gsr-nvidia.conf" <<'EOF'
options nvidia NVreg_PreserveVideoMemoryAllocations=1
EOF
cat >"$TMP/clean/parms.map" <<'EOF'
# Linux 7.3+ J616c module parameter map
appledrm:hdmi_audio,fw27_panel_boot_mode
apple_sep:keystore_only,xart_guard,os_uuid_hi,os_uuid_lo
hid_apple:fnmode,swap_fn_leftctrl
btusb:reset,enable_autosuspend
EOF
: >"$TMP/clean/dmesg.log"
printf 'shown\n' >"$CLEAN_SYS_DRM/card2-eDP-1/notch"
printf 'connected\n' >"$CLEAN_SYS_DRM/card2-eDP-1/status"
printf '1\0' >"$CLEAN_DT/asahi,show-notch"

run_case "clean patched Linux 7.3 state passes" 0 \
  bash "$CHECK" \
    --modprobe-dir "$CLEAN_ETC" \
    --modprobe-dir "$CLEAN_USR" \
    --parm-map "$TMP/clean/parms.map" \
    --dmesg "$TMP/clean/dmesg.log" \
    --sys-module-dir "$CLEAN_SYS_MOD" \
    --sys-drm-dir "$CLEAN_SYS_DRM" \
    --dt-chosen-dir "$CLEAN_DT" \
    --require-notch-shown
assert_contains "clean valid count" "$TMP/stdout" "valid=3 stale=0 missing_mod=1"
assert_contains "clean skips uninstalled nvidia" "$TMP/stdout" "skip missing_module:"
assert_contains "clean runtime notch shown" "$TMP/stdout" "notch_summary: mode=runtime state=shown"
assert_contains "clean result PASS" "$TMP/stdout" "result: PASS (0 issues)"

# --strict-missing-mod turns missing nvidia into exit 1
run_case "strict-missing-mod flags missing module" 1 \
  bash "$CHECK" \
    --modprobe-dir "$CLEAN_ETC" \
    --modprobe-dir "$CLEAN_USR" \
    --parm-map "$TMP/clean/parms.map" \
    --dmesg "$TMP/clean/dmesg.log" \
    --sys-module-dir "$CLEAN_SYS_MOD" \
    --sys-drm-dir "$CLEAN_SYS_DRM" \
    --dt-chosen-dir "$CLEAN_DT" \
    --strict-missing-mod
assert_contains "strict missing_module FAIL" "$TMP/stdout" "FAIL missing_module:"

# ── 3. Unpatched J616c fixture (stale options + kernel log -> exit 1) ────
STALE_ETC="$TMP/stale/etc-modprobe.d"
STALE_USR="$TMP/stale/usr-modprobe.d"
mkdir -p "$STALE_ETC" "$STALE_USR"
cat >"$STALE_ETC/omarchy-mac-touchid.conf" <<'EOF'
options apple_sep xart_writes=1 provision_keybag=1 xart_guard=1
EOF
cat >"$STALE_USR/asahi-notch.conf" <<'EOF'
options appledrm show_notch=1
EOF
cat >"$TMP/stale/dmesg.log" <<'EOF'
Dec 02 21:21:14 my-private-host kernel: appledrm: unknown parameter 'show_notch' ignored
Dec 02 21:21:46 my-private-host kernel: apple_sep: unknown parameter 'xart_writes' ignored
Dec 02 21:21:46 my-private-host kernel: apple_sep: unknown parameter 'provision_keybag' ignored
Dec 02 21:21:50 my-private-host kernel: brcmfmac: joined HomeSecretSSID 198.51.100.99 serial=C02FAKE12345
EOF

run_case "unpatched J616c fixture fails with 6 issues" 1 \
  bash "$CHECK" \
    --modprobe-dir "$STALE_ETC" \
    --modprobe-dir "$STALE_USR" \
    --parm-map "$TMP/clean/parms.map" \
    --dmesg "$TMP/stale/dmesg.log" \
    --sys-module-dir "$CLEAN_SYS_MOD" \
    --sys-drm-dir "$CLEAN_SYS_DRM" \
    --dt-chosen-dir "$CLEAN_DT"
assert_contains "flags appledrm show_notch" "$TMP/stdout" "FAIL stale_param: $STALE_USR/asahi-notch.conf: options appledrm show_notch"
assert_contains "flags apple_sep xart_writes" "$TMP/stdout" "FAIL stale_param: $STALE_ETC/omarchy-mac-touchid.conf: options apple_sep xart_writes"
assert_contains "flags apple_sep provision_keybag" "$TMP/stdout" "FAIL stale_param: $STALE_ETC/omarchy-mac-touchid.conf: options apple_sep provision_keybag"
assert_contains "keeps apple_sep xart_guard valid" "$TMP/stdout" "ok: $STALE_ETC/omarchy-mac-touchid.conf: options apple_sep xart_guard"
assert_contains "flags kernel appledrm show_notch" "$TMP/stdout" "FAIL kernel_unknown_param: module=appledrm param=show_notch count=1"
assert_contains "flags kernel apple_sep xart_writes" "$TMP/stdout" "FAIL kernel_unknown_param: module=apple_sep param=xart_writes count=1"
assert_contains "flags kernel apple_sep provision_keybag" "$TMP/stdout" "FAIL kernel_unknown_param: module=apple_sep param=provision_keybag count=1"
assert_contains "result FAIL 6 issues" "$TMP/stdout" "result: FAIL (6 issues)"
# Privacy: never leak hostname, SSID, IP, or serial from kernel log
assert_not_contains "no hostname leaked" "$TMP/stdout" "my-private-host"
assert_not_contains "no SSID leaked" "$TMP/stdout" "HomeSecretSSID"
assert_not_contains "no IP leaked" "$TMP/stdout" "198.51.100.99"
assert_not_contains "no serial leaked" "$TMP/stdout" "C02FAKE12345"

# ── 4. Basename shadowing and /dev/null masking (modprobe.d(5)) ──────────
MASK_ETC="$TMP/mask/etc-modprobe.d"
MASK_USR="$TMP/mask/usr-modprobe.d"
mkdir -p "$MASK_ETC" "$MASK_USR"
cat >"$MASK_USR/asahi-notch.conf" <<'EOF'
options appledrm show_notch=1
EOF
ln -s /dev/null "$MASK_ETC/asahi-notch.conf"

run_case "/etc/modprobe.d /dev/null symlink masks stale /usr/lib file" 0 \
  bash "$CHECK" \
    --modprobe-dir "$MASK_ETC" \
    --modprobe-dir "$MASK_USR" \
    --parm-map "$TMP/clean/parms.map" \
    --dmesg "$TMP/clean/dmesg.log" \
    --sys-module-dir "$CLEAN_SYS_MOD" \
    --sys-drm-dir "$CLEAN_SYS_DRM" \
    --dt-chosen-dir "$CLEAN_DT"
assert_contains "reports masked file" "$TMP/stdout" "masked: $MASK_ETC/asahi-notch.conf -> /dev/null"
assert_contains "masked count is 1 and stale is 0" "$TMP/stdout" "masked=1 valid=0 stale=0"

# ── 5. Line continuations, quoted values, hyphen/underscore normalization ─
QUOT_ETC="$TMP/quot/etc-modprobe.d"
mkdir -p "$QUOT_ETC"
cat >"$QUOT_ETC/complex.conf" <<'EOF'
# comment line
options apple-sep \
  xart_guard=1 \
  os_uuid_hi="0x1234 5678"
EOF
run_case "continuations, quoted values, and hyphen-to-underscore pass" 0 \
  bash "$CHECK" \
    --modprobe-dir "$QUOT_ETC" \
    --parm-map "$TMP/clean/parms.map" \
    --dmesg "$TMP/clean/dmesg.log" \
    --sys-module-dir "$CLEAN_SYS_MOD" \
    --sys-drm-dir "$CLEAN_SYS_DRM" \
    --dt-chosen-dir "$CLEAN_DT"
assert_contains "parses hyphenated apple-sep xart_guard" "$TMP/stdout" "ok: $QUOT_ETC/complex.conf: options apple-sep xart_guard"
assert_contains "parses quoted os_uuid_hi" "$TMP/stdout" "ok: $QUOT_ETC/complex.conf: options apple-sep os_uuid_hi"

# ── 6. Notch detection modes (legacy Y/N, runtime hidden, boot-policy) ───
LEG_MOD="$TMP/legacy/sys-module"
mkdir -p "$LEG_MOD/appledrm/parameters"
printf 'Y\n' >"$LEG_MOD/appledrm/parameters/show_notch"
run_case "legacy show_notch=Y passes --require-notch-shown" 0 \
  bash "$CHECK" \
    --modprobe-dir "$QUOT_ETC" \
    --parm-map "$TMP/clean/parms.map" \
    --dmesg "$TMP/clean/dmesg.log" \
    --sys-module-dir "$LEG_MOD" \
    --sys-drm-dir "$CLEAN_SYS_DRM" \
    --dt-chosen-dir "$CLEAN_DT" \
    --require-notch-shown
assert_contains "legacy notch shown" "$TMP/stdout" "notch_summary: mode=legacy state=shown"

printf 'N\n' >"$LEG_MOD/appledrm/parameters/show_notch"
run_case "legacy show_notch=N fails --require-notch-shown" 1 \
  bash "$CHECK" \
    --modprobe-dir "$QUOT_ETC" \
    --parm-map "$TMP/clean/parms.map" \
    --dmesg "$TMP/clean/dmesg.log" \
    --sys-module-dir "$LEG_MOD" \
    --sys-drm-dir "$CLEAN_SYS_DRM" \
    --dt-chosen-dir "$CLEAN_DT" \
    --require-notch-shown
assert_contains "legacy notch hidden" "$TMP/stdout" "notch_summary: mode=legacy state=hidden"

HID_DRM="$TMP/hidden/sys-drm"
mkdir -p "$HID_DRM/card2-eDP-1"
printf 'hidden\n' >"$HID_DRM/card2-eDP-1/notch"
run_case "runtime notch=hidden fails --require-notch-shown" 1 \
  bash "$CHECK" \
    --modprobe-dir "$QUOT_ETC" \
    --parm-map "$TMP/clean/parms.map" \
    --dmesg "$TMP/clean/dmesg.log" \
    --sys-module-dir "$CLEAN_SYS_MOD" \
    --sys-drm-dir "$HID_DRM" \
    --dt-chosen-dir "$CLEAN_DT" \
    --require-notch-shown
assert_contains "runtime notch hidden" "$TMP/stdout" "notch_summary: mode=runtime state=hidden"

BOOT_DRM="$TMP/bootpol/sys-drm"
mkdir -p "$BOOT_DRM/card1-eDP-1"
printf 'connected\n' >"$BOOT_DRM/card1-eDP-1/status"
run_case "non-dynamic boot-policy asahi,show-notch=1 passes --require-notch-shown" 0 \
  bash "$CHECK" \
    --modprobe-dir "$QUOT_ETC" \
    --parm-map "$TMP/clean/parms.map" \
    --dmesg "$TMP/clean/dmesg.log" \
    --sys-module-dir "$CLEAN_SYS_MOD" \
    --sys-drm-dir "$BOOT_DRM" \
    --dt-chosen-dir "$CLEAN_DT" \
    --require-notch-shown
assert_contains "boot-policy notch shown" "$TMP/stdout" "notch_summary: mode=boot-policy state=shown"

# ── 7. Large >400 KiB streaming journal without SIGPIPE ──────────────────
BIG_JCTL="$TMP/big-journalctl"
cat >"$BIG_JCTL" <<'EOF'
#!/bin/bash
printf "appledrm: unknown parameter 'show_notch' ignored\n"
awk 'BEGIN { for (i = 0; i < 6000; i++) printf "noise line %06d padding padding padding padding padding padding padding\n", i }'
EOF
chmod +x "$BIG_JCTL"
run_case "large streaming journal has zero SIGPIPE" 1 \
  bash "$CHECK" \
    --modprobe-dir "$QUOT_ETC" \
    --parm-map "$TMP/clean/parms.map" \
    --journalctl-cmd "$BIG_JCTL" \
    --sys-module-dir "$CLEAN_SYS_MOD" \
    --sys-drm-dir "$CLEAN_SYS_DRM" \
    --dt-chosen-dir "$CLEAN_DT"
assert_contains "large journal finds unknown param" "$TMP/stdout" "FAIL kernel_unknown_param: module=appledrm param=show_notch count=1"

# ── 8. modinfo stub + /sys/module fallback (parm + parmtype union) ───────
MODINFO_STUB="$TMP/modinfo-stub"
cat >"$MODINFO_STUB" <<'EOF'
#!/bin/bash
if [[ $1 == "-F" && $2 == "parm" && $3 == "apple_sep" ]]; then
  printf 'xart_guard:Guard xART (i8)\n'
  exit 0
elif [[ $1 == "-F" && $2 == "parmtype" && $3 == "apple_sep" ]]; then
  printf 'os_uuid_hi:u64\n'
  exit 0
fi
exit 1
EOF
chmod +x "$MODINFO_STUB"
run_case "modinfo stub combines -F parm and -F parmtype" 0 \
  bash "$CHECK" \
    --modprobe-dir "$QUOT_ETC" \
    --modinfo-cmd "$MODINFO_STUB" \
    --dmesg "$TMP/clean/dmesg.log" \
    --sys-module-dir "$CLEAN_SYS_MOD" \
    --sys-drm-dir "$CLEAN_SYS_DRM" \
    --dt-chosen-dir "$CLEAN_DT"
assert_contains "modinfo union validates both params" "$TMP/stdout" "valid=2 stale=0"

# ── 9. Usage and unreadable path exit-2 error handling ───────────────────
run_case "unknown flag exits 2" 2 bash "$CHECK" --bogus-flag
run_case "missing modprobe-dir arg exits 2" 2 bash "$CHECK" --modprobe-dir
run_case "nonexistent modprobe-dir exits 2" 2 bash "$CHECK" --modprobe-dir "$TMP/does-not-exist"
run_case "nonexistent parm-map exits 2" 2 bash "$CHECK" --parm-map "$TMP/does-not-exist"
run_case "nonexistent dmesg file exits 2" 2 bash "$CHECK" --dmesg "$TMP/does-not-exist"
run_case "nonexistent sys-module-dir exits 2" 2 bash "$CHECK" --sys-module-dir "$TMP/does-not-exist"
run_case "nonexistent sys-drm-dir exits 2" 2 bash "$CHECK" --sys-drm-dir "$TMP/does-not-exist"
run_case "nonexistent dt-chosen-dir exits 2" 2 bash "$CHECK" --dt-chosen-dir "$TMP/does-not-exist"

# ── 10. Live J616c read-only smoke test (when running on J616c) ──────────
if [[ -r /proc/device-tree/compatible ]] && tr '\0' '\n' </proc/device-tree/compatible | grep -Fxq apple,j616c; then
  set +e
  bash "$CHECK" >"$TMP/live-out" 2>"$TMP/live-err"
  live_rc=$?
  set -e
  if [[ $live_rc -ne 0 && $live_rc -ne 1 ]]; then
    echo "FAIL [live J616c smoke]: unexpected rc=$live_rc" >&2
    fail=$((fail + 1))
  else
    pass=$((pass + 1))
  fi
  assert_contains "live J616c reports notch_summary" "$TMP/live-out" "notch_summary: mode=runtime state=shown"
fi

echo "modprobe-params-check-test: $pass passed, $fail failed"
(( fail == 0 ))
