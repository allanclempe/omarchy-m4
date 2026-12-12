#!/bin/bash
# Host tests for tools/dcp-afk-check.sh and
# patches/linux-t6041-dcp-afk-name-fallback.patch (OMS-59).
# Runs as a normal user on any Linux:
#   bash tools/tests/dcp-afk-check-test.sh
set -euo pipefail

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
repo=$(cd -- "$here/../.." && pwd)
checker=$repo/tools/dcp-afk-check.sh
patch=$repo/patches/linux-t6041-dcp-afk-name-fallback.patch

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fails=0
n=0

pass() {
  n=$((n + 1))
  echo "ok: $1"
}

fail() {
  n=$((n + 1))
  fails=$((fails + 1))
  echo "FAIL: $1" >&2
}

expect_rc() {
  local name=$1 want_rc=$2
  shift 2
  local rc=0
  "$@" >"$tmp/out" 2>"$tmp/err" || rc=$?
  if [[ $rc == "$want_rc" ]]; then
    pass "$name"
  else
    fail "$name (exit $rc, want $want_rc; out=$(tr '\n' ' ' <"$tmp/out") err=$(tr '\n' ' ' <"$tmp/err"))"
  fi
}

expect_stdout_contains() {
  local name=$1 needle=$2
  if grep -qF -- "$needle" "$tmp/out"; then
    pass "$name"
  else
    fail "$name (stdout missing '$needle'; got: $(tr '\n' ' ' <"$tmp/out"))"
  fi
}

expect_stderr_contains() {
  local name=$1 needle=$2
  if grep -qF -- "$needle" "$tmp/err"; then
    pass "$name"
  else
    fail "$name (stderr missing '$needle'; got: $(tr '\n' ' ' <"$tmp/err"))"
  fi
}

# --- Kernel log fixtures ---

# Patched 3.1 boot (journalctl format): all 5 T6041 DCPs clean.
cat >"$tmp/log-patched-boot" <<'EOF'
Dec 02 21:21:15 archlinux kernel: apple-dcp 3a2e00000.dcp: AFK[ep:20]: new service system on channel 1
Dec 02 21:21:15 archlinux kernel: apple-dcp 602e00000.dcp: AFK[ep:20]: new service system on channel 1
Dec 02 21:21:15 archlinux kernel: apple-dcp 306e00000.dcp: AFK[ep:20]: new service system on channel 1
Dec 02 21:21:15 archlinux kernel: apple-dcp 606e00000.dcp: AFK[ep:20]: new service system on channel 1
Dec 02 21:21:15 archlinux kernel: apple-dcp 402e00000.dcp: AFK[ep:20]: new service system on channel 1
Dec 02 21:21:15 archlinux kernel: apple-dcp 3a2e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
Dec 02 21:21:15 archlinux kernel: apple-dcp 602e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
Dec 02 21:21:15 archlinux kernel: apple-dcp 306e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
Dec 02 21:21:15 archlinux kernel: apple-dcp 606e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
Dec 02 21:21:15 archlinux kernel: apple-dcp 402e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
Dec 02 21:21:15 archlinux kernel: apple-dcp 306e00000.dcp: AFK[ep:23]: new service disp0-service on channel 1
Dec 02 21:21:15 archlinux kernel: apple-dcp 3a2e00000.dcp: AFK[ep:23]: new service disp0-service on channel 1
Dec 02 21:21:15 archlinux kernel: apple-dcp 602e00000.dcp: AFK[ep:23]: new service disp0-service on channel 1
Dec 02 21:21:15 archlinux kernel: apple-dcp 606e00000.dcp: AFK[ep:23]: new service disp0-service on channel 1
Dec 02 21:21:15 archlinux kernel: apple-dcp 402e00000.dcp: DCP booted
EOF

# Patched boot + wake (dmesg format).
cat >"$tmp/log-patched-wake" <<'EOF'
[    4.210000] apple-dcp 402e00000.dcp: AFK[ep:20]: new service system on channel 1
[    4.212000] apple-dcp 402e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
[    4.250000] apple-dcp 402e00000.dcp: DCP booted
[  120.000000] PM: suspend entry (deep)
[  150.100000] PM: suspend exit
[  150.250000] apple-dcp 402e00000.dcp: AFK[ep:20]: new service system on channel 1
[  150.252000] apple-dcp 402e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
EOF

# Unpatched 2.3 live J616c fixture (exact AFK[ep:20] -2 line on 402e00000.dcp).
cat >"$tmp/log-unpatched-23" <<'EOF'
Dec 02 21:21:15 archlinux kernel: apple-dcp 3a2e00000.dcp: AFK[ep:20]: new service system on channel 1
Dec 02 21:21:15 archlinux kernel: apple-dcp 602e00000.dcp: AFK[ep:20]: new service system on channel 1
Dec 02 21:21:15 archlinux kernel: apple-dcp 306e00000.dcp: AFK[ep:20]: new service system on channel 1
Dec 02 21:21:15 archlinux kernel: apple-dcp 606e00000.dcp: AFK[ep:20]: new service system on channel 1
Dec 02 21:21:15 archlinux kernel: apple-dcp 402e00000.dcp: AFK[ep:20]: failed to extract init props: -2
Dec 02 21:21:15 archlinux kernel: apple-dcp 3a2e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
Dec 02 21:21:15 archlinux kernel: apple-dcp 602e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
Dec 02 21:21:15 archlinux kernel: apple-dcp 306e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
Dec 02 21:21:15 archlinux kernel: apple-dcp 606e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
Dec 02 21:21:15 archlinux kernel: apple-dcp 402e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
EOF

# Clean boot followed by post-wake AFK init-prop error.
cat >"$tmp/log-wake-error" <<'EOF'
[    4.210000] apple-dcp 402e00000.dcp: AFK[ep:20]: new service system on channel 1
[    4.212000] apple-dcp 402e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
[  120.000000] PM: suspend entry (deep)
[  150.100000] PM: suspend exit
[  150.250000] apple-dcp 402e00000.dcp: AFK[ep:20]: failed to extract init props: -2
EOF

# Boot + wake multiple errors across ep:20 and ep:23.
cat >"$tmp/log-multi-errors" <<'EOF'
[    4.210000] apple-dcp 402e00000.dcp: AFK[ep:20]: failed to extract init props: -2
[    4.212000] apple-dcp 402e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
[  120.000000] PM: suspend exit
[  120.100000] apple-dcp 402e00000.dcp: AFK[ep:20]: failed to extract init props: -2
[  120.101000] apple-dcp 402e00000.dcp: AFK[ep:23]: failed to extract init props: -2
EOF

# Malformed EPIC identity (-22 / -EINVAL preserved by parser.c).
cat >"$tmp/log-einval" <<'EOF'
[    4.210000] apple-dcp 402e00000.dcp: AFK[ep:20]: failed to extract init props: -22
[    4.212000] apple-dcp 402e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
EOF

# Both -2 and -22 errors in the same boot.
cat >"$tmp/log-both-errnos" <<'EOF'
[    4.210000] apple-dcp 402e00000.dcp: AFK[ep:20]: failed to extract init props: -2
[    4.211000] apple-dcp 402e00000.dcp: AFK[ep:23]: failed to extract init props: -22
[    4.212000] apple-dcp 402e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
EOF

# Parse failure in parse() before parse_epic_service_init().
cat >"$tmp/log-parse-error" <<'EOF'
[    4.210000] apple-dcp 402e00000.dcp: AFK[ep:20]: Failed to parse service init props for system
[    4.212000] apple-dcp 402e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
EOF

# Missing powerlog-service binding (no errors, only system).
cat >"$tmp/log-no-powerlog" <<'EOF'
[    4.210000] apple-dcp 402e00000.dcp: AFK[ep:20]: new service system on channel 1
EOF

# powerlog-service bound, system absent, no errors.
cat >"$tmp/log-no-system" <<'EOF'
[    4.212000] apple-dcp 402e00000.dcp: AFK[ep:20]: new service powerlog-service on channel 3
EOF

# Empty log.
: >"$tmp/log-empty"

# Large (>256 KiB) logs to guard against SIGPIPE under pipefail.
cp "$tmp/log-unpatched-23" "$tmp/log-large-err"
cp "$tmp/log-patched-boot" "$tmp/log-large-clean"
for i in $(seq 1 4000); do
  printf '[  %04d.000000] kernel padding line beyond pipe buffer size for sigpipe test\n' "$i" >>"$tmp/log-large-err"
  printf '[  %04d.000000] kernel padding line beyond pipe buffer size for sigpipe test\n' "$i" >>"$tmp/log-large-clean"
done

# --- Functional test cases ---
expect_rc "patched 3.1 mock boot passes default check" 0 \
  bash "$checker" --dmesg "$tmp/log-patched-boot"
expect_stdout_contains "patched boot reports 5 powerlog-service bindings" "powerlog_service=5"
expect_stdout_contains "patched boot reports 5 system bindings" "system=5"

expect_rc "patched 3.1 mock boot passes --device 402e00000.dcp --require-system" 0 \
  bash "$checker" --dmesg "$tmp/log-patched-boot" --device 402e00000.dcp --require-system
expect_stdout_contains "scoped 402e00000.dcp reports system=1 powerlog_service=1" "system=1 powerlog_service=1"

expect_rc "patched boot + wake passes --require-system --require-wake" 0 \
  bash "$checker" --dmesg "$tmp/log-patched-wake" --device 402e00000.dcp --require-system --require-wake
expect_stdout_contains "patched wake reports wakes: 1" "wakes: 1"
expect_stdout_contains "patched wake reports zero init-prop errors" "afk_init_prop_errors: total=0 boot=0 wake=0 detail=none"

expect_rc "unpatched 2.3 live J616c log fails default check" 1 \
  bash "$checker" --dmesg "$tmp/log-unpatched-23"
expect_stdout_contains "unpatched 2.3 reports 402e00000.dcp:ep:20:-2(x1)" "detail=402e00000.dcp:ep:20:-2(x1)"
expect_stderr_contains "unpatched 2.3 stderr mentions PR #3768" "aurora-silicon/linux#3768"

expect_rc "unpatched 2.3 scoped to 402e00000.dcp --require-system fails on both error and missing system" 1 \
  bash "$checker" --dmesg "$tmp/log-unpatched-23" --device 402e00000.dcp --require-system
expect_stderr_contains "scoped 2.3 stderr flags missing system service" "no AFK[ep:20] system service binding"

expect_rc "unpatched 2.3 scoped to clean external DCP 3a2e00000.dcp passes" 0 \
  bash "$checker" --dmesg "$tmp/log-unpatched-23" --device 3a2e00000.dcp --require-system

expect_rc "post-wake AFK init-prop -2 error fails" 1 \
  bash "$checker" --dmesg "$tmp/log-wake-error"
expect_stdout_contains "post-wake error accounts boot=0 wake=1" "afk_init_prop_errors: total=1 boot=0 wake=1"

expect_rc "multiple boot and wake errors across ep:20 and ep:23 fail" 1 \
  bash "$checker" --dmesg "$tmp/log-multi-errors"
expect_stdout_contains "multiple errors account total=3 boot=1 wake=2" "afk_init_prop_errors: total=3 boot=1 wake=2"
expect_stdout_contains "multiple errors list both ep:20(x2) and ep:23(x1)" "402e00000.dcp:ep:20:-2(x2),402e00000.dcp:ep:23:-2(x1)"

expect_rc "malformed EPIC dictionary -22 (-EINVAL) fails" 1 \
  bash "$checker" --dmesg "$tmp/log-einval"
expect_stderr_contains "EINVAL stderr flags malformed EPIC property" "-22/-EINVAL"

expect_rc "combined -2 and -22 errors fail with both hints" 1 \
  bash "$checker" --dmesg "$tmp/log-both-errnos"
expect_stderr_contains "combined stderr mentions both -ENOENT and -EINVAL" "includes -2/-ENOENT missing EPIC identity and -22/-EINVAL malformed EPIC props"

expect_rc "AFK parse error fails" 1 \
  bash "$checker" --dmesg "$tmp/log-parse-error"
expect_stdout_contains "parse error counts total=1 boot=1 wake=0" "afk_parse_errors: total=1 boot=1 wake=0"

expect_rc "missing powerlog-service binding fails" 1 \
  bash "$checker" --dmesg "$tmp/log-no-powerlog"
expect_stderr_contains "missing powerlog stderr explains absence" "no AFK[ep:20] powerlog-service binding"

expect_rc "missing system binding passes without --require-system" 0 \
  bash "$checker" --dmesg "$tmp/log-no-system"

expect_rc "missing system binding fails with --require-system" 1 \
  bash "$checker" --dmesg "$tmp/log-no-system" --require-system

expect_rc "missing wake fails with --require-wake" 1 \
  bash "$checker" --dmesg "$tmp/log-patched-boot" --require-wake

expect_rc "empty kernel log fails" 1 \
  bash "$checker" --dmesg "$tmp/log-empty"

expect_rc "large (>256 KiB) log with early -2 error fails without SIGPIPE" 1 \
  bash "$checker" --dmesg "$tmp/log-large-err"

expect_rc "large (>256 KiB) clean log passes without SIGPIPE" 0 \
  bash "$checker" --dmesg "$tmp/log-large-clean"

expect_rc "DMESG_FILE and DCP_DEVICE env overrides work" 0 \
  env DMESG_FILE="$tmp/log-patched-boot" DCP_DEVICE="402e00000.dcp" \
    bash "$checker" --require-system

# --- Exit-2 usage and input error cases ---
expect_rc "unknown option exits 2" 2 \
  bash "$checker" --unknown-flag

expect_rc "missing --dmesg value exits 2" 2 \
  bash "$checker" --dmesg

expect_rc "unreadable/missing --dmesg file exits 2" 2 \
  bash "$checker" --dmesg "$tmp/does-not-exist"

# No journalctl or dmesg on PATH -> exits 2 cleanly.
mkdir -p "$tmp/empty-bin"
expect_rc "unavailable live log source exits 2" 2 \
  env PATH="$tmp/empty-bin" /bin/bash "$checker"

# --- Verify patches/linux-t6041-dcp-afk-name-fallback.patch ---
if [[ -f $patch ]] &&
   git apply --numstat "$patch" >"$tmp/stat" 2>"$tmp/stat-err" &&
   grep -qF -- 'drivers/gpu/drm/apple/afk.c' "$tmp/stat" &&
   grep -qF -- 'drivers/gpu/drm/apple/dcp-internal.h' "$tmp/stat" &&
   grep -qF -- 'drivers/gpu/drm/apple/dcp.c' "$tmp/stat" &&
   grep -qF -- 'drivers/gpu/drm/apple/parser.c' "$tmp/stat" &&
   grep -qF -- 'tools/asahi/dcpext26-startup-tests.py' "$tmp/stat" &&
   grep -qF -- 'tools/testing/selftests/drivers/gpu/apple-dcp/boot.py' "$tmp/stat" &&
   grep -qF -- 'tools/testing/selftests/drivers/gpu/apple-dcp/edid.py' "$tmp/stat" &&
   grep -qF -- '+	bool afk_name_fallback;' "$patch" &&
   [[ $(grep -cF -- '+	.afk_name_fallback = true,' "$patch") -eq 2 ]] &&
   grep -qF -- '+	if (!ret && (!parsed_unit || !parsed_name || !parsed_class))' "$patch" &&
   grep -qF -- 'Signed-off-by: Diljit Singh <hey@djdev.me>' "$patch" &&
   grep -qF -- 'Signed-off-by: Allan Clempe <allan.clempe@gmail.com>' "$patch" &&
   awk '/^---$/ { exit 0 } /^[A-Za-z-]+-[Bb]y:/ && $0 != "Signed-off-by: Diljit Singh <hey@djdev.me>" && $0 != "Signed-off-by: Allan Clempe <allan.clempe@gmail.com>" { exit 1 }' "$patch"; then
  pass "T6041 AFK name-fallback patch parses cleanly with all 7 files and human-only sign-off"
else
  fail "T6041 AFK name-fallback patch missing expected files, hunks, or clean attribution"
fi

# Apply core driver hunks to minimal pre-patch fixtures.
mkdir -p "$tmp/tree/drivers/gpu/drm/apple"
cat >"$tmp/tree/drivers/gpu/drm/apple/afk.c" <<'EOF'
static void afk_recv_handle_init(struct apple_dcp_afkep *ep, u32 channel,
		      ep->dcp->hw.firmware_compat == DCP_FIRMWARE_H17P) ||
		     ep->dcp->v27_j714s ||
		     (ep->dcp->fw_compat == DCP_FIRMWARE_V_27_0 &&
		      dcp_has_external_output(ep->dcp)) ||
		     (ep->dcp->v27_sleep_transport && !strcmp(name, "md-manager")))) {
			/*
			 * H17G and firmware-27 T8142 can omit EPIC identity
			 * for powerlog-service. J716c's sleep transport
			 * admits only md-manager by name here.
			 */
			epic_name = NULL;
			epic_class = NULL;
EOF

cat >"$tmp/tree/drivers/gpu/drm/apple/dcp-internal.h" <<'EOF'
struct apple_dcp_hw_data {
	 * properties after it are not parsed (afk_recv_handle_init()).
	 */
	bool afk_announced_names;
	/*
	 * How long AFK waits for the firmware to start or stop an endpoint
	 * and to answer a command or service call (afk_timeout_ms()); zero
EOF

cat >"$tmp/tree/drivers/gpu/drm/apple/dcp.c" <<'EOF'
static const struct apple_dcp_hw_data apple_dcp_hw_t6030 = {
	.iboot_handoff = "apple,t6030-handoff",
	.num_dptx_ports = 1,
};

static const struct apple_dcp_hw_data apple_dcp_hw_t8122 = {
static const struct apple_dcp_hw_data apple_dcp_hw_t6041 = {
	.iboot_handoff = "apple,t6041-handoff",
	.num_dptx_ports = 2,
};

static const struct apple_dcp_hw_data apple_dcp_hw_t6041_dcpext = {
EOF

cat >"$tmp/tree/drivers/gpu/drm/apple/parser.c" <<'EOF'
			break;
	}

	if (!parsed_unit || !parsed_name || !parsed_class)
		ret = -ENOENT;

	if (ret) {
EOF

if git -C "$tmp/tree" apply --check \
     --include=drivers/gpu/drm/apple/afk.c \
     --include=drivers/gpu/drm/apple/dcp-internal.h \
     --include=drivers/gpu/drm/apple/dcp.c \
     --include=drivers/gpu/drm/apple/parser.c \
     "$patch" 2>"$tmp/apply-err"; then
  pass "core driver hunks (afk.c, dcp-internal.h, dcp.c, parser.c) apply cleanly to pre-patch fixtures"
else
  fail "core driver fixture apply failed: $(cat "$tmp/apply-err")"
fi

if ((fails)); then
  echo "dcp-afk-check tests: $fails of $n failed" >&2
  exit 1
fi
echo "dcp-afk-check tests: $n passed"
