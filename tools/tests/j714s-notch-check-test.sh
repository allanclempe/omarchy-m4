#!/usr/bin/env bash
# Offline unit tests for tools/j714s-notch-check.sh and
# patches/omarchy-m-test-notch-strip.patch (OMS-92).
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SCRIPT="$REPO_ROOT/tools/j714s-notch-check.sh"
PATCH="$REPO_ROOT/patches/omarchy-m-test-notch-strip.patch"

pass=0
fail=0

assert_eq() {
  local label=$1 expected=$2 actual=$3
  if [[ $expected == "$actual" ]]; then
    pass=$((pass + 1))
  else
    printf 'FAIL: %s (expected=%s actual=%s)\n' "$label" "$expected" "$actual" >&2
    fail=$((fail + 1))
  fi
}

assert_contains() {
  local label=$1 needle=$2 haystack=$3
  if [[ $haystack == *"$needle"* ]]; then
    pass=$((pass + 1))
  else
    printf 'FAIL: %s (missing %q)\n' "$label" "$needle" >&2
    fail=$((fail + 1))
  fi
}

assert_not_contains() {
  local label=$1 needle=$2 haystack=$3
  if [[ $haystack != *"$needle"* ]]; then
    pass=$((pass + 1))
  else
    printf 'FAIL: %s (unexpected %q)\n' "$label" "$needle" >&2
    fail=$((fail + 1))
  fi
}

assert_grep() {
  local label=$1 pattern=$2 file=$3
  if grep -qE -- "$pattern" "$file"; then
    pass=$((pass + 1))
  else
    printf 'FAIL: %s (pattern %s not found in %s)\n' "$label" "$pattern" "$file" >&2
    fail=$((fail + 1))
  fi
}

assert_not_grep() {
  local label=$1 pattern=$2 file=$3
  if ! grep -qiE -- "$pattern" "$file"; then
    pass=$((pass + 1))
  else
    printf 'FAIL: %s (unexpected pattern %s in %s)\n' "$label" "$pattern" "$file" >&2
    fail=$((fail + 1))
  fi
}

# --- 1. Patch structure & hygiene ---
assert_eq "patch exists and non-empty" "1" "$([[ -s $PATCH ]] && echo 1 || echo 0)"
assert_grep "standard a/b prefix on checks.py" '^diff --git a/cli/omarchy_m_test/checks\.py b/cli/omarchy_m_test/checks\.py$' "$PATCH"
assert_grep "standard a/b prefix on scripts.py" '^diff --git a/cli/omarchy_m_test/scripts\.py b/cli/omarchy_m_test/scripts\.py$' "$PATCH"
assert_grep "standard a/b prefix on test_core_checks.py" '^diff --git a/cli/tests/test_core_checks\.py b/cli/tests/test_core_checks\.py$' "$PATCH"
assert_grep "patch defines _connector_notch" '^\+def _connector_notch\(' "$PATCH"
assert_grep "patch defines _chosen_show_notch" '^\+def _chosen_show_notch\(' "$PATCH"
assert_grep "patch defines _notch_strip" '^\+def _notch_strip\(' "$PATCH"
assert_grep "patch checks aurora,show-notch" 'aurora,show-notch' "$PATCH"
assert_grep "patch includes PROLED XDR 3024x1986" '3024x1986' "$PATCH"
assert_grep "patch includes PROLED XDR 3472x2266" '3472x2266' "$PATCH"
assert_not_grep "no AI attribution in patch" 'co-authored-by|claude|anthropic|gemini|antigravity|openai' "$PATCH"
assert_not_grep "no AI attribution in check script" 'co-authored-by|claude|anthropic|gemini|antigravity|openai' "$SCRIPT"

if bash -n "$SCRIPT"; then
  pass=$((pass + 1))
else
  printf 'FAIL: bash -n %s\n' "$SCRIPT" >&2
  fail=$((fail + 1))
fi

if command -v shellcheck >/dev/null 2>&1; then
  if shellcheck "$SCRIPT"; then
    pass=$((pass + 1))
  else
    printf 'FAIL: shellcheck %s\n' "$SCRIPT" >&2
    fail=$((fail + 1))
  fi
fi

# --- 2. Fixture builder ---
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

make_j714s_fixture() {
  local dir=$1
  mkdir -p \
    "$dir/dt/chosen" \
    "$dir/dt/soc/dcp@48ae00000" \
    "$dir/sys/class/drm/card1" \
    "$dir/sys/class/drm/card2" \
    "$dir/sys/class/drm/card2-DP-1" \
    "$dir/sys/class/drm/card2-eDP-1" \
    "$dir/sys/module/appledrm/parameters" \
    "$dir/etc_modprobe" \
    "$dir/run_modprobe" \
    "$dir/local_modprobe" \
    "$dir/usr_modprobe"

  printf 'apple,j714s\0apple,t6050\0apple,arm-platform\0' >"$dir/dt/compatible"
  printf '1\0' >"$dir/dt/chosen/asahi,show-notch"
  # 74 == 0x0000004a big-endian u32
  printf '\x00\x00\x00\x4a' >"$dir/dt/soc/dcp@48ae00000/apple,notch-height"

  printf 'connected\n' >"$dir/sys/class/drm/card2-eDP-1/status"
  printf 'enabled\n' >"$dir/sys/class/drm/card2-eDP-1/enabled"
  printf 'shown\n' >"$dir/sys/class/drm/card2-eDP-1/notch"
  printf '3024x1964\n' >"$dir/sys/class/drm/card2-eDP-1/modes"
  printf 'Y\n' >"$dir/sys/module/appledrm/parameters/hdmi_audio"

  cat >"$dir/cutouts.json" <<'JSON'
{
  "panels": [
    { "connector": "eDP", "width": 3024, "height": 1964, "top": 64 },
    { "connector": "eDP", "width": 3024, "height": 1986, "top": 96 },
    { "connector": "eDP", "width": 3456, "height": 2234, "top": 64 },
    { "connector": "eDP", "width": 3472, "height": 2266, "top": 96 },
    { "connector": "eDP", "width": 2560, "height": 1664, "top": 56 },
    { "connector": "eDP", "width": 2880, "height": 1864, "top": 56 }
  ]
}
JSON

  cat >"$dir/modinfo.txt" <<'EOF'
hdmi_audio:DP/HDMI audio of external displays (default: on) (bool)
fw27_panel_boot_mode:FW27 internal panel: -1 keep the boot mode (int)
EOF

  cat >"$dir/dmesg.txt" <<'EOF'
Dec 11 07:57:58 archlinux kernel: apple-dcp 48ae00000.dcp: Detected display with notch of 74 pixel (shown)
EOF

  cat >"$dir/hypr.json" <<'JSON'
[{"name": "eDP-1", "width": 3024, "height": 1964, "reserved": [0, 32, 0, 0]}]
JSON

  cat >"$dir/scripts_patched.py" <<'PY'
NOTCH_PARAMETER = "/sys/module/appledrm/parameters/show_notch"
NOTCH_CHOSEN = (
    ("aurora,show-notch", "/proc/device-tree/chosen/aurora,show-notch"),
    ("asahi,show-notch", "/proc/device-tree/chosen/asahi,show-notch"),
)
DRM = "/sys/class/drm"
def _connector_notch(host, connectors):
    return host.read_file(f"{DRM}/{connectors[0]}/notch")
def _chosen_show_notch(host):
    raw = b"1\x00"
    return raw.split(b"\x00", 1)[0]
def display_check(host, system, has_notch=None):
    return []
PY

  cat >"$dir/scripts_unpatched.py" <<'PY'
def display_check(host, system):
    return []
PY

  cat >"$dir/scripts_pr68.py" <<'PY'
NOTCH_PARAMETER = "/sys/module/appledrm/parameters/show_notch"
NOTCH_CHOSEN = "/proc/device-tree/chosen/asahi,show-notch"
def _chosen_shows_notch(host):
    value = host.read_file(NOTCH_CHOSEN)
    return not value or any(value)
def display_check(host, system, has_notch=None):
    return []
PY

  # Upstream-renamed helpers that still implement the real behavior, using keyword-only has_notch (F3/F8)
  cat >"$dir/scripts_upstream_renamed.py" <<'PY'
PARAM = "/sys/module/appledrm/parameters/show_notch"
CHOSEN_PROPS = ("/proc/device-tree/chosen/aurora,show-notch", "/proc/device-tree/chosen/asahi,show-notch")
def check_panel_strip(host, has_notch):
    state = host.read_file(f"/sys/class/drm/card2-eDP-1/notch")
    raw = host.read_file(CHOSEN_PROPS[0])
    return raw.split(b"\x00", 1)[0] == b"1" and state == b"shown\n"
def display_check(host, system, *, has_notch=None):
    return []
PY
}

run_fixture() {
  local dir=$1
  shift
  bash "$SCRIPT" \
    --dt-dir "$dir/dt" \
    --sys-dir "$dir/sys" \
    --etc-modprobe-dir "$dir/etc_modprobe" \
    --run-modprobe-dir "$dir/run_modprobe" \
    --local-modprobe-dir "$dir/local_modprobe" \
    --usr-modprobe-dir "$dir/usr_modprobe" \
    --cutouts-file "$dir/cutouts.json" \
    --modinfo-file "$dir/modinfo.txt" \
    --dmesg-file "$dir/dmesg.txt" \
    --hypr-monitors-file "$dir/hypr.json" \
    "$@"
}

# --- 3. Clean M5 Pro J714s with patched scripts.py ---
F1="$TMP/f1"
make_j714s_fixture "$F1"
out=$(run_fixture "$F1" --scripts-py "$F1/scripts_patched.py" --require-patched-test) && rc=0 || rc=$?
assert_eq "clean j714s exits 0" "0" "$rc"
assert_contains "clean j714s board_identity" "PASS  board_identity: board=j714s soc=t6050 has_notch=yes dt_notch_height=74px" "$out"
assert_contains "clean j714s kernel_notch_iface" "PASS  kernel_notch_iface: mode=runtime_sysfs_and_chosen sysfs_show_notch=absent modinfo_show_notch=absent" "$out"
assert_contains "clean j714s stale_modprobe" "PASS  stale_modprobe: no stale appledrm show_notch modprobe option active" "$out"
assert_contains "clean j714s chosen_show_notch" "PASS  chosen_show_notch: asahi,show-notch='1'" "$out"
assert_contains "clean j714s drm_edp_connector" "PASS  drm_edp_connector: connector=card2-eDP-1 status=connected enabled=enabled notch=shown mode=3024x1964" "$out"
assert_contains "clean j714s cutouts_alignment" "PASS  cutouts_alignment: mode=3024x1964 matched display-cutouts.json (top=64px; hypr=eDP-1 3024x1964 reserved_top=32)" "$out"
assert_contains "clean j714s kernel_log" "PASS  kernel_log: dcp detected 74px notch (shown), zero unknown show_notch warnings" "$out"
assert_contains "clean j714s scripts" "PASS  omarchy_m_test_scripts:" "$out"
assert_contains "clean j714s overall" "result: PASS (0 fail, 0 warn)" "$out"

# --- 4. Large (>200 KiB) kernel log does not trigger E2BIG (F1) ---
F_BIG="$TMP/f_big"
make_j714s_fixture "$F_BIG"
python3 - "$F_BIG/dmesg.txt" <<'PY'
import sys
with open(sys.argv[1], "w") as fh:
    pad = "Dec 11 07:57:57 archlinux kernel: " + ("x" * 100) + "\n"
    for _ in range(1800):
        fh.write(pad)
    fh.write("Dec 11 07:57:58 archlinux kernel: apple-dcp 48ae00000.dcp: Detected display with notch of 74 pixel (shown)\n")
PY
out=$(run_fixture "$F_BIG" --scripts-py "$F_BIG/scripts_patched.py" --require-patched-test) && rc=0 || rc=$?
assert_eq "240 KiB dmesg exits 0 without E2BIG" "0" "$rc"
assert_contains "240 KiB dmesg detects notch" "PASS  kernel_log: dcp detected 74px notch (shown)" "$out"

# --- 5. Live-like m5pro14 (stale asahi-notch.conf, unknown-param dmesg, unpatched scripts.py) ---
F2="$TMP/f2"
make_j714s_fixture "$F2"
printf 'options appledrm show_notch=1\n' >"$F2/usr_modprobe/asahi-notch.conf"
cat >"$F2/dmesg.txt" <<'EOF'
Dec 11 07:57:58 archlinux kernel: appledrm: unknown parameter 'show_notch' ignored
Dec 11 07:57:58 archlinux kernel: apple-dcp 48ae00000.dcp: Detected display with notch of 74 pixel (shown)
EOF
out=$(run_fixture "$F2" --scripts-py "$F2/scripts_unpatched.py") && rc=0 || rc=$?
assert_eq "live-like default exits 0" "0" "$rc"
assert_contains "live-like warns stale_modprobe" "WARN  stale_modprobe: stale appledrm show_notch option active" "$out"
assert_contains "live-like warns kernel_log" "WARN  kernel_log: dcp detected 74px notch (shown), but logged harmless appledrm unknown parameter 'show_notch' ignored" "$out"
assert_contains "live-like warns unpatched scripts" "WARN  omarchy_m_test_scripts:" "$out"
assert_contains "live-like default overall" "result: PASS (0 fail, 3 warn)" "$out"

out=$(run_fixture "$F2" --scripts-py "$F2/scripts_unpatched.py" --require-patched-test) && rc=0 || rc=$?
assert_eq "live-like --require-patched-test exits 1" "1" "$rc"
assert_contains "live-like fails unpatched scripts" "FAIL  omarchy_m_test_scripts:" "$out"
assert_contains "live-like strict overall" "result: FAIL (1 fail, 2 warn)" "$out"

# --- 6. Full kmod search path: /usr/local/lib detected, /run and /etc /dev/null masks respected (F4) ---
ln -s /dev/null "$F2/run_modprobe/asahi-notch.conf"
out=$(run_fixture "$F2" --scripts-py "$F2/scripts_patched.py") && rc=0 || rc=$?
assert_eq "/run mask silences /usr/lib" "0" "$rc"
assert_contains "/run mask passes stale_modprobe" "PASS  stale_modprobe: no stale appledrm show_notch modprobe option active" "$out"

printf 'options appledrm show_notch=1\n' >"$F2/local_modprobe/custom-notch.conf"
out=$(run_fixture "$F2" --scripts-py "$F2/scripts_patched.py") && rc=0 || rc=$?
assert_eq "/usr/local/lib stale option warns" "0" "$rc"
assert_contains "/usr/local/lib stale option reported" "WARN  stale_modprobe: stale appledrm show_notch option active" "$out"
assert_contains "/usr/local/lib path included" "custom-notch.conf:show_notch=1" "$out"

ln -s /dev/null "$F2/etc_modprobe/custom-notch.conf"
out=$(run_fixture "$F2" --scripts-py "$F2/scripts_patched.py") && rc=0 || rc=$?
assert_eq "/etc mask silences /usr/local/lib" "0" "$rc"
assert_contains "/etc mask passes stale_modprobe" "PASS  stale_modprobe: no stale appledrm show_notch modprobe option active" "$out"

# --- 7. Runtime notch=hidden overrides /chosen="1" and fails ---
F3="$TMP/f3"
make_j714s_fixture "$F3"
printf 'hidden\n' >"$F3/sys/class/drm/card2-eDP-1/notch"
printf '3024x1890\n' >"$F3/sys/class/drm/card2-eDP-1/modes"
cat >"$F3/hypr.json" <<'JSON'
[{"name": "eDP-1", "width": 3024, "height": 1890, "reserved": [0, 0, 0, 0]}]
JSON
out=$(run_fixture "$F3" --scripts-py "$F3/scripts_patched.py") && rc=0 || rc=$?
assert_eq "runtime hidden exits 1" "1" "$rc"
assert_contains "runtime hidden fails drm_edp_connector" "FAIL  drm_edp_connector: connector=card2-eDP-1" "$out"
assert_contains "runtime hidden fails cutouts" "FAIL  cutouts_alignment: mode=3024x1890 not in display-cutouts.json" "$out"

# --- 8. Runtime notch=shown overrides /chosen="0" (omarchy-mac-pkgs#283 case) ---
F4="$TMP/f4"
make_j714s_fixture "$F4"
printf '0\0' >"$F4/dt/chosen/asahi,show-notch"
out=$(run_fixture "$F4" --scripts-py "$F4/scripts_patched.py") && rc=0 || rc=$?
assert_eq "runtime shown over chosen=0 exits 0" "0" "$rc"
assert_contains "chosen=0 with runtime shown warns" "WARN  chosen_show_notch: asahi,show-notch='0' at boot, overridden at runtime to notch=shown" "$out"
assert_contains "runtime shown passes connector" "PASS  drm_edp_connector: connector=card2-eDP-1" "$out"

# --- 9. /chosen aurora,show-notch precedence & fallback ---
F5="$TMP/f5"
make_j714s_fixture "$F5"
rm -f "$F5/sys/class/drm/card2-eDP-1/notch"
printf '0\0' >"$F5/dt/chosen/aurora,show-notch"
printf '1\0' >"$F5/dt/chosen/asahi,show-notch"
out=$(run_fixture "$F5" --scripts-py "$F5/scripts_patched.py") && rc=0 || rc=$?
assert_eq "aurora=0 overrides asahi=1 exits 1" "1" "$rc"
assert_contains "aurora=0 fails chosen_show_notch" "FAIL  chosen_show_notch: aurora,show-notch='0' hides notch at boot" "$out"

printf '' >"$F5/dt/chosen/aurora,show-notch"
out=$(run_fixture "$F5" --scripts-py "$F5/scripts_patched.py") && rc=0 || rc=$?
assert_eq "empty aurora falls back to asahi=1 exits 0" "0" "$rc"
assert_contains "fallback chooses asahi=1" "PASS  chosen_show_notch: asahi,show-notch='1'" "$out"

printf '0' >"$F5/dt/chosen/aurora,show-notch"
out=$(run_fixture "$F5" --scripts-py "$F5/scripts_patched.py") && rc=0 || rc=$?
assert_eq "unterminated aurora falls back to asahi=1 exits 0" "0" "$rc"
assert_contains "unterminated fallback chooses asahi=1" "PASS  chosen_show_notch: asahi,show-notch='1'" "$out"

# --- 10. Non-notched Macs (catalogue j873s, j474s, j775c AND unlisted desktop j999d) (F2) ---
for board in j873s j474s j775c j999d; do
  FD="$TMP/fd_$board"
  make_j714s_fixture "$FD"
  printf 'apple,%s\0apple,t6050\0apple,arm-platform\0' "$board" >"$FD/dt/compatible"
  rm -rf "$FD/dt/soc/dcp@48ae00000" "$FD/dt/chosen/asahi,show-notch" "$FD/sys/class/drm/card2-eDP-1"
  printf '' >"$FD/dmesg.txt"
  printf '[]\n' >"$FD/hypr.json"
  out=$(run_fixture "$FD" --scripts-py "$FD/scripts_patched.py") && rc=0 || rc=$?
  assert_eq "non-notched $board exits 0" "0" "$rc"
  assert_contains "$board has_notch=no" "PASS  board_identity: board=$board soc=t6050 has_notch=no" "$out"
  assert_contains "$board overall" "result: PASS (0 fail, 0 warn)" "$out"
done

# --- 11. Legacy kernel with show_notch parameter (Y vs N, and /chosen="0" asymmetry fix F7) ---
F7="$TMP/f7"
make_j714s_fixture "$F7"
rm -f "$F7/sys/class/drm/card2-eDP-1/notch"
printf 'Y\n' >"$F7/sys/module/appledrm/parameters/show_notch"
printf 'options appledrm show_notch=1\n' >"$F7/usr_modprobe/asahi-notch.conf"
out=$(run_fixture "$F7" --scripts-py "$F7/scripts_patched.py") && rc=0 || rc=$?
assert_eq "legacy show_notch=Y exits 0" "0" "$rc"
assert_contains "legacy Y passes iface" "PASS  kernel_notch_iface: mode=legacy_module_param show_notch=Y" "$out"
assert_contains "legacy Y passes modprobe" "PASS  stale_modprobe: legacy show_notch configured" "$out"

# Legacy show_notch=Y + /chosen="0\0" should WARN (not FAIL) on chosen_show_notch
printf '0\0' >"$F7/dt/chosen/asahi,show-notch"
out=$(run_fixture "$F7" --scripts-py "$F7/scripts_patched.py") && rc=0 || rc=$?
assert_eq "legacy show_notch=Y with chosen=0 exits 0" "0" "$rc"
assert_contains "legacy Y overrides chosen=0 with WARN" "WARN  chosen_show_notch: asahi,show-notch='0' at boot, overridden by legacy appledrm show_notch=Y" "$out"

# Legacy show_notch=N + absent /chosen + short mode must FAIL both kernel_notch_iface and chosen_show_notch
printf 'N\n' >"$F7/sys/module/appledrm/parameters/show_notch"
rm -f "$F7/dt/chosen/asahi,show-notch"
printf '3024x1890\n' >"$F7/sys/class/drm/card2-eDP-1/modes"
out=$(run_fixture "$F7" --scripts-py "$F7/scripts_patched.py") && rc=0 || rc=$?
assert_eq "legacy show_notch=N exits 1" "1" "$rc"
assert_contains "legacy N fails iface" "FAIL  kernel_notch_iface: mode=legacy_module_param show_notch='N'" "$out"
assert_contains "legacy N fails chosen_show_notch" "FAIL  chosen_show_notch: no valid /chosen show-notch string" "$out"

# --- 12. PROLED XDR 3024x1986 on card2-eDP-2 without notch sysfs ---
F8="$TMP/f8"
make_j714s_fixture "$F8"
mv "$F8/sys/class/drm/card2-eDP-1" "$F8/sys/class/drm/card2-eDP-2"
rm -f "$F8/sys/class/drm/card2-eDP-2/notch"
printf '3024x1986\n' >"$F8/sys/class/drm/card2-eDP-2/modes"
cat >"$F8/hypr.json" <<'JSON'
[{"name": "eDP-2", "width": 3024, "height": 1986, "reserved": [0, 48, 0, 0]}]
JSON
out=$(run_fixture "$F8" --scripts-py "$F8/scripts_patched.py") && rc=0 || rc=$?
assert_eq "PROLED eDP-2 3024x1986 exits 0" "0" "$rc"
assert_contains "PROLED eDP-2 passes connector" "PASS  drm_edp_connector: connector=card2-eDP-2 status=connected enabled=enabled notch=absent mode=3024x1986" "$out"
assert_contains "PROLED eDP-2 passes cutouts" "PASS  cutouts_alignment: mode=3024x1986 matched display-cutouts.json (top=96px" "$out"

# --- 13. scripts.py behavioral AST + sibling checks.py verification (F3) ---
out=$(run_fixture "$F1" --scripts-py "$F1/scripts_pr68.py") && rc=0 || rc=$?
assert_eq "partial pr68 default exits 0" "0" "$rc"
assert_contains "partial pr68 warns" "WARN  omarchy_m_test_scripts:" "$out"
assert_contains "partial pr68 reason" "partial_pr68_missing_runtime_or_string_parse" "$out"
out=$(run_fixture "$F1" --scripts-py "$F1/scripts_pr68.py" --require-patched-test) && rc=0 || rc=$?
assert_eq "partial pr68 strict exits 1" "1" "$rc"
assert_contains "partial pr68 strict fails" "FAIL  omarchy_m_test_scripts:" "$out"

out=$(run_fixture "$F1" --scripts-py "$F1/scripts_upstream_renamed.py" --require-patched-test) && rc=0 || rc=$?
assert_eq "upstream-renamed helpers pass strict" "0" "$rc"
assert_contains "upstream-renamed passes scripts" "PASS  omarchy_m_test_scripts:" "$out"

# Sibling checks.py missing 'notch' must fail --require-patched-test
PKG_DIR="$TMP/pkg_test/omarchy_m_test"
mkdir -p "$PKG_DIR"
cp "$F1/scripts_patched.py" "$PKG_DIR/scripts.py"
cat >"$PKG_DIR/checks.py" <<'PY'
def display_check(ctx):
    return scripts.display_check(ctx.host, _system(ctx))
PY
out=$(run_fixture "$F1" --scripts-py "$PKG_DIR/scripts.py" --require-patched-test) && rc=0 || rc=$?
assert_eq "unpatched sibling checks.py fails strict" "1" "$rc"
assert_contains "unpatched sibling checks.py reason" "checks_py_missing_notch_fact" "$out"

cat >"$PKG_DIR/checks.py" <<'PY'
def display_check(ctx):
    return scripts.display_check(ctx.host, _system(ctx), ctx.catalogue.hardware_fact(ctx.machine.board, "notch"))
PY
out=$(run_fixture "$F1" --scripts-py "$PKG_DIR/scripts.py" --require-patched-test) && rc=0 || rc=$?
assert_eq "patched sibling checks.py passes strict" "0" "$rc"
assert_contains "patched sibling checks.py reason" "checks_py_passes_notch" "$out"

# Sibling checks.py using a module constant via hardware_fact(...) also passes (F8)
cat >"$PKG_DIR/checks.py" <<'PY'
NOTCH_FACT = "notch"
def display_check(ctx):
    return scripts.display_check(ctx.host, _system(ctx), has_notch=ctx.catalogue.hardware_fact(ctx.machine.board, NOTCH_FACT))
PY
out=$(run_fixture "$F1" --scripts-py "$PKG_DIR/scripts.py" --require-patched-test) && rc=0 || rc=$?
assert_eq "sibling checks.py hardware_fact constant passes strict" "0" "$rc"
assert_contains "sibling checks.py hardware_fact constant reason" "checks_py_passes_notch" "$out"

# --- 14. Multi-eDP selection edge cases (F6) ---
# 14a. Connected card2-eDP-1 without notch sysfs must NOT be overwritten by disconnected card1-eDP-1 with notch=hidden
F9="$TMP/f9"
make_j714s_fixture "$F9"
rm -f "$F9/sys/class/drm/card2-eDP-1/notch"
mkdir -p "$F9/sys/class/drm/card1-eDP-1"
printf 'disconnected\n' >"$F9/sys/class/drm/card1-eDP-1/status"
printf 'hidden\n' >"$F9/sys/class/drm/card1-eDP-1/notch"
out=$(run_fixture "$F9" --scripts-py "$F9/scripts_patched.py") && rc=0 || rc=$?
assert_eq "disconnected notch does not override connected eDP" "0" "$rc"
assert_contains "keeps connected card2-eDP-1" "PASS  drm_edp_connector: connector=card2-eDP-1 status=connected" "$out"

# 14b. Pre-notch-sysfs with two eDP entries (same status): card1-eDP-1 empty modes, card2-eDP-1 has 3024x1964
F10="$TMP/f10"
make_j714s_fixture "$F10"
rm -f "$F10/sys/class/drm/card2-eDP-1/notch"
mkdir -p "$F10/sys/class/drm/card1-eDP-1"
printf 'connected\n' >"$F10/sys/class/drm/card1-eDP-1/status"
printf '' >"$F10/sys/class/drm/card1-eDP-1/modes"
out=$(run_fixture "$F10" --scripts-py "$F10/scripts_patched.py") && rc=0 || rc=$?
assert_eq "empty-modes card1 falls through to card2 modes" "0" "$rc"
assert_contains "selects card2-eDP-1 with 3024x1964" "PASS  drm_edp_connector: connector=card2-eDP-1 status=connected enabled=enabled notch=absent mode=3024x1964" "$out"

# --- 15. CLI validation & non-explicit env overrides ---
out=$(bash "$SCRIPT" --help 2>&1) && rc=0 || rc=$?
assert_eq "--help exits 2" "2" "$rc"
assert_contains "--help shows usage" "usage: j714s-notch-check.sh" "$out"

out=$(bash "$SCRIPT" --unknown-flag 2>&1) && rc=0 || rc=$?
assert_eq "unknown flag exits 2" "2" "$rc"

out=$(bash "$SCRIPT" --dt-dir "$TMP/no-such-dir" 2>&1) && rc=0 || rc=$?
assert_eq "unreadable explicit --dt-dir exits 2" "2" "$rc"

out=$(bash "$SCRIPT" --scripts-py "$TMP/no-such-file" 2>&1) && rc=0 || rc=$?
assert_eq "unreadable explicit --scripts-py exits 2" "2" "$rc"

out=$(SCRIPTS_PY="$TMP/missing-scripts.py" run_fixture "$F1") && rc=0 || rc=$?
assert_eq "non-explicit unreadable SCRIPTS_PY does not exit 2" "0" "$rc"
assert_contains "non-explicit unreadable SCRIPTS_PY warns" "WARN  omarchy_m_test_scripts:" "$out"

printf 'j714s-notch-check-test: %d passed, %d failed\n' "$pass" "$fail"
(( fail == 0 ))
