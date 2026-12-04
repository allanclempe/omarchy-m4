#!/bin/bash
# Tests the J616c Plymouth wait-drm and plymouth-quit handoff helpers (OMS-74).
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
quit_helper=$repo/tools/image/j616c-plymouth-quit
quit_dropin=$repo/tools/image/60-j616c-plymouth-handoff.conf
wait_helper=$repo/tools/image/j616c-plymouth-wait-drm
wait_dropin=$repo/tools/image/60-j616c-plymouth-wait-drm.conf
initcpio_hook=$repo/tools/image/j616c-plymouth-wait-drm.initcpio
mkinitcpio_conf=$repo/tools/image/96-j616c-plymouth-wait-drm.conf

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

pass() {
  echo "ok - $*"
}

bash -n "$quit_helper" "$wait_helper" "$initcpio_hook" "$mkinitcpio_conf"
grep -Fq 'ExecStart=-/usr/local/lib/omarchy-j616c/plymouth-quit' "$quit_dropin" ||
  fail "quit drop-in does not invoke /usr/local/lib/omarchy-j616c/plymouth-quit"
grep -Fq 'ExecStartPre=-/usr/local/lib/omarchy-j616c/plymouth-wait-drm' "$wait_dropin" ||
  fail "wait drop-in does not invoke /usr/local/lib/omarchy-j616c/plymouth-wait-drm"
pass "syntax and drop-in wiring are valid"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/bin" "$work/run"

cat >"$work/bin/plymouth" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$PLYMOUTH_LOG"
exit "${PLYMOUTH_RC:-0}"
EOF
chmod +x "$work/bin/plymouth"

cat >"$work/bin/systemctl" <<'EOF'
#!/bin/bash
case "$1" in
  is-active)
    unit=${@: -1}
    case " ${SYSTEMCTL_ACTIVE:-} " in
      *" $unit "*) exit 0 ;;
      *) exit 3 ;;
    esac
    ;;
  list-jobs)
    printf '%s\n' "${SYSTEMCTL_JOBS:-}"
    exit 0
    ;;
esac
exit 1
EOF
chmod +x "$work/bin/systemctl"

run_quit() {
  local handoff=$work/run/handoff
  rm -f "$handoff" "$work/plymouth.log"
  OMARCHY_PLYMOUTH_HANDOFF_FILE=$handoff \
    OMARCHY_NO_DESKTOP_FILE=$work/run/no-desktop \
    OMARCHY_PLYMOUTH_BIN=$work/bin/plymouth \
    OMARCHY_SYSTEMCTL_BIN=$work/bin/systemctl \
    PLYMOUTH_LOG=$work/plymouth.log \
    bash "$quit_helper"
}

# Graphical boot retains splash and creates handoff marker.
SYSTEMCTL_ACTIVE="" SYSTEMCTL_JOBS="17 greetd.service start waiting" run_quit
[[ $(cat "$work/plymouth.log") == "quit --retain-splash" ]] || fail "expected quit --retain-splash"
[[ -e $work/run/handoff ]] || fail "expected handoff marker"
pass "plymouth-quit retains splash and writes marker on graphical boot"

# Console boot quits Plymouth normally without marker.
SYSTEMCTL_ACTIVE="" SYSTEMCTL_JOBS="" run_quit
[[ $(cat "$work/plymouth.log") == "quit" ]] || fail "expected plain quit"
[[ ! -e $work/run/handoff ]] || fail "unexpected handoff marker on console boot"
pass "plymouth-quit runs plain quit on console boot"

# Owner provisioning boot quits Plymouth normally without marker.
SYSTEMCTL_ACTIVE="omarchy-provision-owner.service" SYSTEMCTL_JOBS="17 greetd.service start waiting" run_quit
[[ $(cat "$work/plymouth.log") == "quit" ]] || fail "expected plain quit during owner setup"
[[ ! -e $work/run/handoff ]] || fail "unexpected handoff marker during owner setup"
pass "plymouth-quit runs plain quit during owner provisioning"

# wait-drm exits immediately when display-subsystem is absent.
mkdir -p "$work/non-apple/proc" "$work/non-apple/sys"
OMARCHY_PROC_ROOT=$work/non-apple/proc OMARCHY_SYS_ROOT=$work/non-apple/sys \
  OMARCHY_MAC_PLYMOUTH_WAIT_TENTHS=50 OMARCHY_MAC_PLYMOUTH_POLL_INTERVAL=1 \
  bash "$wait_helper"
pass "plymouth-wait-drm skips non-Apple hardware"

# wait-drm exits immediately when apple-drm is bound.
mkdir -p "$work/ready/proc/device-tree/soc/display-subsystem" \
  "$work/ready/sys/class/drm/card1/device" "$work/ready/sys/bus/platform/drivers/apple-drm"
echo "quiet splash" >"$work/ready/proc/cmdline"
ln -sfn "$work/ready/sys/bus/platform/drivers/apple-drm" "$work/ready/sys/class/drm/card1/device/driver"
OMARCHY_PROC_ROOT=$work/ready/proc OMARCHY_SYS_ROOT=$work/ready/sys \
  OMARCHY_MAC_PLYMOUTH_WAIT_TENTHS=50 OMARCHY_MAC_PLYMOUTH_POLL_INTERVAL=1 \
  bash "$wait_helper"
pass "plymouth-wait-drm returns immediately when apple-drm is bound"

# wait-drm exits 0 after bounded timeout when only simpledrm is present.
mkdir -p "$work/timeout/proc/device-tree/soc/display-subsystem" "$work/timeout/sys/class/graphics/fb0"
echo "quiet splash" >"$work/timeout/proc/cmdline"
echo "simpledrmdrmfb" >"$work/timeout/sys/class/graphics/fb0/name"
OMARCHY_PROC_ROOT=$work/timeout/proc OMARCHY_SYS_ROOT=$work/timeout/sys \
  OMARCHY_MAC_PLYMOUTH_WAIT_TENTHS=2 OMARCHY_MAC_PLYMOUTH_POLL_INTERVAL=0.01 \
  bash "$wait_helper"
pass "plymouth-wait-drm times out cleanly without failing"
