#!/usr/bin/env bash
# Offline unit tests for tools/j714s-drivers-check.sh and
# patches/omarchy-m-test-hardware-drivers-t6050.patch (OMS-91).
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/../.." && pwd)
SCRIPT="$REPO_ROOT/tools/j714s-drivers-check.sh"
PATCH="$REPO_ROOT/patches/omarchy-m-test-hardware-drivers-t6050.patch"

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
assert_grep "standard a/b prefix on inventory.py" '^diff --git a/cli/omarchy_m_test/inventory\.py b/cli/omarchy_m_test/inventory\.py$' "$PATCH"
assert_grep "standard a/b prefix on test_inventory.py" '^diff --git a/cli/tests/test_inventory\.py b/cli/tests/test_inventory\.py$' "$PATCH"
assert_grep "patch adds apple,atc-handoff" '^\+    "apple,atc-handoff",$' "$PATCH"
assert_grep "patch adds apple,cluster-pwrgate" '^\+    "apple,cluster-pwrgate",$' "$PATCH"
assert_grep "patch adds cache" '^\+    "cache",$' "$PATCH"
assert_grep "patch widens UNBOUND_BY_DESIGN_PATTERN" '^\+UNBOUND_BY_DESIGN_PATTERN = re\.compile\(r"apple,t\[0-9\]\{4\}-\(cluster-cpufreq\|cluster-pwrgate\|display-power\)"\)$' "$PATCH"
assert_grep "patch defines CENTAURI_ALPHA" '^\+CENTAURI_ALPHA = "pci106b,1902"$' "$PATCH"
assert_grep "patch defines CENTAURI_T6050_DRIVER" '^\+CENTAURI_T6050_DRIVER = "apple_centauri_t6050"$' "$PATCH"
assert_grep "patch defines _is_centauri_t6050_alpha" '^\+def _is_centauri_t6050_alpha\(' "$PATCH"
assert_grep "patch gates AUTO_MANAGED_PMGR on deferrals_read" '^\+            elif deferrals_read and bool\(AUTO_MANAGED_PMGR\.intersection\(compatibles\)\) and _is_auto_managed_off\(host, path\):$' "$PATCH"
assert_not_grep "no AI attribution in patch" 'co-authored-by|claude|anthropic|gemini|antigravity|openai' "$PATCH"
assert_not_grep "no AI attribution in check script" 'co-authored-by|claude|anthropic|gemini|antigravity|openai' "$SCRIPT"

# Syntax check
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

# --- 2. Build reusable M5 Pro J714s offline fixture ---
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

make_j714s_fixture() {
  local dir=$1
  mkdir -p "$dir/dt/firmware/atc0-handoff" \
    "$dir/dt/soc@200000000/power-gate@28062c000" \
    "$dir/dt/soc@200000000/sep@502600000" \
    "$dir/dt/soc@200000000/phy@2a3000000" \
    "$dir/dt/soc@200000000/usb@2a2280000" \
    "$dir/dt/soc/spi@505108000/fingerprint@0" \
    "$dir/dt/pcie@1cb0000000/pci@0,0/control@0,0" \
    "$dir/dt/pcie@1cb0000000/pci@0,0/wifi@0,1" \
    "$dir/dt/pcie@1cb0000000/pci@0,0/bluetooth@0,2" \
    "$dir/dt/l2-cache-mcluster0" \
    "$dir/dt/l2-cache-mcluster1" \
    "$dir/dt/l3-cache-pcluster" \
    "$dir/sys/devices/platform/firmware:atc0-handoff" \
    "$dir/sys/devices/platform/soc@200000000/28062c000.power-gate" \
    "$dir/sys/devices/platform/soc/505108000.spi/spi_master/spi0/spi0.0" \
    "$dir/sys/devices/platform/1cb0000000.pcie/pci0000:00/0000:00:00.0/0000:01:00.0" \
    "$dir/sys/devices/platform/1cb0000000.pcie/pci0000:00/0000:00:00.0/0000:01:00.1" \
    "$dir/sys/devices/platform/1cb0000000.pcie/pci0000:00/0000:00:00.0/0000:01:00.2" \
    "$dir/sys/devices/platform/l2-cache-mcluster0" \
    "$dir/sys/devices/platform/l2-cache-mcluster1" \
    "$dir/sys/devices/platform/l3-cache-pcluster" \
    "$dir/sys/devices/system/cpu/cpu0/cache/index2" \
    "$dir/sys/devices/system/cpu/cpu10/cache/index3" \
    "$dir/sys/class/net/wlan0"

  printf 'apple,j714s\0apple,t6050\0apple,arm-platform\0' > "$dir/dt/compatible"

  # ATC0 handoff + 2 disabled target phandles (0x50, 0x51)
  printf 'apple,atc-handoff\0' > "$dir/dt/firmware/atc0-handoff/compatible"
  printf '\x00\x00\x00\x50' > "$dir/dt/firmware/atc0-handoff/apple,phy"
  printf '\x00\x00\x00\x50\x00\x00\x00\x51' > "$dir/dt/firmware/atc0-handoff/apple,devices"
  printf 'apple,t6050-combo-phy\0' > "$dir/dt/soc@200000000/phy@2a3000000/compatible"
  printf 'disabled\0' > "$dir/dt/soc@200000000/phy@2a3000000/status"
  printf '\x00\x00\x00\x50' > "$dir/dt/soc@200000000/phy@2a3000000/phandle"
  printf 'apple,t6050-dwc3\0' > "$dir/dt/soc@200000000/usb@2a2280000/compatible"
  printf 'disabled\0' > "$dir/dt/soc@200000000/usb@2a2280000/status"
  printf '\x00\x00\x00\x51' > "$dir/dt/soc@200000000/usb@2a2280000/phandle"
  printf 'OF_FULLNAME=/firmware/atc0-handoff\n' > "$dir/sys/devices/platform/firmware:atc0-handoff/uevent"

  # Cluster pwrgate
  printf 'apple,t6050-cluster-pwrgate\0apple,cluster-pwrgate\0' > "$dir/dt/soc@200000000/power-gate@28062c000/compatible"
  printf 'OF_FULLNAME=/soc@200000000/power-gate@28062c000\n' > "$dir/sys/devices/platform/soc@200000000/28062c000.power-gate/uevent"

  # Cache nodes
  for c in l2-cache-mcluster0 l2-cache-mcluster1 l3-cache-pcluster; do
    printf 'cache\0' > "$dir/dt/$c/compatible"
    printf 'OF_FULLNAME=/%s\n' "$c" > "$dir/sys/devices/platform/$c/uevent"
  done
  printf '2\n' > "$dir/sys/devices/system/cpu/cpu0/cache/index2/level"
  printf '3\n' > "$dir/sys/devices/system/cpu/cpu10/cache/index3/level"

  # Centauri N1 PCI functions
  printf 'pci106b,1900\0' > "$dir/dt/pcie@1cb0000000/pci@0,0/control@0,0/compatible"
  printf 'pci106b,1902\0' > "$dir/dt/pcie@1cb0000000/pci@0,0/wifi@0,1/compatible"
  printf 'pci106b,1903\0' > "$dir/dt/pcie@1cb0000000/pci@0,0/bluetooth@0,2/compatible"
  cat > "$dir/sys/devices/platform/1cb0000000.pcie/pci0000:00/0000:00:00.0/0000:01:00.0/uevent" <<'EOF'
DRIVER=apple_centauri_t6050
OF_FULLNAME=/pcie@1cb0000000/pci@0,0/control@0,0
EOF
  cat > "$dir/sys/devices/platform/1cb0000000.pcie/pci0000:00/0000:00:00.0/0000:01:00.1/uevent" <<'EOF'
OF_FULLNAME=/pcie@1cb0000000/pci@0,0/wifi@0,1
EOF
  cat > "$dir/sys/devices/platform/1cb0000000.pcie/pci0000:00/0000:00:00.0/0000:01:00.2/uevent" <<'EOF'
DRIVER=btcentauri_t6050
OF_FULLNAME=/pcie@1cb0000000/pci@0,0/bluetooth@0,2
EOF
  ln -s "../../../devices/platform/1cb0000000.pcie/pci0000:00/0000:00:00.0/0000:01:00.0" "$dir/sys/class/net/wlan0/device"

  # SEP disabled + Mesa fingerprint unbound
  printf 'apple,t6050-sep\0apple,sep\0' > "$dir/dt/soc@200000000/sep@502600000/compatible"
  printf 'disabled\0' > "$dir/dt/soc@200000000/sep@502600000/status"
  printf 'apple,mesa-fingerprint\0' > "$dir/dt/soc/spi@505108000/fingerprint@0/compatible"
  printf 'OF_FULLNAME=/soc/spi@505108000/fingerprint@0\n' > "$dir/sys/devices/platform/soc/505108000.spi/spi_master/spi0/spi0.0/uevent"

  # Empty deferred, config, kallsyms, interrupts, modinfo, unpatched & patched inventory.py
  : > "$dir/deferred"
  cat > "$dir/config" <<'EOF'
CONFIG_APPLE_CLUSTER_PWRGATE=y
CONFIG_APPLE_SEP=m
EOF
  cat > "$dir/kallsyms" <<'EOF'
ffff000000001000 t apple_cluster_pwrgate_init
EOF
  cat > "$dir/interrupts" <<'EOF'
  165: 6 PCI-MSI-0000:01:00.1 0 Edge centauri_t6050
  167: 2435 PCI-MSI-0000:01:00.1 2 Edge centauri_t6050
EOF
  printf 'sensor_spi_mode:uint\n' > "$dir/modinfo"
  cat > "$dir/inv_unpatched.py" <<'EOF'
UNBOUND_BY_DESIGN = frozenset({"apple,cluster-cpufreq", "arm,armv8-timer"})
EOF
  cat > "$dir/inv_patched.py" <<'EOF'
UNBOUND_BY_DESIGN = frozenset({"apple,atc-handoff", "apple,cluster-pwrgate", "cache"})
CENTAURI_ALPHA = "pci106b,1902"
CENTAURI_T6050_DRIVER = "apple_centauri_t6050"
EOF
}

# --- 3. Default M5 Pro fixture (unpatched inventory.py -> PASS with 2 warns) ---
F1="$TMP/f1"
make_j714s_fixture "$F1"
rc=0
out=$(bash "$SCRIPT" \
  --dt-dir "$F1/dt" --sys-dir "$F1/sys" --deferred-file "$F1/deferred" \
  --config-file "$F1/config" --kallsyms-file "$F1/kallsyms" \
  --interrupts-file "$F1/interrupts" --touchid-on-file "$F1/no-touchid" \
  --modinfo-file "$F1/modinfo" --inventory-py "$F1/inv_unpatched.py") || rc=$?
assert_eq "J714s baseline exit 0" "0" "$rc"
assert_contains "J714s board identity" "PASS  board_identity: compatible=apple,j714s, apple,t6050, apple,arm-platform" "$out"
assert_contains "J714s 0 deferred" "PASS  devices_deferred: 0 deferred devices" "$out"
assert_contains "J714s atc handoff" "PASS  atc_handoff: bootloader descriptor unbound by design: /firmware/atc0-handoff(devices=2 disabled=2 okay=0)" "$out"
assert_contains "J714s cluster pwrgate" "PASS  cluster_pwrgate: early_initcall unbound by design (nodes=1 CONFIG_APPLE_CLUSTER_PWRGATE=y kallsyms=present)" "$out"
assert_contains "J714s cache nodes" "PASS  dt_cache_nodes: 3 DT cache descriptors consumed by cacheinfo (L2,L3)" "$out"
assert_contains "J714s centauri alpha owned by fn0" "PASS  centauri_alpha: 0000:01:00.1(owned_by_sibling_fn0=apple_centauri_t6050 msi_irqs=2 net=wlan0)" "$out"
assert_contains "J714s mesa flags disabled SEP nuance" "note=maclab_90_needs_disabled_sep_support" "$out"
assert_contains "J714s 0 unexpected unclaimed" "PASS  other_unclaimed: 0 unexpected unclaimed DT nodes" "$out"
assert_contains "J714s unpatched inventory warns" "WARN  omarchy_m_test_inventory: unpatched" "$out"
assert_contains "J714s baseline result" "result: PASS (0 fail, 2 warn)" "$out"

# --- 4. --require-patched-inventory fails on unpatched, passes on patched ---
rc=0
out=$(bash "$SCRIPT" \
  --dt-dir "$F1/dt" --sys-dir "$F1/sys" --deferred-file "$F1/deferred" \
  --config-file "$F1/config" --kallsyms-file "$F1/kallsyms" \
  --interrupts-file "$F1/interrupts" --touchid-on-file "$F1/no-touchid" \
  --modinfo-file "$F1/modinfo" --inventory-py "$F1/inv_unpatched.py" \
  --require-patched-inventory) || rc=$?
assert_eq "require-patched fails on unpatched" "1" "$rc"
assert_contains "require-patched FAIL line" "FAIL  omarchy_m_test_inventory: unpatched" "$out"

rc=0
out=$(bash "$SCRIPT" \
  --dt-dir "$F1/dt" --sys-dir "$F1/sys" --deferred-file "$F1/deferred" \
  --config-file "$F1/config" --kallsyms-file "$F1/kallsyms" \
  --interrupts-file "$F1/interrupts" --touchid-on-file "$F1/no-touchid" \
  --modinfo-file "$F1/modinfo" --inventory-py "$F1/inv_patched.py" \
  --require-patched-inventory) || rc=$?
assert_eq "require-patched passes on patched" "0" "$rc"
assert_contains "patched inventory PASS line" "PASS  omarchy_m_test_inventory: patched" "$out"
assert_contains "patched result" "result: PASS (0 fail, 1 warn)" "$out"

# --- 5. Non-T6050 apple_centauri on fn0 with unbound 0x1902 MUST FAIL ---
F2="$TMP/f2"
make_j714s_fixture "$F2"
cat > "$F2/sys/devices/platform/1cb0000000.pcie/pci0000:00/0000:00:00.0/0000:01:00.0/uevent" <<'EOF'
DRIVER=apple_centauri
OF_FULLNAME=/pcie@1cb0000000/pci@0,0/control@0,0
EOF
rc=0
out=$(bash "$SCRIPT" \
  --dt-dir "$F2/dt" --sys-dir "$F2/sys" --deferred-file "$F2/deferred" \
  --config-file "$F2/config" --kallsyms-file "$F2/kallsyms" \
  --interrupts-file "$F2/interrupts" --touchid-on-file "$F2/no-touchid" \
  --modinfo-file "$F2/modinfo" --inventory-py "$F2/inv_patched.py") || rc=$?
assert_eq "non-T6050 unbound 1902 fails" "1" "$rc"
assert_contains "non-T6050 centauri_alpha fails" "FAIL  centauri_alpha: 0000:01:00.1(unbound sibling_fn0_driver=apple_centauri)" "$out"
assert_contains "non-T6050 other_unclaimed flags pci106b,1902" "FAIL  other_unclaimed: 1 unexpected unclaimed: pci106b,1902(1)" "$out"

# --- 6. Directly bound 0x1902 (non-T6050 working) PASSES ---
cat >> "$F2/sys/devices/platform/1cb0000000.pcie/pci0000:00/0000:00:00.0/0000:01:00.1/uevent" <<'EOF'
DRIVER=apple_centauri
EOF
rc=0
out=$(bash "$SCRIPT" \
  --dt-dir "$F2/dt" --sys-dir "$F2/sys" --deferred-file "$F2/deferred" \
  --config-file "$F2/config" --kallsyms-file "$F2/kallsyms" \
  --interrupts-file "$F2/interrupts" --touchid-on-file "$F2/no-touchid" \
  --modinfo-file "$F2/modinfo" --inventory-py "$F2/inv_patched.py") || rc=$?
assert_eq "bound 1902 passes" "0" "$rc"
assert_contains "bound 1902 centauri_alpha PASS" "PASS  centauri_alpha: 0000:01:00.1(bound=apple_centauri)" "$out"

# --- 7. Deferred 0000:01:00.1 (empty reason) MUST FAIL ---
F3="$TMP/f3"
make_j714s_fixture "$F3"
printf '0000:01:00.1\t\n' > "$F3/deferred"
rc=0
out=$(bash "$SCRIPT" \
  --dt-dir "$F3/dt" --sys-dir "$F3/sys" --deferred-file "$F3/deferred" \
  --config-file "$F3/config" --kallsyms-file "$F3/kallsyms" \
  --interrupts-file "$F3/interrupts" --touchid-on-file "$F3/no-touchid" \
  --modinfo-file "$F3/modinfo" --inventory-py "$F3/inv_patched.py") || rc=$?
assert_eq "deferred 1902 fails" "1" "$rc"
assert_contains "devices_deferred fails" "FAIL  devices_deferred: 1 deferred (0000:01:00.1)" "$out"
assert_contains "centauri_alpha fails on deferred" "FAIL  centauri_alpha: 0000:01:00.1(deferred=probe_deferred)" "$out"
assert_contains "other_unclaimed fails on deferred 1902" "FAIL  other_unclaimed: 1 unexpected unclaimed: pci106b,1902(1)" "$out"

# --- 8. Fused-off auto-managed PMGR vs always-on PMGR & unreadable deferrals ---
F4="$TMP/f4"
make_j714s_fixture "$F4"
mkdir -p "$F4/dt/pmgr@502280000/power-controller@340" \
  "$F4/sys/devices/platform/502280000.pmgr/502280000.pmgr:power-controller@340"
printf 'apple,t6041-pmgr-pwrstate\0apple,t8103-pmgr-pwrstate\0' > "$F4/dt/pmgr@502280000/power-controller@340/compatible"
: > "$F4/dt/pmgr@502280000/power-controller@340/apple,auto-managed"
printf 'OF_FULLNAME=/pmgr@502280000/power-controller@340\n' > "$F4/sys/devices/platform/502280000.pmgr/502280000.pmgr:power-controller@340/uevent"

rc=0
out=$(bash "$SCRIPT" \
  --dt-dir "$F4/dt" --sys-dir "$F4/sys" --deferred-file "$F4/deferred" \
  --config-file "$F4/config" --kallsyms-file "$F4/kallsyms" \
  --interrupts-file "$F4/interrupts" --touchid-on-file "$F4/no-touchid" \
  --modinfo-file "$F4/modinfo" --inventory-py "$F4/inv_patched.py") || rc=$?
assert_eq "auto-managed off PMGR passes with deferrals read" "0" "$rc"
assert_contains "auto-managed off PMGR 0 unexpected" "PASS  other_unclaimed: 0 unexpected unclaimed DT nodes" "$out"

# Adding apple,always-on makes it FAIL
: > "$F4/dt/pmgr@502280000/power-controller@340/apple,always-on"
rc=0
out=$(bash "$SCRIPT" \
  --dt-dir "$F4/dt" --sys-dir "$F4/sys" --deferred-file "$F4/deferred" \
  --config-file "$F4/config" --kallsyms-file "$F4/kallsyms" \
  --interrupts-file "$F4/interrupts" --touchid-on-file "$F4/no-touchid" \
  --modinfo-file "$F4/modinfo" --inventory-py "$F4/inv_patched.py") || rc=$?
assert_eq "always-on PMGR fails" "1" "$rc"
assert_contains "always-on PMGR flagged" "FAIL  other_unclaimed: 1 unexpected unclaimed: apple,t6041-pmgr-pwrstate(1)" "$out"

# Removing apple,always-on with unreadable devices_deferred (env override) MUST keep PMGR unclaimed
# while pci106b,1902 still passes.
rm -f "$F4/dt/pmgr@502280000/power-controller@340/apple,always-on"
rc=0
out=$(DEFERRED_FILE="$F4/no-such-deferred" bash "$SCRIPT" \
  --dt-dir "$F4/dt" --sys-dir "$F4/sys" \
  --config-file "$F4/config" --kallsyms-file "$F4/kallsyms" \
  --interrupts-file "$F4/interrupts" --touchid-on-file "$F4/no-touchid" \
  --modinfo-file "$F4/modinfo" --inventory-py "$F4/inv_patched.py") || rc=$?
assert_eq "unreadable deferrals keeps auto-managed PMGR unclaimed" "1" "$rc"
assert_contains "unreadable deferrals warns" "WARN  devices_deferred: unreadable" "$out"
assert_contains "unreadable deferrals still passes centauri_alpha" "PASS  centauri_alpha:" "$out"
assert_contains "unreadable deferrals flags PMGR" "FAIL  other_unclaimed: 1 unexpected unclaimed: apple,t6041-pmgr-pwrstate(1)" "$out"

# --- 9. CONFIG_APPLE_CLUSTER_PWRGATE disabled vs cfg=y+empty kallsyms vs unreadable inputs ---
F5="$TMP/f5"
make_j714s_fixture "$F5"
printf '# CONFIG_APPLE_CLUSTER_PWRGATE is not set\n' > "$F5/config"
: > "$F5/kallsyms"
rc=0
out=$(bash "$SCRIPT" \
  --dt-dir "$F5/dt" --sys-dir "$F5/sys" --deferred-file "$F5/deferred" \
  --config-file "$F5/config" --kallsyms-file "$F5/kallsyms" \
  --interrupts-file "$F5/interrupts" --touchid-on-file "$F5/no-touchid" \
  --modinfo-file "$F5/modinfo" --inventory-py "$F5/inv_patched.py") || rc=$?
assert_eq "disabled CLUSTER_PWRGATE fails" "1" "$rc"
assert_contains "cluster_pwrgate FAIL line" "FAIL  cluster_pwrgate:" "$out"

# Explicit CONFIG_APPLE_CLUSTER_PWRGATE=y with empty kallsyms still PASSES (init symbol may be inlined/hidden)
printf 'CONFIG_APPLE_CLUSTER_PWRGATE=y\nCONFIG_APPLE_SEP=m\n' > "$F5/config"
rc=0
out=$(bash "$SCRIPT" \
  --dt-dir "$F5/dt" --sys-dir "$F5/sys" --deferred-file "$F5/deferred" \
  --config-file "$F5/config" --kallsyms-file "$F5/kallsyms" \
  --interrupts-file "$F5/interrupts" --touchid-on-file "$F5/no-touchid" \
  --modinfo-file "$F5/modinfo" --inventory-py "$F5/inv_patched.py") || rc=$?
assert_eq "cfg=y with empty kallsyms passes" "0" "$rc"
assert_contains "cfg=y with empty kallsyms PASS line" "PASS  cluster_pwrgate: early_initcall unbound by design (nodes=1 CONFIG_APPLE_CLUSTER_PWRGATE=y kallsyms=absent)" "$out"

# Unreadable config + unreadable kallsyms warns (unverifiable) instead of failing
rc=0
out=$(CONFIG_FILE="$F5/no-config" KALLSYMS_FILE="$F5/no-kallsyms" bash "$SCRIPT" \
  --dt-dir "$F5/dt" --sys-dir "$F5/sys" --deferred-file "$F5/deferred" \
  --interrupts-file "$F5/interrupts" --touchid-on-file "$F5/no-touchid" \
  --modinfo-file "$F5/modinfo" --inventory-py "$F5/inv_patched.py") || rc=$?
assert_eq "unreadable config+kallsyms warns instead of failing" "0" "$rc"
assert_contains "unreadable config+kallsyms WARN line" "WARN  cluster_pwrgate: unverifiable" "$out"

# --- 10. Unexpected mystery unclaimed DT node & multiple trailing slashes on --dt-dir ---
F6="$TMP/f6"
make_j714s_fixture "$F6"
mkdir -p "$F6/dt/soc/mystery@1000" "$F6/sys/devices/platform/soc/1000.mystery"
printf 'apple,t6050-mystery\0' > "$F6/dt/soc/mystery@1000/compatible"
printf 'OF_FULLNAME=/soc/mystery@1000\n' > "$F6/sys/devices/platform/soc/1000.mystery/uevent"
rc=0
out=$(bash "$SCRIPT" \
  --dt-dir "$F6/dt//" --sys-dir "$F6/sys//" --deferred-file "$F6/deferred" \
  --config-file "$F6/config" --kallsyms-file "$F6/kallsyms" \
  --interrupts-file "$F6/interrupts" --touchid-on-file "$F6/no-touchid" \
  --modinfo-file "$F6/modinfo" --inventory-py "$F6/inv_patched.py") || rc=$?
assert_eq "mystery node with trailing slashes fails" "1" "$rc"
assert_contains "mystery node flagged with trailing slashes" "FAIL  other_unclaimed: 1 unexpected unclaimed: apple,t6050-mystery(1)" "$out"

# --- 10b. Empty sysfs devices & missing pci106b,1902 sysfs device MUST FAIL ---
F7="$TMP/f7"
make_j714s_fixture "$F7"
rm -rf "$F7/sys/devices/platform"
mkdir -p "$F7/sys/devices/platform"
rc=0
out=$(bash "$SCRIPT" \
  --dt-dir "$F7/dt" --sys-dir "$F7/sys" --deferred-file "$F7/deferred" \
  --config-file "$F7/config" --kallsyms-file "$F7/kallsyms" \
  --interrupts-file "$F7/interrupts" --touchid-on-file "$F7/no-touchid" \
  --modinfo-file "$F7/modinfo" --inventory-py "$F7/inv_patched.py") || rc=$?
assert_eq "empty sysfs devices fails" "1" "$rc"
assert_contains "missing pci106b,1902 sysfs device fails centauri_alpha" "FAIL  centauri_alpha: /pcie@1cb0000000/pci@0,0/wifi@0,1(no_sysfs_device)" "$out"
assert_contains "empty sysfs devices fails other_unclaimed" "FAIL  other_unclaimed: no OF_FULLNAME uevents readable" "$out"

# --- 10c. fn0 bound to apple_centauri_t6050 but 0 MSIs and no wlan0 emits WARN ---
F8="$TMP/f8"
make_j714s_fixture "$F8"
: > "$F8/interrupts"
rm -rf "$F8/sys/class/net/wlan0"
rc=0
out=$(bash "$SCRIPT" \
  --dt-dir "$F8/dt" --sys-dir "$F8/sys" --deferred-file "$F8/deferred" \
  --config-file "$F8/config" --kallsyms-file "$F8/kallsyms" \
  --interrupts-file "$F8/interrupts" --touchid-on-file "$F8/no-touchid" \
  --modinfo-file "$F8/modinfo" --inventory-py "$F8/inv_patched.py") || rc=$?
assert_eq "0 MSIs and no netdev warns without failing" "0" "$rc"
assert_contains "0 MSIs and no netdev WARN line" "WARN  centauri_alpha: 0000:01:00.1(owned_by_sibling_fn0=apple_centauri_t6050 msi_irqs=0 net=none issues=no_fn1_msi_irqs,no_netdev_on_fn0)" "$out"

# --- 10d. Comment-only mention in inventory.py MUST NOT pass AST check ---
cat > "$F1/inv_comment_only.py" <<'EOF'
# apple,atc-handoff apple,cluster-pwrgate cache apple_centauri_t6050 pci106b,1902
UNBOUND_BY_DESIGN = frozenset({"apple,cluster-cpufreq"})
EOF
rc=0
out=$(bash "$SCRIPT" \
  --dt-dir "$F1/dt" --sys-dir "$F1/sys" --deferred-file "$F1/deferred" \
  --config-file "$F1/config" --kallsyms-file "$F1/kallsyms" \
  --interrupts-file "$F1/interrupts" --touchid-on-file "$F1/no-touchid" \
  --modinfo-file "$F1/modinfo" --inventory-py "$F1/inv_comment_only.py" \
  --require-patched-inventory) || rc=$?
assert_eq "comment-only inventory.py fails AST check" "1" "$rc"
assert_contains "comment-only inventory.py reports missing rules" "FAIL  omarchy_m_test_inventory: unpatched" "$out"

# --- 11. Auto-discovery prefers newest lab/engine copy by mtime ---
FAKEHOME="$TMP/fakehome"
OLD_ENG="$FAKEHOME/.local/share/lab/engine/ffffffffffffffff/omarchy-m-test/omarchy_m_test"
NEW_ENG="$FAKEHOME/.local/share/lab/engine/0000000000000001/omarchy-m-test/omarchy_m_test"
mkdir -p "$OLD_ENG" "$NEW_ENG"
cp "$F1/inv_unpatched.py" "$OLD_ENG/inventory.py"
cp "$F1/inv_patched.py" "$NEW_ENG/inventory.py"
touch -d '2026-01-01 00:00:00' "$OLD_ENG/inventory.py"
touch -d '2026-12-11 00:00:00' "$NEW_ENG/inventory.py"
rc=0
out=$(HOME="$FAKEHOME" bash "$SCRIPT" \
  --dt-dir "$F1/dt" --sys-dir "$F1/sys" --deferred-file "$F1/deferred" \
  --config-file "$F1/config" --kallsyms-file "$F1/kallsyms" \
  --interrupts-file "$F1/interrupts" --touchid-on-file "$F1/no-touchid" \
  --modinfo-file "$F1/modinfo" --require-patched-inventory) || rc=$?
assert_eq "auto-discovery picks newest engine by mtime" "0" "$rc"
assert_contains "auto-discovery path is newest" "PASS  omarchy_m_test_inventory: patched ($NEW_ENG/inventory.py)" "$out"

# --- 11b. Unset HOME (like lab_exec root environment) must not trip set -u in find_inventory_py ---
rc=0
out=$(env -u HOME bash "$SCRIPT" \
  --dt-dir "$F1/dt" --sys-dir "$F1/sys" --deferred-file "$F1/deferred" \
  --config-file "$F1/config" --kallsyms-file "$F1/kallsyms" \
  --interrupts-file "$F1/interrupts" --touchid-on-file "$F1/no-touchid" \
  --modinfo-file "$F1/modinfo") || rc=$?
assert_eq "unset HOME does not fail under set -u" "0" "$rc"
assert_contains "unset HOME still produces result line" "result: PASS" "$out"

# --- 11c. Non-explicit env overrides INVENTORY_PY and MODINFO_FILE degrade gracefully (unlike CLI flags) ---
rc=0
out=$(INVENTORY_PY="$TMP/no-such-inv.py" MODINFO_FILE="$TMP/no-such-modinfo" bash "$SCRIPT" \
  --dt-dir "$F1/dt" --sys-dir "$F1/sys" --deferred-file "$F1/deferred" \
  --config-file "$F1/config" --kallsyms-file "$F1/kallsyms" \
  --interrupts-file "$F1/interrupts" --touchid-on-file "$F1/no-touchid") || rc=$?
assert_eq "unreadable env INVENTORY_PY/MODINFO_FILE degrades without exit 2" "0" "$rc"
assert_contains "unreadable env INVENTORY_PY warns not_installed" "WARN  omarchy_m_test_inventory: not_installed" "$out"
assert_contains "unreadable env MODINFO_FILE reports sensor_spi_mode=no" "sensor_spi_mode=no" "$out"

rc=0
out=$(INVENTORY_PY="$TMP/no-such-inv.py" bash "$SCRIPT" \
  --dt-dir "$F1/dt" --sys-dir "$F1/sys" --deferred-file "$F1/deferred" \
  --config-file "$F1/config" --kallsyms-file "$F1/kallsyms" \
  --interrupts-file "$F1/interrupts" --touchid-on-file "$F1/no-touchid" \
  --modinfo-file "$F1/modinfo" --require-patched-inventory) || rc=$?
assert_eq "unreadable env INVENTORY_PY fails under --require-patched-inventory" "1" "$rc"

# --- 12. Usage & unreadable explicit files/directories exit 2 ---
rc=0
bash "$SCRIPT" --inventory-py "$TMP/does-not-exist.py" >/dev/null 2>&1 || rc=$?
assert_eq "unreadable explicit --inventory-py exits 2" "2" "$rc"

rc=0
bash "$SCRIPT" --dt-dir "$TMP/no-such-dt" >/dev/null 2>&1 || rc=$?
assert_eq "unreadable explicit --dt-dir exits 2" "2" "$rc"

rc=0
bash "$SCRIPT" --sys-dir "$TMP/no-such-sys" >/dev/null 2>&1 || rc=$?
assert_eq "unreadable explicit --sys-dir exits 2" "2" "$rc"

rc=0
bash "$SCRIPT" --unknown-flag >/dev/null 2>&1 || rc=$?
assert_eq "unknown flag exits 2" "2" "$rc"

printf 'j714s-drivers-check-test: %d passed, %d failed\n' "$pass" "$fail"
((fail == 0))
