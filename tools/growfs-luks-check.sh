#!/bin/bash
# Read-only check for systemd-growfs LUKS2 crypt_resize() EPERM on boot and
# x-systemd.growfs on encrypted roots (OMS-68, JOURNEY 9.110).
#
# Inspects:
#   - /etc/fstab (active / row only; never prints UUIDs or non-root rows)
#   - LUKS/dm-crypt root indicators (/etc/crypttab, /proc/cmdline,
#     /sys/class/block/dm-*, live findmnt when not overridden; never prints
#     LUKS UUIDs, keyfile paths, or dm-crypt secrets)
#   - systemd-growfs*.service unit status (via systemctl)
#   - Boot journal for systemd-growfs crypt_resize() EPERM / unit failures
#   - Installed omarchy-mac-boot scripts (omarchy-mac-encrypt, factory-reset.sh,
#     omarchy-mac-snapshot-check) for the OMS-68 fix
#
# Usage:
#   bash tools/growfs-luks-check.sh \
#     [--fstab PATH] [--crypttab PATH] [--proc-cmdline PATH] \
#     [--sys-block-dir PATH] [--log PATH | --journal-file PATH] \
#     [--boot SPEC] [--journalctl-cmd CMD] [--systemctl-cmd CMD] \
#     [--findmnt-cmd CMD] [--encrypt-script PATH] \
#     [--factory-reset-lib PATH] [--snapshot-check-cmd PATH] \
#     [--require-luks] [--require-script-fix] [--skip-systemctl]
#
# Exit codes:
#   0  no x-systemd.growfs on LUKS root, zero systemd-growfs crypt_resize/unit
#      errors, no failed systemd-growfs* units, and all --require-* checks pass
#   1  x-systemd.growfs present on LUKS root, systemd-growfs crypt_resize/unit
#      failure in journal or unit state, or failed --require-* check
#   2  usage error or explicit input file/directory unreadable
set -euo pipefail

fstab_file=${FSTAB_FILE:-/etc/fstab}
fstab_explicit=0
[[ -n ${FSTAB_FILE:-} ]] && fstab_explicit=1

crypttab_file=${CRYPTTAB_FILE:-/etc/crypttab}
crypttab_explicit=0
[[ -n ${CRYPTTAB_FILE:-} ]] && crypttab_explicit=1

proc_cmdline_file=${PROC_CMDLINE_FILE:-/proc/cmdline}
proc_cmdline_explicit=0
[[ -n ${PROC_CMDLINE_FILE:-} ]] && proc_cmdline_explicit=1

sys_block_dir=${SYS_BLOCK_DIR:-/sys/class/block}
sys_block_explicit=0
[[ -n ${SYS_BLOCK_DIR:-} ]] && sys_block_explicit=1

log_file=${LOG_FILE:-${JOURNAL_FILE:-}}
log_explicit=0
[[ -n $log_file ]] && log_explicit=1

journal_boot=${JOURNAL_BOOT:-0}
journalctl_cmd=${JOURNALCTL_CMD:-journalctl}
journalctl_explicit=0
[[ -n ${JOURNALCTL_CMD:-} ]] && journalctl_explicit=1

systemctl_cmd=${SYSTEMCTL_CMD:-systemctl}
systemctl_explicit=0
[[ -n ${SYSTEMCTL_CMD:-} ]] && systemctl_explicit=1

findmnt_cmd=${FINDMNT_CMD:-findmnt}
findmnt_explicit=0
[[ -n ${FINDMNT_CMD:-} ]] && findmnt_explicit=1

encrypt_script=${ENCRYPT_SCRIPT:-/usr/lib/omarchy/initcpio/omarchy-mac-encrypt}
encrypt_script_explicit=0
[[ -n ${ENCRYPT_SCRIPT:-} ]] && encrypt_script_explicit=1

factory_reset_lib=${FACTORY_RESET_LIB:-/usr/lib/omarchy-mac/boot/factory-reset.sh}
factory_reset_explicit=0
[[ -n ${FACTORY_RESET_LIB:-} ]] && factory_reset_explicit=1

snapshot_check_cmd=${SNAPSHOT_CHECK_CMD:-/usr/bin/omarchy-mac-snapshot-check}
snapshot_check_explicit=0
[[ -n ${SNAPSHOT_CHECK_CMD:-} ]] && snapshot_check_explicit=1

require_luks=0
require_script_fix=0
skip_systemctl=0

usage() {
  cat >&2 <<'EOF'
usage: growfs-luks-check.sh [--fstab PATH] [--crypttab PATH]
         [--proc-cmdline PATH] [--sys-block-dir PATH]
         [--log PATH | --journal-file PATH] [--boot SPEC]
         [--journalctl-cmd CMD] [--systemctl-cmd CMD] [--findmnt-cmd CMD]
         [--encrypt-script PATH] [--factory-reset-lib PATH]
         [--snapshot-check-cmd PATH] [--require-luks]
         [--require-script-fix] [--skip-systemctl]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --fstab)
      (($# >= 2)) || usage
      fstab_file=$2
      fstab_explicit=1
      shift
      ;;
    --crypttab)
      (($# >= 2)) || usage
      crypttab_file=$2
      crypttab_explicit=1
      shift
      ;;
    --proc-cmdline)
      (($# >= 2)) || usage
      proc_cmdline_file=$2
      proc_cmdline_explicit=1
      shift
      ;;
    --sys-block-dir)
      (($# >= 2)) || usage
      sys_block_dir=$2
      sys_block_explicit=1
      shift
      ;;
    --log|--journal-file)
      (($# >= 2)) || usage
      log_file=$2
      log_explicit=1
      shift
      ;;
    --boot)
      (($# >= 2)) || usage
      journal_boot=$2
      shift
      ;;
    --journalctl-cmd)
      (($# >= 2)) || usage
      journalctl_cmd=$2
      journalctl_explicit=1
      shift
      ;;
    --systemctl-cmd)
      (($# >= 2)) || usage
      systemctl_cmd=$2
      systemctl_explicit=1
      shift
      ;;
    --findmnt-cmd)
      (($# >= 2)) || usage
      findmnt_cmd=$2
      findmnt_explicit=1
      shift
      ;;
    --encrypt-script)
      (($# >= 2)) || usage
      encrypt_script=$2
      encrypt_script_explicit=1
      shift
      ;;
    --factory-reset-lib)
      (($# >= 2)) || usage
      factory_reset_lib=$2
      factory_reset_explicit=1
      shift
      ;;
    --snapshot-check-cmd)
      (($# >= 2)) || usage
      snapshot_check_cmd=$2
      snapshot_check_explicit=1
      shift
      ;;
    --require-luks) require_luks=1 ;;
    --require-script-fix) require_script_fix=1 ;;
    --skip-systemctl) skip_systemctl=1 ;;
    -h|--help) usage ;;
    *)
      echo "error: unknown option: $1" >&2
      usage
      ;;
  esac
  shift
done

if (( fstab_explicit )) && [[ ! -r $fstab_file ]]; then
  echo "error: fstab file not readable: $fstab_file" >&2
  exit 2
fi
if (( crypttab_explicit )) && [[ ! -r $crypttab_file ]]; then
  echo "error: crypttab file not readable: $crypttab_file" >&2
  exit 2
fi
if (( proc_cmdline_explicit )) && [[ ! -r $proc_cmdline_file ]]; then
  echo "error: proc-cmdline file not readable: $proc_cmdline_file" >&2
  exit 2
fi
if (( sys_block_explicit )) && [[ ! -d $sys_block_dir ]]; then
  echo "error: sys-block directory not readable: $sys_block_dir" >&2
  exit 2
fi
if (( log_explicit )) && [[ ! -r $log_file ]]; then
  echo "error: log file not readable: $log_file" >&2
  exit 2
fi
if (( encrypt_script_explicit )) && [[ ! -r $encrypt_script ]]; then
  echo "error: encrypt script not readable: $encrypt_script" >&2
  exit 2
fi
if (( factory_reset_explicit )) && [[ ! -r $factory_reset_lib ]]; then
  echo "error: factory-reset library not readable: $factory_reset_lib" >&2
  exit 2
fi
if (( snapshot_check_explicit )) && [[ ! -r $snapshot_check_cmd ]]; then
  echo "error: snapshot-check command not readable: $snapshot_check_cmd" >&2
  exit 2
fi

# When any offline fixture path is passed explicitly, avoid bleeding live host
# state from un-overridden sources (findmnt / systemctl / /etc/crypttab /
# /proc/cmdline / /sys/class/block / journalctl).
offline_mode=0
if (( fstab_explicit || crypttab_explicit || proc_cmdline_explicit || sys_block_explicit || log_explicit )); then
  offline_mode=1
fi

read_trimmed() {
  local path=$1 val=""
  if [[ -r $path ]]; then
    IFS= read -r val <"$path" || true
    val=${val#"${val%%[![:space:]]*}"}
    val=${val%"${val##*[![:space:]]}"}
  fi
  printf '%s' "$val"
}

sanitize_source() {
  local src=$1
  case $src in
    /dev/mapper/*)
      local name=${src#/dev/mapper/}
      name=${name%%\[*}
      if [[ $name =~ ^[a-zA-Z0-9._-]+$ ]]; then
        printf 'mapper:%s' "$name"
      else
        printf 'mapper'
      fi
      ;;
    /dev/dm-[0-9]*)
      printf 'dm:%s' "${src#/dev/}"
      ;;
    /dev/disk/by-uuid/*|UUID=*)
      printf 'uuid-spec'
      ;;
    /dev/disk/by-partuuid/*|PARTUUID=*)
      printf 'partuuid-spec'
      ;;
    /dev/disk/by-label/*|LABEL=*)
      printf 'label-spec'
      ;;
    /dev/disk/by-partlabel/*|PARTLABEL=*)
      printf 'partlabel-spec'
      ;;
    /dev/*)
      local base=${src#/dev/}
      base=${base%%\[*}
      if [[ $base =~ ^[a-zA-Z0-9._-]+$ ]]; then
        printf 'block:%s' "$base"
      else
        printf 'block'
      fi
      ;;
    "")
      printf 'none'
      ;;
    *)
      printf 'other'
      ;;
  esac
}

sanitize_options() {
  # Keep standard mount options and strip anything that could look like a path,
  # credential, or long hex UUID if someone put one in options.
  awk -v opts="$1" 'BEGIN {
    n = split(opts, a, ",")
    out = ""
    for (i = 1; i <= n; i++) {
      tok = a[i]
      if (tok == "") continue
      if (tok ~ /[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/) {
        tok = "<redacted-opt>"
      } else if (tok ~ /^(IdentityFile|password|pass|credentials|keyfile)=/i) {
        tok = "<redacted-opt>"
      }
      out = (out == "" ? tok : out "," tok)
    }
    print (out == "" ? "none" : out)
  }'
}

issues=()
add_issue() {
  issues+=("$1")
}

# 1. Inspect /etc/fstab (active / row only)
fstab_status="absent"
root_src_raw=""
root_src_kind="none"
root_fstype="none"
root_opts_safe="none"
root_growfs="no"
root_row_count=0
fstab_mapper_name=""

if [[ -r $fstab_file ]]; then
  fstab_status="present"
  fstab_parsed=$(awk '
    $1 !~ /^#/ && $2 == "/" {
      count++
      if (count == 1) {
        src = $1
        fs = $3
        opts = $4
      }
      if (("," $4 ",") ~ /,x-systemd\.growfs,/) {
        growfs = 1
      }
    }
    END {
      printf "%d\t%s\t%s\t%s\t%d\n", count, src, fs, opts, growfs + 0
    }
  ' "$fstab_file")
  IFS=$'\t' read -r root_row_count root_src_raw root_fstype root_opts_raw root_growfs_num <<<"$fstab_parsed"
  if (( root_row_count > 0 )); then
    root_src_kind=$(sanitize_source "$root_src_raw")
    root_opts_safe=$(sanitize_options "$root_opts_raw")
    (( root_growfs_num == 1 )) && root_growfs="yes"
    if [[ $root_src_raw == /dev/mapper/* ]]; then
      fstab_mapper_name=${root_src_raw#/dev/mapper/}
      fstab_mapper_name=${fstab_mapper_name%%\[*}
    fi
  else
    root_fstype="missing"
  fi
fi

# 2. Detect LUKS / dm-crypt root (without leaking UUIDs or secrets)
luks_signals=()
root_luks="no"

if [[ $root_src_raw == /dev/mapper/* || $root_src_raw == /dev/dm-[0-9]* ]]; then
  luks_signals+=("fstab-mapper")
fi

# Check crypttab (only when live or explicitly provided)
crypttab_status="absent"
crypttab_root_name=""
if (( ! offline_mode || crypttab_explicit )) && [[ -r $crypttab_file ]]; then
  crypttab_status="present"
  crypttab_root_name=$(awk -v want="${fstab_mapper_name:-root}" '
    $1 !~ /^#/ && NF >= 2 {
      if ($1 == want || $1 == "root" || $1 == "cryptroot" || $1 == "luksroot") {
        if ($1 ~ /^[a-zA-Z0-9._-]+$/) {
          print $1
          exit
        }
      }
    }
  ' "$crypttab_file")
  if [[ -n $crypttab_root_name ]]; then
    luks_signals+=("crypttab")
  fi
fi

# Check /proc/cmdline (only when live or explicitly provided)
cmdline_luks="no"
if (( ! offline_mode || proc_cmdline_explicit )) && [[ -r $proc_cmdline_file ]]; then
  if awk '
    {
      for (i = 1; i <= NF; i++) {
        if ($i ~ /^(rd\.luks\.(name|uuid)=|luks\.uuid=|cryptdevice=)/) {
          found = 1
          exit
        }
      }
    }
    END { exit !found }
  ' "$proc_cmdline_file"; then
    cmdline_luks="yes"
    luks_signals+=("cmdline")
  fi
fi

# Check live findmnt (only when live or --findmnt-cmd explicitly passed)
findmnt_src_kind="skipped"
if (( ! offline_mode || findmnt_explicit )); then
  if command -v "$findmnt_cmd" >/dev/null 2>&1 || [[ -x $findmnt_cmd ]]; then
    fm_src=$("$findmnt_cmd" -no SOURCE / 2>/dev/null || true)
    fm_src=${fm_src%%\[*}
    findmnt_src_kind=$(sanitize_source "$fm_src")
    if [[ $fm_src == /dev/mapper/* || $fm_src == /dev/dm-[0-9]* ]]; then
      luks_signals+=("findmnt-mapper")
    fi
  else
    findmnt_src_kind="unavailable"
  fi
fi

# Check /sys/class/block/dm-* (only when live or --sys-block-dir explicitly passed)
dm_luks_type="none"
dm_name="none"
dm_slave="none"
dm_sectors="unknown"
slave_sectors="unknown"
dm_header_mib="unknown"
if (( ! offline_mode || sys_block_explicit )) && [[ -d $sys_block_dir ]]; then
  shopt -s nullglob
  for dm_dir in "$sys_block_dir"/dm-*; do
    [[ -d $dm_dir ]] || continue
    dmuuid=$(read_trimmed "$dm_dir/dm/uuid")
    dmname=$(read_trimmed "$dm_dir/dm/name")
    case $dmuuid in
      CRYPT-LUKS2-*) dm_type="CRYPT-LUKS2" ;;
      CRYPT-LUKS1-*) dm_type="CRYPT-LUKS1" ;;
      CRYPT-*)       dm_type="CRYPT" ;;
      *)             continue ;;
    esac
    # Prefer the root mapper if multiple dm-crypt devices exist
    if [[ $dm_luks_type == "none" || $dmname == "${fstab_mapper_name:-root}" || $dmname == "root" ]]; then
      dm_luks_type=$dm_type
      if [[ $dmname =~ ^[a-zA-Z0-9._-]+$ ]]; then
        dm_name=$dmname
      else
        dm_name="crypt"
      fi
      dm_sectors=$(read_trimmed "$dm_dir/size")
      [[ $dm_sectors =~ ^[0-9]+$ ]] || dm_sectors="unknown"
      dm_slave="none"
      slave_sectors="unknown"
      dm_header_mib="unknown"
      if [[ -d $dm_dir/slaves ]]; then
        for sl in "$dm_dir/slaves"/*; do
          [[ -e $sl || -L $sl ]] || continue
          sl_base=$(basename "$sl")
          if [[ $sl_base =~ ^[a-zA-Z0-9._-]+$ ]]; then
            dm_slave=$sl_base
          fi
          if [[ -r $sys_block_dir/$sl_base/size ]]; then
            slave_sectors=$(read_trimmed "$sys_block_dir/$sl_base/size")
          elif [[ -r $sl/size ]]; then
            slave_sectors=$(read_trimmed "$sl/size")
          fi
          [[ $slave_sectors =~ ^[0-9]+$ ]] || slave_sectors="unknown"
          break
        done
      fi
      if [[ $dm_sectors =~ ^[0-9]+$ && $slave_sectors =~ ^[0-9]+$ && $slave_sectors -ge $dm_sectors ]]; then
        dm_header_mib=$(awk -v s="$slave_sectors" -v d="$dm_sectors" 'BEGIN { printf "%.1fMiB", (s - d) * 512 / 1048576 }')
      fi
    fi
  done
  shopt -u nullglob
  if [[ $dm_luks_type != "none" ]]; then
    luks_signals+=("sysfs-$dm_luks_type")
  fi
fi

if (( ${#luks_signals[@]} > 0 )); then
  root_luks="yes"
fi

# 3. Check systemd-growfs* unit state (when live or --systemctl-cmd explicit)
unit_check="skipped"
root_unit_state="skipped"
failed_growfs_units=()
if (( ! skip_systemctl )) && (( ! offline_mode || systemctl_explicit )); then
  if command -v "$systemctl_cmd" >/dev/null 2>&1 || [[ -x $systemctl_cmd ]]; then
    unit_check="checked"
    # List failed systemd-growfs* units (drain full output in awk, no SIGPIPE)
    failed_list=$("$systemctl_cmd" list-units --plain --all --no-legend --no-pager 'systemd-growfs*' 2>/dev/null | awk '
      {
        off = ($1 ~ /^systemd-growfs/ ? 0 : 1)
        unit = $(1 + off)
        act = $(3 + off)
        sub_s = $(4 + off)
        if ((act == "failed" || sub_s == "failed") && unit ~ /^systemd-growfs[a-zA-Z0-9@._:-]*\.service$/) {
          print unit
        }
      }
    ' || true)
    while IFS= read -r u; do
      [[ -n $u ]] && failed_growfs_units+=("$u")
    done <<<"$failed_list"

    show_out=$("$systemctl_cmd" show --no-pager -p LoadState -p ActiveState -p SubState -p Result -p ExecMainStatus systemd-growfs-root.service 2>/dev/null || true)
    if [[ -n $show_out ]]; then
      u_load=$(awk -F= '$1 == "LoadState" { print $2; exit }' <<<"$show_out")
      u_act=$(awk -F= '$1 == "ActiveState" { print $2; exit }' <<<"$show_out")
      u_sub=$(awk -F= '$1 == "SubState" { print $2; exit }' <<<"$show_out")
      u_res=$(awk -F= '$1 == "Result" { print $2; exit }' <<<"$show_out")
      root_unit_state="${u_load:-unknown}/${u_act:-unknown}/${u_sub:-unknown}/${u_res:-unknown}"
      if [[ $u_act == "failed" || $u_res == "exit-code" || $u_res == "signal" ]]; then
        if [[ " ${failed_growfs_units[*]-} " != *" systemd-growfs-root.service "* ]]; then
          failed_growfs_units+=("systemd-growfs-root.service")
        fi
      fi
    else
      root_unit_state="unknown"
    fi
  else
    unit_check="unavailable"
    root_unit_state="unavailable"
  fi
fi

# 4. Inspect journal / log for systemd-growfs crypt_resize() and unit errors
journal_source="skipped"
crypt_resize_eperm=0
crypt_resize_err=0
underlying_warn=0
unit_failed_log=0
last_resized="none"
failed_dev="none"

parse_growfs_log() {
  awk '
    /crypt_resize\([^)]*\).*failed:/ {
      crypt_err++
      if ($0 ~ /Operation not permitted/) crypt_eperm++
      if (match($0, /crypt_resize\(\) of \/dev\/disk\/by-[a-z-]+\//)) {
        dev = "disk-by-id"
      } else if (match($0, /crypt_resize\(\) of \/dev\/[a-zA-Z0-9._-]+/)) {
        s = substr($0, RSTART, RLENGTH)
        sub(/^crypt_resize\(\) of /, "", s)
        dev = s
      }
    }
    /Unable to resize underlying device of / {
      under_warn++
    }
    /Failed to start Grow (Root )?File System|systemd-growfs[^[:space:]]*\.service: Failed/ {
      u_fail++
    }
    /systemd-growfs\[[0-9]+\]: Successfully resized "\/" to / || /Successfully resized "\/" to / {
      if (match($0, /Successfully resized "\/" to [0-9.]+[KMGTPE]?B?/)) {
        s = substr($0, RSTART, RLENGTH)
        sub(/^Successfully resized "\/" to /, "", s)
        resized = s
      }
    }
    END {
      printf "%d\t%d\t%d\t%d\t%s\t%s\n", crypt_eperm + 0, crypt_err + 0, under_warn + 0, u_fail + 0, (resized == "" ? "none" : resized), (dev == "" ? "none" : dev)
    }
  '
}

if (( log_explicit )); then
  journal_source="file"
  j_parsed=$(parse_growfs_log <"$log_file")
  IFS=$'\t' read -r crypt_resize_eperm crypt_resize_err underlying_warn unit_failed_log last_resized failed_dev <<<"$j_parsed"
elif (( ! offline_mode || journalctl_explicit )); then
  if command -v "$journalctl_cmd" >/dev/null 2>&1 || [[ -x $journalctl_cmd ]]; then
    journal_source="journalctl(b=$journal_boot)"
    j_parsed=$("$journalctl_cmd" -b "$journal_boot" --no-pager -u 'systemd-growfs*' -t systemd-growfs 2>/dev/null | parse_growfs_log || true)
    if [[ -n $j_parsed ]]; then
      IFS=$'\t' read -r crypt_resize_eperm crypt_resize_err underlying_warn unit_failed_log last_resized failed_dev <<<"$j_parsed"
    fi
  else
    journal_source="unavailable"
  fi
fi

# 5. Inspect omarchy-mac-boot script patch status
encrypt_script_status="absent"
if [[ -r $encrypt_script ]]; then
  if awk '
    /btrfs filesystem resize max/ { has_resize = 1 }
    /omarchy_mac_encrypt_drop_growfs/ { has_drop = 1 }
    END { exit !(has_resize && has_drop) }
  ' "$encrypt_script"; then
    encrypt_script_status="patched"
  else
    encrypt_script_status="unpatched"
  fi
fi

factory_reset_status="absent"
if [[ -r $factory_reset_lib ]]; then
  if awk '
    /fstab_drop_growfs/ { has_drop = 1 }
    END { exit !has_drop }
  ' "$factory_reset_lib"; then
    factory_reset_status="patched"
  else
    factory_reset_status="unpatched"
  fi
fi

snapshot_check_status="absent"
if [[ -r $snapshot_check_cmd ]]; then
  if awk '
    /fstab_root\(\)/ { in_fn = 1 }
    in_fn && /x-systemd\.growfs/ { has_ignore = 1 }
    in_fn && /^\}/ { in_fn = 0 }
    END { exit !has_ignore }
  ' "$snapshot_check_cmd"; then
    snapshot_check_status="patched"
  else
    snapshot_check_status="unpatched"
  fi
fi

# Evaluate issues
if [[ $fstab_status == "present" && $root_row_count -eq 0 ]]; then
  add_issue "fstab has no active root (/) mount entry"
fi
if [[ $root_luks == "yes" && $root_growfs == "yes" ]]; then
  add_issue "x-systemd.growfs is set on LUKS-backed root (/) in fstab (triggers systemd-growfs crypt_resize() EPERM on every boot)"
fi
if (( require_luks )) && [[ $root_luks != "yes" ]]; then
  add_issue "--require-luks set but no LUKS/dm-crypt root detected"
fi
if (( ${#failed_growfs_units[@]} > 0 )); then
  add_issue "failed systemd-growfs unit(s): ${failed_growfs_units[*]}"
fi
if (( crypt_resize_eperm > 0 )); then
  add_issue "journal has $crypt_resize_eperm systemd-growfs crypt_resize() EPERM error(s) (device=$failed_dev)"
elif (( crypt_resize_err > 0 )); then
  add_issue "journal has $crypt_resize_err systemd-growfs crypt_resize() error(s) (device=$failed_dev)"
fi
if (( unit_failed_log > 0 )); then
  add_issue "journal has $unit_failed_log systemd-growfs unit start failure(s)"
fi
if (( require_script_fix )); then
  [[ $encrypt_script_status == "patched" ]] ||
    add_issue "omarchy-mac-encrypt lacks OMS-68 btrfs resize + drop x-systemd.growfs fix (status=$encrypt_script_status)"
  [[ $factory_reset_status == "patched" ]] ||
    add_issue "factory-reset.sh lacks OMS-68 fstab_drop_growfs fix (status=$factory_reset_status)"
  [[ $snapshot_check_status == "patched" ]] ||
    add_issue "omarchy-mac-snapshot-check lacks OMS-68 fstab_root x-systemd.growfs tolerance (status=$snapshot_check_status)"
fi

# Emit concise, sanitized report (zero UUIDs, tokens, keyfiles, or personal mounts)
signals_csv="none"
if (( ${#luks_signals[@]} > 0 )); then
  signals_csv=$(IFS=,; printf '%s' "${luks_signals[*]}")
fi
failed_units_csv="none"
if (( ${#failed_growfs_units[@]} > 0 )); then
  failed_units_csv=$(IFS=,; printf '%s' "${failed_growfs_units[*]}")
fi

printf 'fstab: status=%s root_rows=%d source=%s fstype=%s root_growfs=%s options=%s\n' \
  "$fstab_status" "$root_row_count" "$root_src_kind" "$root_fstype" "$root_growfs" "$root_opts_safe"
printf 'luks: root_luks=%s signals=%s dm_type=%s dm_name=%s slave=%s dm_sectors=%s slave_sectors=%s header=%s findmnt=%s\n' \
  "$root_luks" "$signals_csv" "$dm_luks_type" "$dm_name" "$dm_slave" "$dm_sectors" "$slave_sectors" "$dm_header_mib" "$findmnt_src_kind"
printf 'units: check=%s root_service=%s failed=%s\n' \
  "$unit_check" "$root_unit_state" "$failed_units_csv"
printf 'journal: source=%s crypt_resize_eperm=%d crypt_resize_err=%d underlying_warn=%d unit_failed=%d device=%s last_resized=%s\n' \
  "$journal_source" "$crypt_resize_eperm" "$crypt_resize_err" "$underlying_warn" "$unit_failed_log" "$failed_dev" "$last_resized"
printf 'scripts: encrypt=%s factory_reset=%s snapshot_check=%s\n' \
  "$encrypt_script_status" "$factory_reset_status" "$snapshot_check_status"

if (( ${#issues[@]} == 0 )); then
  printf 'result: PASS (0 issues)\n'
  exit 0
fi

for msg in "${issues[@]}"; do
  printf 'ISSUE: %s\n' "$msg"
done
printf 'result: FAIL (%d issue(s))\n' "${#issues[@]}"
exit 1
