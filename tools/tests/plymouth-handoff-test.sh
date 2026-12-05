#!/bin/bash
# Tests the J616c Plymouth wait-drm, initcpio hook, and plymouth-quit handoff helpers (OMS-74).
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

[[ $(head -n 1 "$wait_helper") == "#!/bin/sh" ]] || fail "wait_helper must use POSIX #!/bin/sh for initramfs"
sh -n "$wait_helper"
bash -n "$quit_helper" "$initcpio_hook" "$mkinitcpio_conf"
grep -Fq 'ExecStart=-/usr/local/lib/omarchy-j616c/plymouth-quit' "$quit_dropin" ||
  fail "quit drop-in does not invoke /usr/local/lib/omarchy-j616c/plymouth-quit"
grep -Fq 'ExecStartPre=-/usr/local/lib/omarchy-j616c/plymouth-wait-drm' "$wait_dropin" ||
  fail "wait drop-in does not invoke /usr/local/lib/omarchy-j616c/plymouth-wait-drm"
pass "syntax (POSIX sh + bash) and drop-in wiring are valid"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/bin" "$work/run" "$work/proc"

cat >"$work/bin/plymouth" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >>"$PLYMOUTH_LOG"
exit "${PLYMOUTH_RC:-0}"
EOF
chmod +x "$work/bin/plymouth"

cat >"$work/bin/systemctl" <<'EOF'
#!/bin/bash
case "$1" in
  show)
    printf '%s\n%s\n' "${DM_STATE:-inactive}" "${PROV_STATE:-inactive}"
    exit 0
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
  local scale=$work/run/scale
  local progress=$work/run/progress
  rm -f "$handoff" "$scale" "$progress" "$work/plymouth.log"
  OMARCHY_PLYMOUTH_HANDOFF_FILE=$handoff \
    OMARCHY_PLYMOUTH_SCALE_FILE=$scale \
    OMARCHY_SPLASH_PROGRESS_FILE=$progress \
    OMARCHY_PLYMOUTH_PID_FILE=${PLYMOUTH_PID_FILE:-$work/run/no-pid} \
    OMARCHY_PROC_ROOT=$work/proc \
    OMARCHY_NO_DESKTOP_FILE=$work/run/no-desktop \
    OMARCHY_PLYMOUTH_BIN=$work/bin/plymouth \
    OMARCHY_SYSTEMCTL_BIN=$work/bin/systemctl \
    PLYMOUTH_LOG=$work/plymouth.log \
    bash "$quit_helper"
}

run_wait() {
  if [[ -x /usr/lib/initcpio/busybox ]]; then
    /usr/lib/initcpio/busybox sh "$wait_helper"
  else
    sh "$wait_helper"
  fi
}

# 1. plymouth-quit: graphical boot (greetd queued) retains splash and writes marker + 0.90 progress.
DM_STATE=inactive PROV_STATE=inactive SYSTEMCTL_JOBS="17 greetd.service start waiting" run_quit
[[ $(cat "$work/plymouth.log") == "quit --retain-splash" ]] || fail "expected quit --retain-splash"
[[ -e $work/run/handoff ]] || fail "expected handoff marker"
[[ $(cat "$work/run/progress") == "0.90" ]] || fail "expected 0.90 splash progress"
pass "plymouth-quit retains splash and writes marker + 0.90 progress when greetd is queued"

# 2. plymouth-quit: detects fb0 fallback (even with a /dev/dri/card* fd open) -> scale=1 vs DRM-only -> auto scale.
mkdir -p "$work/proc/5001/fd" "$work/proc/5002/fd" "$work/proc/5003/fd"
ln -sfn /dev/fb0 "$work/proc/5001/fd/3"
ln -sfn /dev/fb0 "$work/proc/5002/fd/3"
ln -sfn /dev/dri/card1 "$work/proc/5002/fd/4"
ln -sfn /dev/dri/card1 "$work/proc/5003/fd/3"
echo 5001 >"$work/run/pid-fb"
echo 5002 >"$work/run/pid-fb-drm"
echo 5003 >"$work/run/pid-drm-only"
DM_STATE=active PROV_STATE=inactive SYSTEMCTL_JOBS="" PLYMOUTH_PID_FILE=$work/run/pid-fb run_quit
[[ $(cat "$work/run/scale") == "1" ]] || fail "expected scale=1 for fb0-only plymouthd"
DM_STATE=active PROV_STATE=inactive SYSTEMCTL_JOBS="" PLYMOUTH_PID_FILE=$work/run/pid-fb-drm run_quit
[[ $(cat "$work/run/scale") == "1" ]] || fail "expected scale=1 for fb0 fallback with card fd still open"
DM_STATE=active PROV_STATE=inactive SYSTEMCTL_JOBS="" PLYMOUTH_PID_FILE=$work/run/pid-drm-only run_quit
[[ ! -e $work/run/scale ]] || fail "expected no scale override for DRM-only plymouthd"
pass "plymouth-quit detects fb0 fallback scale=1 (with or without card fd) vs DRM-only automatic scale"

# 3. plymouth-quit: console boot quits normally without markers.
DM_STATE=inactive PROV_STATE=inactive SYSTEMCTL_JOBS="" run_quit
[[ $(cat "$work/plymouth.log") == "quit" ]] || fail "expected plain quit"
[[ ! -e $work/run/handoff && ! -e $work/run/progress ]] || fail "unexpected markers on console boot"
pass "plymouth-quit runs plain quit on console boot"

# 4. plymouth-quit: no-desktop marker forces plain quit.
touch "$work/run/no-desktop"
DM_STATE=inactive PROV_STATE=inactive SYSTEMCTL_JOBS="17 greetd.service start waiting" run_quit
rm -f "$work/run/no-desktop"
[[ $(cat "$work/plymouth.log") == "quit" ]] || fail "expected plain quit with no-desktop marker"
[[ ! -e $work/run/handoff ]] || fail "unexpected handoff marker with no-desktop marker"
pass "plymouth-quit runs plain quit when no-desktop marker exists"

# 5. plymouth-quit: owner provisioning forces plain quit.
DM_STATE=inactive PROV_STATE=active SYSTEMCTL_JOBS="17 greetd.service start waiting" run_quit
[[ $(cat "$work/plymouth.log") == "quit" ]] || fail "expected plain quit during owner setup"
[[ ! -e $work/run/handoff ]] || fail "unexpected handoff marker during owner setup"
pass "plymouth-quit runs plain quit during owner provisioning"

# 6. wait-drm: skips non-Apple hardware (no display-subsystem DT node).
mkdir -p "$work/non-apple/proc" "$work/non-apple/sys"
OMARCHY_PROC_ROOT=$work/non-apple/proc OMARCHY_SYS_ROOT=$work/non-apple/sys \
  OMARCHY_MAC_PLYMOUTH_WAIT_TENTHS=50 OMARCHY_MAC_PLYMOUTH_POLL_INTERVAL=1 \
  run_wait
pass "plymouth-wait-drm skips non-Apple hardware"

# 7. wait-drm: respects nomodeset on cmdline.
mkdir -p "$work/nomodeset/proc/device-tree/display-subsystem" "$work/nomodeset/sys"
echo "quiet splash nomodeset" >"$work/nomodeset/proc/cmdline"
OMARCHY_PROC_ROOT=$work/nomodeset/proc OMARCHY_SYS_ROOT=$work/nomodeset/sys \
  OMARCHY_MAC_PLYMOUTH_WAIT_TENTHS=50 OMARCHY_MAC_PLYMOUTH_POLL_INTERVAL=1 \
  run_wait
pass "plymouth-wait-drm exits immediately on nomodeset"

# 8. wait-drm: returns immediately when apple-drm is bound (root-level display-subsystem, as on J616c).
mkdir -p "$work/ready-root/proc/device-tree/display-subsystem" \
  "$work/ready-root/sys/class/drm/card1/device" "$work/ready-root/sys/bus/platform/drivers/apple-drm"
echo "quiet splash" >"$work/ready-root/proc/cmdline"
ln -sfn "$work/ready-root/sys/bus/platform/drivers/apple-drm" "$work/ready-root/sys/class/drm/card1/device/driver"
OMARCHY_PROC_ROOT=$work/ready-root/proc OMARCHY_SYS_ROOT=$work/ready-root/sys \
  OMARCHY_MAC_PLYMOUTH_WAIT_TENTHS=50 OMARCHY_MAC_PLYMOUTH_POLL_INTERVAL=1 \
  run_wait
pass "plymouth-wait-drm returns immediately when apple-drm is bound (root-level DT)"

# 9. wait-drm: returns immediately when fb0 is appledrmfb (/soc/display-subsystem DT layout).
mkdir -p "$work/fb0/proc/device-tree/soc/display-subsystem" "$work/fb0/sys/class/graphics/fb0"
echo "quiet splash" >"$work/fb0/proc/cmdline"
echo "appledrmfb" >"$work/fb0/sys/class/graphics/fb0/name"
OMARCHY_PROC_ROOT=$work/fb0/proc OMARCHY_SYS_ROOT=$work/fb0/sys \
  OMARCHY_MAC_PLYMOUTH_WAIT_TENTHS=50 OMARCHY_MAC_PLYMOUTH_POLL_INTERVAL=1 \
  run_wait
pass "plymouth-wait-drm returns immediately when fb0 is appledrmfb (/soc DT)"

# 10. wait-drm: times out cleanly when only simpledrm is present.
mkdir -p "$work/timeout/proc/device-tree/display-subsystem" "$work/timeout/sys/class/graphics/fb0"
echo "quiet splash" >"$work/timeout/proc/cmdline"
echo "simpledrmdrmfb" >"$work/timeout/sys/class/graphics/fb0/name"
OMARCHY_PROC_ROOT=$work/timeout/proc OMARCHY_SYS_ROOT=$work/timeout/sys \
  OMARCHY_MAC_PLYMOUTH_WAIT_TENTHS=2 OMARCHY_MAC_PLYMOUTH_POLL_INTERVAL=0.01 \
  run_wait
pass "plymouth-wait-drm times out cleanly without failing"

# 11. mkinitcpio.conf.d drop-in appends hook once when plymouth is present and hook file exists.
(
  fake_hook=$work/j616c-plymouth-wait-drm
  touch "$fake_hook"
  conf_copy=$work/96-test.conf
  sed "s|/etc/initcpio/install/j616c-plymouth-wait-drm|$fake_hook|g" "$mkinitcpio_conf" >"$conf_copy"
  HOOKS=(base systemd plymouth filesystems)
  # shellcheck disable=SC1090
  source "$conf_copy"
  # shellcheck disable=SC1090
  source "$conf_copy"
  [[ "${HOOKS[*]}" == "base systemd plymouth filesystems j616c-plymouth-wait-drm" ]] ||
    fail "mkinitcpio drop-in HOOKS mismatch: ${HOOKS[*]}"
  HOOKS=(base systemd filesystems)
  # shellcheck disable=SC1090
  source "$conf_copy"
  [[ "${HOOKS[*]}" == "base systemd filesystems" ]] ||
    fail "mkinitcpio drop-in added hook without plymouth: ${HOOKS[*]}"
)
pass "96-j616c-plymouth-wait-drm.conf appends hook once iff plymouth is present"

# 12. initcpio hook stages helper + drop-in from /usr/local/lib/omarchy-j616c/ and skips when upstream ships it.
(
  BUILDROOT=$work/buildroot
  mkdir -p "$BUILDROOT/usr/lib/systemd/system"
  touch "$BUILDROOT/usr/lib/systemd/system/plymouth-start.service"
  staged=()
  add_file() { staged+=("$1->$2:$3"); }
  # shellcheck disable=SC1090
  source "$initcpio_hook"

  OMARCHY_HOST_ROOT=$work/host-without-upstream
  mkdir -p "$OMARCHY_HOST_ROOT"
  build
  [[ ${#staged[@]} == 2 ]] || fail "expected 2 staged files without upstream helper, got ${#staged[@]}"
  [[ ${staged[0]} == "/usr/local/lib/omarchy-j616c/plymouth-wait-drm->/usr/local/lib/omarchy-j616c/plymouth-wait-drm:755" ]] ||
    fail "unexpected first staged file: ${staged[0]}"
  [[ ${staged[1]} == "/usr/local/lib/omarchy-j616c/60-j616c-plymouth-wait-drm.conf->/usr/lib/systemd/system/plymouth-start.service.d/60-j616c-plymouth-wait-drm.conf:644" ]] ||
    fail "unexpected second staged file: ${staged[1]}"

  staged=()
  OMARCHY_HOST_ROOT=$work/host-with-upstream
  mkdir -p "$OMARCHY_HOST_ROOT/usr/lib/omarchy/initcpio"
  touch "$OMARCHY_HOST_ROOT/usr/lib/omarchy/initcpio/omarchy-mac-plymouth-wait-drm"
  build
  [[ ${#staged[@]} == 0 ]] || fail "expected 0 staged files when upstream helper exists, got ${#staged[@]}"
)
pass "j616c-plymouth-wait-drm.initcpio stages cleanly and yields to upstream helper"
