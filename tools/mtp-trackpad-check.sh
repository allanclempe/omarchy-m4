#!/bin/bash
# Read-only diagnostic check for Apple MTP trackpad input capabilities,
# device-tree apple,touch-states wiring, dockchannel-hid / hid-magicmouse
# kernel log health, libinput touch jumps ("Touch jump detected and
# discarded"), and libinput quirks matching on Apple Silicon Macs
# (OMS-70, JOURNEY 9.107).
#
# Usage:
#   bash tools/mtp-trackpad-check.sh [options]
#
# Options:
#   --devices PATH          /proc/bus/input/devices file (default: live
#                           /proc/bus/input/devices; setting this skips live
#                           sysfs/udev/DT lookups unless explicitly passed)
#   --sysfs-input DIR       /sys/class/input directory for cross-checking
#                           event capabilities (default: live /sys/class/input)
#   --skip-sysfs            Skip /sys/class/input cross-check
#   --udev-info PATH        Captured `udevadm info` output for the trackpad
#                           event node (optional; default: live udevadm)
#   --skip-udev             Skip udev geometry/tag inspection
#   --dt-node DIR           Device-tree multi-touch node directory (default:
#                           live /sys/firmware/devicetree/base/.../multi-touch)
#   --skip-dt               Skip device-tree multi-touch property check
#   --require-touch-states  Fail (exit 1) if apple,touch-states is absent from
#                           the multi-touch DT node
#   --log PATH              Combined or kernel log file (disables live
#                           journalctl/dmesg/hyprland auto-discovery)
#   --compositor-log PATH   Compositor/libinput log file (e.g. hyprland.log)
#   --skip-compositor-log   Skip live compositor/user-journal log discovery
#   --boot SPEC             Boot specifier for journalctl -b (default: 0)
#   --quirks-dir DIR        libinput quirks directory (default:
#                           /usr/share/libinput)
#   --extra-quirks-dir DIR  Additional local quirks override directory
#                           (default: /etc/libinput when live)
#   --skip-quirks           Skip libinput quirks check
#   --max-jumps N           Maximum tolerated "Touch jump detected and
#                           discarded" events (default: 0)
#   --fail-on-fw-err        Also fail (exit 1) on MTP RTKit z2_sts_err lines
#   -h, --help              Show usage and exit 2
#
# Exit codes:
#   0  Apple MTP multi-touch device present with expected capabilities,
#      zero kernel dockchannel-hid/hid-magicmouse errors, touch jumps within
#      --max-jumps, matching libinput Apple MTP quirk (unless skipped), and
#      apple,touch-states present (when --require-touch-states is set)
#   1  One or more diagnostic checks failed
#   2  Usage error, unreadable explicit input path, or no log source available
set -euo pipefail
export LC_ALL=C

devices_file="/proc/bus/input/devices"
devices_explicit=0

sysfs_input_dir="/sys/class/input"
sysfs_explicit=0
skip_sysfs=0

udev_info_file=""
udev_explicit=0
skip_udev=0

dt_node_dir=""
dt_explicit=0
skip_dt=0
require_touch_states=0

log_file=""
log_explicit=0

compositor_log_file=""
compositor_explicit=0
skip_compositor_log=0

boot_spec="0"
boot_explicit=0

quirks_dir="/usr/share/libinput"
quirks_explicit=0
extra_quirks_dir=""
extra_quirks_explicit=0
skip_quirks=0

max_jumps=0
fail_on_fw_err=0

usage() {
  cat >&2 <<'EOF'
usage: mtp-trackpad-check.sh [--devices PATH] [--sysfs-input DIR | --skip-sysfs]
  [--udev-info PATH | --skip-udev] [--dt-node DIR | --skip-dt]
  [--require-touch-states] [--log PATH | --boot SPEC]
  [--compositor-log PATH | --skip-compositor-log]
  [--quirks-dir DIR | --skip-quirks] [--extra-quirks-dir DIR]
  [--max-jumps N] [--fail-on-fw-err]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --devices)
      (($# >= 2)) || usage
      devices_file=$2
      devices_explicit=1
      shift
      ;;
    --sysfs-input)
      (($# >= 2)) || usage
      sysfs_input_dir=$2
      sysfs_explicit=1
      shift
      ;;
    --skip-sysfs) skip_sysfs=1 ;;
    --udev-info)
      (($# >= 2)) || usage
      udev_info_file=$2
      udev_explicit=1
      shift
      ;;
    --skip-udev) skip_udev=1 ;;
    --dt-node)
      (($# >= 2)) || usage
      dt_node_dir=$2
      dt_explicit=1
      shift
      ;;
    --skip-dt) skip_dt=1 ;;
    --require-touch-states) require_touch_states=1 ;;
    --log)
      (($# >= 2)) || usage
      log_file=$2
      log_explicit=1
      shift
      ;;
    --compositor-log)
      (($# >= 2)) || usage
      compositor_log_file=$2
      compositor_explicit=1
      shift
      ;;
    --skip-compositor-log) skip_compositor_log=1 ;;
    --boot)
      (($# >= 2)) || usage
      boot_spec=$2
      boot_explicit=1
      shift
      ;;
    --quirks-dir)
      (($# >= 2)) || usage
      quirks_dir=$2
      quirks_explicit=1
      shift
      ;;
    --extra-quirks-dir)
      (($# >= 2)) || usage
      extra_quirks_dir=$2
      extra_quirks_explicit=1
      shift
      ;;
    --skip-quirks) skip_quirks=1 ;;
    --max-jumps)
      (($# >= 2)) || usage
      max_jumps=$2
      shift
      ;;
    --fail-on-fw-err) fail_on_fw_err=1 ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
  shift
done

if [[ ! $max_jumps =~ ^[0-9]+$ ]]; then
  echo "mtp-trackpad-check: --max-jumps must be a non-negative integer ($max_jumps)" >&2
  exit 2
fi

if ((log_explicit && boot_explicit)); then
  echo "mtp-trackpad-check: --log and --boot cannot be combined" >&2
  exit 2
fi

if ((skip_sysfs && sysfs_explicit)); then
  echo "mtp-trackpad-check: --sysfs-input and --skip-sysfs cannot be combined" >&2
  exit 2
fi

if ((skip_udev && udev_explicit)); then
  echo "mtp-trackpad-check: --udev-info and --skip-udev cannot be combined" >&2
  exit 2
fi

if ((skip_dt && dt_explicit)); then
  echo "mtp-trackpad-check: --dt-node and --skip-dt cannot be combined" >&2
  exit 2
fi

if ((skip_dt && require_touch_states)); then
  echo "mtp-trackpad-check: --require-touch-states and --skip-dt cannot be combined" >&2
  exit 2
fi

if ((skip_compositor_log && compositor_explicit)); then
  echo "mtp-trackpad-check: --compositor-log and --skip-compositor-log cannot be combined" >&2
  exit 2
fi

if ((skip_quirks && (quirks_explicit || extra_quirks_explicit))); then
  echo "mtp-trackpad-check: --quirks-dir/--extra-quirks-dir and --skip-quirks cannot be combined" >&2
  exit 2
fi

# In offline fixture mode (--devices passed), avoid reading host sysfs/udev/DT
# unless explicitly requested.
if ((devices_explicit)); then
  if ((!sysfs_explicit)); then skip_sysfs=1; fi
  if ((!udev_explicit)); then skip_udev=1; fi
  if ((!dt_explicit)); then
    if ((require_touch_states)); then
      echo "mtp-trackpad-check: --require-touch-states requires --dt-node when --devices is set" >&2
      exit 2
    fi
    skip_dt=1
  fi
fi

# Validate explicit file/directory arguments.
if [[ ! -f $devices_file || ! -r $devices_file ]]; then
  echo "mtp-trackpad-check: devices file unreadable ($devices_file)" >&2
  exit 2
fi

if ((sysfs_explicit)) && [[ ! -d $sysfs_input_dir || ! -r $sysfs_input_dir ]]; then
  echo "mtp-trackpad-check: sysfs input directory unreadable ($sysfs_input_dir)" >&2
  exit 2
fi

if ((udev_explicit)) && [[ ! -f $udev_info_file || ! -r $udev_info_file ]]; then
  echo "mtp-trackpad-check: udev info file unreadable ($udev_info_file)" >&2
  exit 2
fi

if ((dt_explicit)) && [[ ! -d $dt_node_dir || ! -r $dt_node_dir ]]; then
  echo "mtp-trackpad-check: DT node directory unreadable ($dt_node_dir)" >&2
  exit 2
fi

if ((log_explicit)) && [[ ! -f $log_file || ! -r $log_file ]]; then
  echo "mtp-trackpad-check: log file unreadable ($log_file)" >&2
  exit 2
fi

if ((compositor_explicit)) && [[ ! -f $compositor_log_file || ! -r $compositor_log_file ]]; then
  echo "mtp-trackpad-check: compositor log file unreadable ($compositor_log_file)" >&2
  exit 2
fi

if ((quirks_explicit)) && [[ ! -d $quirks_dir || ! -r $quirks_dir ]]; then
  echo "mtp-trackpad-check: quirks directory unreadable ($quirks_dir)" >&2
  exit 2
fi

if ((extra_quirks_explicit)) && [[ ! -d $extra_quirks_dir || ! -r $extra_quirks_dir ]]; then
  echo "mtp-trackpad-check: extra quirks directory unreadable ($extra_quirks_dir)" >&2
  exit 2
fi

# ---------------------------------------------------------------------------
# 1. Parse /proc/bus/input/devices (never reads or emits U: Uniq=).
# ---------------------------------------------------------------------------
devices_awk='
  function hex_val(ch,    pos) {
    pos = index("0123456789abcdef", tolower(ch))
    return pos > 0 ? pos - 1 : 0
  }
  function mask_has_bit(mask, bit, word_bits,    n, w, widx, bit_in_w, nib, ch, v, m) {
    if (mask == "") return 0
    n = split(mask, w, /[[:space:]]+/)
    widx = n - int(bit / word_bits)
    if (widx < 1 || widx > n) return 0
    bit_in_w = bit % word_bits
    nib = int(bit_in_w / 4)
    if (nib >= length(w[widx])) return 0
    ch = substr(w[widx], length(w[widx]) - nib, 1)
    v = hex_val(ch)
    m = 1
    for (k = 0; k < (bit_in_w % 4); k++) m *= 2
    return int(v / m) % 2
  }
  function abs_word_bits(mask,    n, w) {
    n = split(mask, w, /[[:space:]]+/)
    return (n >= 2) ? 32 : 64
  }
  function flush_block(    wb, is_tp, is_fc, is_kb, ev_node, i, nh, hs) {
    if (name == "") {
      reset_block()
      return
    }
    is_fc = (name == "Apple MTP multi-touch Force Click")
    is_kb = (name == "Apple MTP keyboard")
    is_tp = (name == "Apple MTP multi-touch")

    if (is_fc) has_force_click = 1
    if (is_kb) has_keyboard = 1

    if (is_tp && !found) {
      found = 1
      tp_name = name
      tp_bus = bus
      tp_vendor = vendor
      tp_product = product
      tp_version = version
      tp_phys = phys
      tp_prop = prop
      tp_ev = ev
      tp_abs = abs_m
      tp_ff = ff_m
      ev_node = "none"
      nh = split(handlers, hs, /[[:space:]]+/)
      for (i = 1; i <= nh; i++) {
        if (hs[i] ~ /^event[0-9]+$/) {
          ev_node = hs[i]
          break
        }
      }
      tp_event = ev_node

      wb = abs_word_bits(abs_m)
      p_pointer     = mask_has_bit(prop, 0, 64)
      p_direct      = mask_has_bit(prop, 1, 64)
      p_buttonpad   = mask_has_bit(prop, 2, 64)
      p_pressurepad = mask_has_bit(prop, 7, 64)

      e_key = mask_has_bit(ev, 1, 64)
      e_abs = mask_has_bit(ev, 3, 64)
      e_ff  = mask_has_bit(ev, 21, 64)

      a_slot       = mask_has_bit(abs_m, 47, wb)
      a_touch_maj  = mask_has_bit(abs_m, 48, wb)
      a_pos_x      = mask_has_bit(abs_m, 53, wb)
      a_pos_y      = mask_has_bit(abs_m, 54, wb)
      a_tool_type  = mask_has_bit(abs_m, 55, wb)
      a_tracking   = mask_has_bit(abs_m, 57, wb)
      a_pressure   = mask_has_bit(abs_m, 58, wb)
    }
    reset_block()
  }
  function reset_block() {
    name = ""; bus = ""; vendor = ""; product = ""; version = ""
    phys = ""; handlers = ""; prop = ""; ev = ""; abs_m = ""; ff_m = ""
  }
  BEGIN {
    found = 0
    has_force_click = 0
    has_keyboard = 0
    reset_block()
  }
  /^[[:space:]]*$/ {
    flush_block()
    next
  }
  /^I: / {
    if (match($0, /Bus=[0-9A-Fa-f]+/))     bus     = tolower(substr($0, RSTART + 4, RLENGTH - 4))
    if (match($0, /Vendor=[0-9A-Fa-f]+/))  vendor  = tolower(substr($0, RSTART + 7, RLENGTH - 7))
    if (match($0, /Product=[0-9A-Fa-f]+/)) product = tolower(substr($0, RSTART + 8, RLENGTH - 8))
    if (match($0, /Version=[0-9A-Fa-f]+/)) version = tolower(substr($0, RSTART + 8, RLENGTH - 8))
    next
  }
  /^N: Name="/ {
    name = substr($0, 10)
    sub(/"[[:space:]]*$/, "", name)
    next
  }
  /^P: Phys=/ {
    phys = substr($0, 9)
    sub(/[[:space:]]+$/, "", phys)
    next
  }
  /^U: / {
    # Explicitly ignore Uniq/serial lines so serials never enter script state.
    next
  }
  /^H: Handlers=/ {
    handlers = substr($0, 13)
    next
  }
  /^B: PROP=/ {
    prop = substr($0, 9)
    sub(/[[:space:]]+$/, "", prop)
    next
  }
  /^B: EV=/ {
    ev = substr($0, 7)
    sub(/[[:space:]]+$/, "", ev)
    next
  }
  /^B: ABS=/ {
    abs_m = substr($0, 8)
    sub(/[[:space:]]+$/, "", abs_m)
    next
  }
  /^B: FF=/ {
    ff_m = substr($0, 7)
    sub(/[[:space:]]+$/, "", ff_m)
    next
  }
  END {
    flush_block()
    if (!found) {
      printf "0\tnone\tnone\tnone\tnone\tnone\tnone\tnone\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t0\t%d\t%d\n", \
        has_force_click, has_keyboard
    } else {
      printf "1\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\n", \
        tp_name, tp_bus, tp_vendor, tp_product, tp_version, tp_event, \
        (tp_phys != "" ? tp_phys : "none"), \
        p_pointer, p_direct, p_buttonpad, p_pressurepad, \
        e_key, e_abs, e_ff, \
        a_slot, a_touch_maj, a_pos_x, a_pos_y, a_tool_type, a_tracking, a_pressure, \
        has_force_click, has_keyboard
    }
  }
'

dev_parsed=$(awk "$devices_awk" "$devices_file")
IFS=$'\t' read -r tp_found tp_name tp_bus tp_vendor tp_product tp_version tp_event tp_phys \
  p_pointer p_direct p_buttonpad p_pressurepad \
  e_key e_abs e_ff \
  a_slot a_touch_maj a_pos_x a_pos_y a_tool_type a_tracking a_pressure \
  has_force_click has_keyboard <<<"$dev_parsed"

failures=()

if ((tp_found == 0)); then
  failures+=("Apple MTP multi-touch input device not found in $devices_file")
else
  if ((p_direct == 1)); then
    failures+=("Apple MTP multi-touch advertises INPUT_PROP_DIRECT (touchscreen misclassification)")
  fi
  if ((p_pointer == 0 || p_buttonpad == 0)); then
    failures+=("Apple MTP multi-touch missing required INPUT_PROP_POINTER/INPUT_PROP_BUTTONPAD")
  fi
  if ((e_key == 0 || e_abs == 0)); then
    failures+=("Apple MTP multi-touch missing required EV_KEY/EV_ABS capabilities")
  fi
  if ((a_slot == 0 || a_pos_x == 0 || a_pos_y == 0 || a_tracking == 0)); then
    failures+=("Apple MTP multi-touch missing required ABS_MT slot/position/tracking capabilities")
  fi
fi

# Optional sysfs cross-check (never reads uniq/serial).
sysfs_checked="skipped"
sysfs_match="n/a"
if ((!skip_sysfs && tp_found == 1)) && [[ $tp_event != "none" ]]; then
  ev_dev_dir="$sysfs_input_dir/$tp_event/device"
  if [[ -d $ev_dev_dir && -r "$ev_dev_dir/name" ]]; then
    sysfs_checked="checked"
    sysfs_name=""
    IFS= read -r sysfs_name <"$ev_dev_dir/name" 2>/dev/null || true
    if [[ $sysfs_name == "$tp_name" ]]; then
      sysfs_match="yes"
    else
      sysfs_match="no"
      failures+=("sysfs $tp_event device name mismatch (got '$sysfs_name', expected '$tp_name')")
    fi
  elif ((sysfs_explicit)); then
    sysfs_checked="missing"
    sysfs_match="no"
    failures+=("sysfs event node directory missing ($ev_dev_dir)")
  fi
fi

# Optional udev geometry/tag check (strictly allowlisted keys; never emits serial/uniq).
udev_status="skipped"
udev_touchpad="unknown"
udev_width_mm="unknown"
udev_height_mm="unknown"
udev_integration="unknown"
udev_bus="unknown"
udev_raw=""

if ((!skip_udev && tp_found == 1)) && [[ $tp_event != "none" ]]; then
  if ((udev_explicit)); then
    udev_status="file"
    udev_raw=$(cat "$udev_info_file")
  elif command -v udevadm >/dev/null 2>&1 && [[ -e "/dev/input/$tp_event" ]]; then
    if udev_raw=$(udevadm info "/dev/input/$tp_event" 2>/dev/null); then
      udev_status="live"
    else
      udev_status="unavailable"
      udev_raw=""
    fi
  else
    udev_status="unavailable"
  fi
fi

if [[ -n $udev_raw ]]; then
  udev_parsed=$(awk '
    BEGIN { tp = "unknown"; w = "unknown"; h = "unknown"; integ = "unknown"; bus = "unknown" }
    /^E: ID_INPUT_TOUCHPAD=/            { tp = substr($0, 22); next }
    /^E: ID_INPUT_WIDTH_MM=/            { w = substr($0, 22); next }
    /^E: ID_INPUT_HEIGHT_MM=/           { h = substr($0, 23); next }
    /^E: ID_INPUT_TOUCHPAD_INTEGRATION=/ { integ = substr($0, 34); next }
    /^E: ID_BUS=/                       { bus = substr($0, 11); next }
    END { printf "%s\t%s\t%s\t%s\t%s\n", tp, w, h, integ, bus }
  ' <<<"$udev_raw")
  IFS=$'\t' read -r udev_touchpad udev_width_mm udev_height_mm udev_integration udev_bus <<<"$udev_parsed"
  if [[ $udev_touchpad != "1" ]]; then
    failures+=("udev did not tag $tp_event with ID_INPUT_TOUCHPAD=1 (got '$udev_touchpad')")
  fi
fi

# ---------------------------------------------------------------------------
# 2. Device-tree multi-touch node check.
# ---------------------------------------------------------------------------
dt_status="skipped"
dt_touch_states="unknown"
dt_palm_props="none"
dt_firmware_name="unknown"

if ((!skip_dt)); then
  if ((!dt_explicit)); then
    if [[ -d /sys/firmware/devicetree/base/fifo@514b14000/input@0/multi-touch ]]; then
      dt_node_dir="/sys/firmware/devicetree/base/fifo@514b14000/input@0/multi-touch"
    elif [[ -d /sys/firmware/devicetree/base ]]; then
      dt_node_dir=$(find /sys/firmware/devicetree/base -maxdepth 4 -type d -name 'multi-touch' 2>/dev/null | awk 'NR == 1 { print }')
    fi
  fi

  if [[ -n $dt_node_dir && -d $dt_node_dir ]]; then
    dt_status="present"
    if [[ -e "$dt_node_dir/apple,touch-states" ]]; then
      dt_touch_states="present"
    else
      dt_touch_states="absent"
      if ((require_touch_states)); then
        failures+=("device-tree multi-touch node lacks apple,touch-states ($dt_node_dir)")
      fi
    fi

    palm_list=()
    for prop_name in apple,palm-classes apple,palm-class-tool-major apple,palm-tool-major apple,palm-debounce apple,palm-tool-area; do
      if [[ -e "$dt_node_dir/$prop_name" ]]; then
        palm_list+=("$prop_name")
      fi
    done
    if ((${#palm_list[@]} > 0)); then
      dt_palm_props=$(IFS=,; echo "${palm_list[*]}")
    fi

    if [[ -r "$dt_node_dir/firmware-name" ]]; then
      dt_firmware_name=$(tr -d '\0\r\n' <"$dt_node_dir/firmware-name" 2>/dev/null || echo "unknown")
      if [[ ! $dt_firmware_name =~ ^[A-Za-z0-9._/-]+$ ]]; then
        dt_firmware_name="unknown"
      fi
    fi
  else
    dt_status="unavailable"
    if ((require_touch_states)); then
      failures+=("device-tree multi-touch node unavailable for --require-touch-states")
    fi
  fi
fi

# ---------------------------------------------------------------------------
# 3. Kernel + compositor/libinput log collection & single-pass parsing.
# ---------------------------------------------------------------------------
log_sources=()
kernel_log_text=""
comp_log_text=""

if ((log_explicit)); then
  log_sources+=("$log_file")
else
  if command -v journalctl >/dev/null 2>&1 &&
     kernel_log_text=$(journalctl -k -b "$boot_spec" --no-pager 2>/dev/null) &&
     [[ -n $kernel_log_text ]]; then
    log_sources+=("journalctl-k(-b $boot_spec)")
  elif ((!boot_explicit)) && command -v dmesg >/dev/null 2>&1 &&
       kernel_log_text=$(dmesg 2>/dev/null) &&
       [[ -n $kernel_log_text ]]; then
    log_sources+=("dmesg")
  else
    echo "mtp-trackpad-check: unable to read kernel log (pass --log PATH or run with journalctl/dmesg access)" >&2
    exit 2
  fi
fi

if ((compositor_explicit)); then
  log_sources+=("$compositor_log_file")
elif ((!log_explicit && !skip_compositor_log)); then
  # Discover active Hyprland log on current boot (boot_spec == 0).
  if [[ $boot_spec == "0" ]]; then
    rt_dir=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}
    newest_hypr_log=""
    newest_mtime=0
    if [[ -d "$rt_dir/hypr" ]]; then
      shopt -s nullglob
      for hlog in "$rt_dir"/hypr/*/hyprland.log; do
        [[ -f $hlog && -r $hlog ]] || continue
        mtime=$(stat -c '%Y' "$hlog" 2>/dev/null || echo 0)
        if ((mtime >= newest_mtime)); then
          newest_mtime=$mtime
          newest_hypr_log=$hlog
        fi
      done
      shopt -u nullglob
    fi
    if [[ -n $newest_hypr_log ]]; then
      compositor_log_file=$newest_hypr_log
      compositor_explicit=1
      log_sources+=("hyprland.log")
    fi
  fi

  # Also check user journal if available.
  if command -v journalctl >/dev/null 2>&1; then
    user_jlog=$(journalctl --user -b "$boot_spec" --no-pager 2>/dev/null || true)
    if [[ -n $user_jlog ]]; then
      comp_log_text=$user_jlog
      log_sources+=("journalctl-user(-b $boot_spec)")
    fi
  fi
fi

# Single-pass full-EOF parser (never exits early -> zero SIGPIPE on large logs).
log_awk='
  BEGIN {
    mtp_fw_ver = "unknown"
    mtp_iface_ready = 0
    magicmouse_bound = 0
    magicmouse_haptics = 0
    dchid_err = 0
    magicmouse_err = 0
    fw_z2_sts_err = 0
    touch_jumps_total = 0
    touch_jumps_mtp = 0
    touch_jump_rate_limited = 0
    tool_palm_events = 0
    touch_hover_events = 0
    client_lag_events = 0
    libinput_touch_size = "unknown"
    dchid_err_n = 0
    mm_err_n = 0
  }
  function note_dchid(tag) {
    dchid_err++
    if (!(tag in dchid_seen)) {
      dchid_seen[tag] = 1
      dchid_order[++dchid_err_n] = tag
    }
    dchid_cnt[tag]++
  }
  function note_mm(tag) {
    magicmouse_err++
    if (!(tag in mm_seen)) {
      mm_seen[tag] = 1
      mm_order[++mm_err_n] = tag
    }
    mm_cnt[tag]++
  }

  # MTP firmware version and readiness markers
  /Version: AppleMTPFirmwareMac-[A-Za-z0-9.~_-]+/ {
    if (match($0, /AppleMTPFirmwareMac-[A-Za-z0-9.~_-]+/)) {
      mtp_fw_ver = substr($0, RSTART, RLENGTH)
    }
    next
  }
  /dockchannel-hid [^[:space:]]+: Interface multi-touch is now ready/ {
    mtp_iface_ready++
    next
  }
  /magicmouse [^[:space:]]+: initialised MTP haptics/ {
    magicmouse_haptics++
    next
  }
  /magicmouse [^[:space:]]+: input,hidraw[0-9]+:.*\[Apple MTP multi-touch\]/ {
    magicmouse_bound++
    next
  }

  # MTP RTKit firmware SPI status error (informational unless --fail-on-fw-err)
  /z2_sts_err/ {
    fw_z2_sts_err++
    next
  }

  # dockchannel-hid kernel transport / protocol errors
  /dockchannel-hid [^[:space:]]+:/ {
    lo = tolower($0)
    if (lo ~ /checksum mismatch/)                         { note_dchid("checksum-mismatch"); next }
    if (lo ~ /receive ring failed/)                       { note_dchid("ring-failed"); next }
    if (lo ~ /timed out/)                                 { note_dchid("cmd-timeout"); next }
    if (lo ~ /failed with err/)                           { note_dchid("cmd-fw-err"); next }
    if (lo ~ /short (ack )?packet/)                       { note_dchid("short-packet"); next }
    if (lo ~ /bad sub header length/)                     { note_dchid("bad-subhdr"); next }
    if (lo ~ /bad header length/)                         { note_dchid("bad-hdr"); next }
    if (lo ~ /read failed/)                               { note_dchid("fifo-read-failed"); next }
    if (lo ~ /unexpected flags.*ack/)                     { note_dchid("ack-bad-flags"); next }
    if (lo ~ /length 0 output report ack/)                { note_dchid("ack-empty"); next }
    if (lo ~ /ack with bad seq/)                          { note_dchid("ack-bad-seq"); next }
    if (lo ~ /ack with bad report/)                       { note_dchid("ack-bad-report"); next }
    if (lo ~ /failed to register hid device/)             { note_dchid("hid-register-failed"); next }
    if (lo ~ /uninitialized iface/)                       { note_dchid("uninit-iface"); next }
    if (lo ~ /afe power sequence.*failed/)                { note_dchid("afe-power-failed"); next }
    if (lo ~ /failed to request|failed to ack|conflicting touch reset/) { note_dchid("init-failed"); next }
    next
  }

  # hid-magicmouse kernel driver errors/warnings
  /(hid_magicmouse|magicmouse [^[:space:]]+):/ {
    lo = tolower($0)
    if (lo ~ /unable to request dimensions/)              { note_mm("dimensions-req-failed"); next }
    if (lo ~ /invalid touchpad dimensions/)               { note_mm("invalid-dimensions"); next }
    if (lo ~ /unexpected number of touches/)              { note_mm("unexpected-touches"); next }
    if (lo ~ /unable to request touch data/)              { note_mm("mt-enable-failed"); next }
    if (lo ~ /hid parse failed|hw start failed|input not registered|setup input failed|unable to register touch report/) {
      note_mm("probe-failed"); next
    }
    if (lo ~ /cannot switch haptic mode|cannot take host-controlled mode|failed to switch|click waveform failed|cannot play the haptic effect/) {
      note_mm("haptic-failed"); next
    }
    if (lo ~ /apple,palm-tool-area.*rule off/)            { note_mm("invalid-palm-dt"); next }
    next
  }

  # libinput / compositor touch jumps and trackpad state
  /using size-based touch detection \([0-9]+:[0-9]+\)/ {
    if (match($0, /\([0-9]+:[0-9]+\)/)) {
      libinput_touch_size = substr($0, RSTART + 1, RLENGTH - 2)
    }
    next
  }
  /[Tt]ouch jump detected and discarded/ {
    touch_jumps_total++
    if ($0 ~ /Apple MTP multi-touch/) {
      touch_jumps_mtp++
    }
    next
  }
  /Apple MTP multi-touch:.*log rate limit exceeded/ {
    touch_jump_rate_limited = 1
    next
  }
  /palm detected \(tool-palm\)/ {
    tool_palm_events++
    if ($0 ~ /TOUCH_HOVERING/) {
      touch_hover_events++
    }
    next
  }
  /TOUCH_HOVERING/ {
    touch_hover_events++
    next
  }
  /Apple MTP multi-touch: client bug: event processing lagging behind/ {
    client_lag_events++
    next
  }

  END {
    dchid_detail = "none"
    if (dchid_err_n > 0) {
      dchid_detail = dchid_order[1] "(x" dchid_cnt[dchid_order[1]] ")"
      for (i = 2; i <= dchid_err_n; i++) {
        k = dchid_order[i]
        dchid_detail = dchid_detail "," k "(x" dchid_cnt[k] ")"
      }
    }
    mm_detail = "none"
    if (mm_err_n > 0) {
      mm_detail = mm_order[1] "(x" mm_cnt[mm_order[1]] ")"
      for (i = 2; i <= mm_err_n; i++) {
        k = mm_order[i]
        mm_detail = mm_detail "," k "(x" mm_cnt[k] ")"
      }
    }
    printf "%s\t%d\t%d\t%d\t%d\t%s\t%d\t%s\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%s\n", \
      mtp_fw_ver, mtp_iface_ready, magicmouse_bound, magicmouse_haptics, \
      dchid_err, dchid_detail, magicmouse_err, mm_detail, fw_z2_sts_err, \
      touch_jumps_total, touch_jumps_mtp, touch_jump_rate_limited, \
      tool_palm_events, touch_hover_events, client_lag_events, libinput_touch_size
  }
'

log_parsed=$(
  {
    if ((log_explicit)); then
      cat "$log_file"
    else
      printf '%s\n' "$kernel_log_text"
    fi
    if ((compositor_explicit)); then
      cat "$compositor_log_file"
    fi
    if [[ -n $comp_log_text ]]; then
      printf '%s\n' "$comp_log_text"
    fi
  } | awk "$log_awk"
)

IFS=$'\t' read -r mtp_fw_ver mtp_iface_ready magicmouse_bound magicmouse_haptics \
  dchid_err dchid_detail magicmouse_err mm_detail fw_z2_sts_err \
  touch_jumps_total touch_jumps_mtp touch_jump_rate_limited \
  tool_palm_events touch_hover_events client_lag_events libinput_touch_size <<<"$log_parsed"

kernel_driver_errors=$((dchid_err + magicmouse_err))
if ((kernel_driver_errors > 0)); then
  failures+=("kernel trackpad driver errors detected (dockchannel-hid=$dchid_err[$dchid_detail] magicmouse=$magicmouse_err[$mm_detail])")
fi

if ((fail_on_fw_err && fw_z2_sts_err > 0)); then
  failures+=("MTP firmware z2_sts_err count=$fw_z2_sts_err")
fi

if ((touch_jumps_total > max_jumps)); then
  rl_note=""
  if ((touch_jump_rate_limited == 1)); then
    rl_note=" (libinput log rate limit hit; more jumps may have been discarded)"
  fi
  failures+=("libinput touch jumps detected (total=$touch_jumps_total mtp=$touch_jumps_mtp max_allowed=$max_jumps)${rl_note}")
fi

# ---------------------------------------------------------------------------
# 4. libinput quirks check for Apple MTP trackpad.
# ---------------------------------------------------------------------------
quirks_status="skipped"
quirk_matched="n/a"
quirk_sections="none"
quirk_model_apple="unset"
quirk_size_hint="unset"
quirk_touch_size="unset"
quirk_palm_size="unset"

if ((!skip_quirks)); then
  if [[ ! -d $quirks_dir || ! -r $quirks_dir ]]; then
    quirks_status="unavailable"
    quirk_matched="no"
    failures+=("libinput quirks directory unavailable ($quirks_dir)")
  else
    quirk_files=()
    shopt -s nullglob
    for qf in "$quirks_dir"/*.quirks; do
      [[ -f $qf && -r $qf ]] && quirk_files+=("$qf")
    done
    if ((extra_quirks_explicit)); then
      for qf in "$extra_quirks_dir"/*.quirks; do
        [[ -f $qf && -r $qf ]] && quirk_files+=("$qf")
      done
    elif ((!quirks_explicit && !devices_explicit)) && [[ -d /etc/libinput && -r /etc/libinput ]]; then
      for qf in /etc/libinput/*.quirks; do
        [[ -f $qf && -r $qf ]] && quirk_files+=("$qf")
      done
    fi
    shopt -u nullglob

    if ((${#quirk_files[@]} == 0)); then
      quirks_status="empty"
      quirk_matched="no"
      failures+=("no .quirks files found in $quirks_dir")
    else
      quirks_status="checked"
      # Derive device match attributes (fall back to standard Apple MTP values if device missing).
      q_name="Apple MTP multi-touch"
      q_vendor="05ac"
      q_product="035a"
      q_bus="platform"
      if ((tp_found == 1)); then
        q_name=$tp_name
        q_vendor=$tp_vendor
        q_product=$tp_product
        case $tp_bus in
          0003) q_bus="usb" ;;
          0005) q_bus="bluetooth" ;;
          0011) q_bus="ps2" ;;
          0018) q_bus="i2c" ;;
          001c) q_bus="spi" ;;
          0019) q_bus="platform" ;;
          *)    q_bus="other" ;;
        esac
      fi

      quirks_awk='
        function norm_hex(s) {
          s = tolower(s)
          sub(/^0x/, "", s)
          sub(/^0+/, "", s)
          return (s == "" ? "0" : s)
        }
        function glob_to_ere(g,    i, c, out) {
          out = "^"
          for (i = 1; i <= length(g); i++) {
            c = substr(g, i, 1)
            if (c == "*") out = out ".*"
            else if (c == "?") out = out "."
            else if (index(".+^$()[]{}|\\", c) > 0) out = out "\\" c
            else out = out c
          }
          return out "$"
        }
        function eval_section(    ok, re) {
          if (sec == "") return
          if (!has_match) return
          ok = 1
          if (m_udev != "" && tolower(m_udev) != "touchpad") ok = 0
          if (m_bus != "" && tolower(m_bus) != dev_bus) ok = 0
          if (m_vendor != "" && norm_hex(m_vendor) != dev_vendor) ok = 0
          if (m_product != "" && norm_hex(m_product) != dev_product) ok = 0
          if (m_name != "") {
            re = glob_to_ere(m_name)
            if (dev_name !~ re) ok = 0
          }
          if (m_other) ok = 0
          if (ok) {
            matched = 1
            if (sec_list == "") sec_list = sec
            else sec_list = sec_list "," sec
            if (a_model_apple != "") eff_model_apple = a_model_apple
            if (a_size_hint != "")   eff_size_hint   = a_size_hint
            if (a_touch_size != "")  eff_touch_size  = a_touch_size
            if (a_palm_size != "")   eff_palm_size   = a_palm_size
          }
        }
        function reset_section() {
          sec = ""; has_match = 0
          m_udev = ""; m_bus = ""; m_vendor = ""; m_product = ""; m_name = ""; m_other = 0
          a_model_apple = ""; a_size_hint = ""; a_touch_size = ""; a_palm_size = ""
        }
        BEGIN {
          dev_vendor = norm_hex(dev_vendor)
          dev_product = norm_hex(dev_product)
          matched = 0
          sec_list = ""
          eff_model_apple = "unset"
          eff_size_hint = "unset"
          eff_touch_size = "unset"
          eff_palm_size = "unset"
          reset_section()
        }
        FNR == 1 {
          eval_section()
          reset_section()
        }
        /^[[:space:]]*(#|$)/ { next }
        /^\[[^]]+\][[:space:]]*$/ {
          eval_section()
          reset_section()
          sec = $0
          sub(/^\[/, "", sec)
          sub(/\][[:space:]]*$/, "", sec)
          next
        }
        /=/ {
          eq = index($0, "=")
          key = substr($0, 1, eq - 1)
          val = substr($0, eq + 1)
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", key)
          gsub(/^[[:space:]]+|[[:space:]]+$/, "", val)
          if (key ~ /^Match/) {
            has_match = 1
            if (key == "MatchUdevType")     m_udev = val
            else if (key == "MatchBus")     m_bus = val
            else if (key == "MatchVendor")  m_vendor = val
            else if (key == "MatchProduct") m_product = val
            else if (key == "MatchName")    m_name = val
            else                            m_other = 1
          } else if (key == "ModelAppleTouchpad") {
            a_model_apple = val
          } else if (key == "AttrSizeHint") {
            a_size_hint = val
          } else if (key == "AttrTouchSizeRange") {
            a_touch_size = val
          } else if (key == "AttrPalmSizeThreshold") {
            a_palm_size = val
          }
          next
        }
        END {
          eval_section()
          printf "%d\t%s\t%s\t%s\t%s\t%s\n", \
            matched, (sec_list != "" ? sec_list : "none"), \
            eff_model_apple, eff_size_hint, eff_touch_size, eff_palm_size
        }
      '

      q_parsed=$(awk \
        -v dev_name="$q_name" \
        -v dev_vendor="$q_vendor" \
        -v dev_product="$q_product" \
        -v dev_bus="$q_bus" \
        "$quirks_awk" "${quirk_files[@]}")

      IFS=$'\t' read -r q_ok quirk_sections quirk_model_apple quirk_size_hint quirk_touch_size quirk_palm_size <<<"$q_parsed"
      if ((q_ok == 1)); then
        quirk_matched="yes"
        if [[ $quirk_model_apple != "1" ]]; then
          failures+=("matched libinput quirk ($quirk_sections) does not set ModelAppleTouchpad=1")
        fi
      else
        quirk_matched="no"
        failures+=("no libinput quirk matched Apple MTP trackpad ($q_name vendor=0x$q_vendor bus=$q_bus)")
      fi
    fi
  fi
fi

# ---------------------------------------------------------------------------
# 5. Print structured summary (strictly free of serials/Uniq).
# ---------------------------------------------------------------------------
sources_str=$(IFS=,; echo "${log_sources[*]}")
echo "mtp_devices_source: $devices_file"
echo "mtp_device_present: $( ((tp_found == 1)) && echo yes || echo no )"
if ((tp_found == 1)); then
  echo "mtp_device: name=\"$tp_name\" bus=0x$tp_bus vendor=0x$tp_vendor product=0x$tp_product version=0x$tp_version event=$tp_event phys=\"$tp_phys\""
  echo "mtp_props: pointer=$p_pointer buttonpad=$p_buttonpad pressurepad=$p_pressurepad direct=$p_direct ev_key=$e_key ev_abs=$e_abs ev_ff=$e_ff"
  echo "mtp_mt_axes: slot=$a_slot pos_x=$a_pos_x pos_y=$a_pos_y tracking_id=$a_tracking touch_major=$a_touch_maj pressure=$a_pressure tool_type=$a_tool_type"
  echo "mtp_companions: force_click=$has_force_click keyboard=$has_keyboard"
fi
echo "mtp_sysfs_check: status=$sysfs_checked match=$sysfs_match"
echo "mtp_udev_geometry: status=$udev_status touchpad=$udev_touchpad width_mm=$udev_width_mm height_mm=$udev_height_mm integration=$udev_integration bus=$udev_bus"
echo "mtp_dt_node: status=$dt_status touch_states=$dt_touch_states firmware_name=$dt_firmware_name palm_props=$dt_palm_props"
echo "log_sources: $sources_str"
echo "mtp_firmware: version=$mtp_fw_ver iface_ready=$mtp_iface_ready magicmouse_bound=$magicmouse_bound haptics_init=$magicmouse_haptics"
echo "kernel_driver_errors: total=$kernel_driver_errors dockchannel_hid=$dchid_err($dchid_detail) magicmouse=$magicmouse_err($mm_detail)"
echo "mtp_fw_z2_sts_err: $fw_z2_sts_err"
echo "libinput_touch_jumps: total=$touch_jumps_total mtp=$touch_jumps_mtp max_allowed=$max_jumps rate_limited=$( ((touch_jump_rate_limited == 1)) && echo yes || echo no )"
echo "libinput_activity: tool_palm=$tool_palm_events hovering=$touch_hover_events client_lag=$client_lag_events touch_size=$libinput_touch_size"
echo "libinput_quirks: status=$quirks_status matched=$quirk_matched sections=\"$quirk_sections\" ModelAppleTouchpad=$quirk_model_apple AttrSizeHint=$quirk_size_hint AttrTouchSizeRange=$quirk_touch_size AttrPalmSizeThreshold=$quirk_palm_size"

if ((${#failures[@]} > 0)); then
  for msg in "${failures[@]}"; do
    echo "mtp-trackpad-check: $msg" >&2
  done
  exit 1
fi

exit 0
