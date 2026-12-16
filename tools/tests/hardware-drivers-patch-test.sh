#!/usr/bin/env bash
# Host tests for patches/omarchy-m-test-hardware-drivers-t6041.patch.
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/../.." && pwd)
PATCH="$REPO_ROOT/patches/omarchy-m-test-hardware-drivers-t6041.patch"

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
    printf 'FAIL: %s (unexpected pattern %s found in %s)\n' "$label" "$pattern" "$file" >&2
    fail=$((fail + 1))
  fi
}

assert_eq "patch exists and non-empty" "1" "$([[ -s $PATCH ]] && echo 1 || echo 0)"
assert_grep "standard a/b prefix on inventory.py" '^diff --git a/cli/omarchy_m_test/inventory\.py b/cli/omarchy_m_test/inventory\.py$' "$PATCH"
assert_grep "standard a/b prefix on test_inventory.py" '^diff --git a/cli/tests/test_inventory\.py b/cli/tests/test_inventory\.py$' "$PATCH"
assert_grep "adds apple,atc-handoff" '^\+    "apple,atc-handoff",$' "$PATCH"
assert_grep "adds apple,cluster-pwrgate" '^\+    "apple,cluster-pwrgate",$' "$PATCH"
assert_grep "adds cache" '^\+    "cache",$' "$PATCH"
assert_grep "widens pattern for display-power and cluster-pwrgate" '^\+UNBOUND_BY_DESIGN_PATTERN = re\.compile\(r"apple,t\[0-9\]\{4\}-\(cluster-cpufreq\|cluster-pwrgate\|display-power\)"\)$' "$PATCH"
assert_grep "adds T6050 Centauri fn1 helper" '^\+def _is_centauri_t6050_alpha\(' "$PATCH"
assert_grep "adds unit test for Linux 7.3 by-design unbound nodes" '^\+    def test_linux_7_3_by_design_unbound_nodes_are_not_unclaimed\(self\):$' "$PATCH"
assert_grep "adds unit test for T6050 Centauri Alpha fn1 ownership" '^\+    def test_t6050_centauri_alpha_is_by_design_only_when_sibling_fn0_uses_t6050_driver\(self\):$' "$PATCH"
assert_not_grep "no attribution strings in patch" 'co-authored-by|claude|anthropic|gemini|antigravity|openai' "$PATCH"

# If the host has an installed omarchy_m_test/inventory.py, verify the runtime hunk applies cleanly to a temp copy.
LIVE_INV="$HOME/.local/share/lab/engine/553a6b9a05bbc402/omarchy-m-test/omarchy_m_test/inventory.py"
if [[ -r $LIVE_INV ]]; then
  TMP=$(mktemp -d)
  trap 'rm -rf "$TMP"' EXIT
  mkdir -p "$TMP/cli/omarchy_m_test"
  cp "$LIVE_INV" "$TMP/cli/omarchy_m_test/inventory.py"
  if (cd "$TMP" && git apply --include=cli/omarchy_m_test/inventory.py "$PATCH"); then
    pass=$((pass + 1))
  else
    printf 'FAIL: runtime hunk failed to apply cleanly to installed lab 0.2.3 inventory.py\n' >&2
    fail=$((fail + 1))
  fi
  if python3 -m py_compile "$TMP/cli/omarchy_m_test/inventory.py"; then
    pass=$((pass + 1))
  else
    printf 'FAIL: patched inventory.py failed py_compile\n' >&2
    fail=$((fail + 1))
  fi
fi

printf 'hardware-drivers-patch-test: %d passed, %d failed\n' "$pass" "$fail"
((fail == 0))
