#!/bin/bash
# Read-only diagnostic check for Apple AVE V4L2 M2M hardware H.264 encoding
# and omarchy-m-test's engines.py -pix_fmt nv12 requirement (OMS-63, JOURNEY 9.114).
#
# Never runs sudo and never modifies installed files or packages. Without
# --verify-bitstream, ffmpeg writes to -f null - (no disk output); with
# --verify-bitstream, it writes only to a private temp file removed on exit.
#
# Usage:
#   bash tools/ave-encode-check.sh \
#     [--v4l2-dir PATH] [--dev-dir PATH] [--ffmpeg-bin PATH] \
#     [--ffprobe-bin PATH] [--v4l2-ctl-bin PATH] [--engines-py PATH] \
#     [--seconds N] [--verify-bitstream] [--no-live-encode] \
#     [--hardware-only] [--require-engines-fix]
#
# Exit codes:
#   0  all required checks pass
#   1  one or more required checks failed
#   2  usage error
set -euo pipefail

v4l2_dir=${AVE_V4L2_DIR:-/sys/class/video4linux}
dev_dir=${AVE_DEV_DIR:-/dev}
ffmpeg_bin=${FFMPEG_BIN:-ffmpeg}
ffprobe_bin=${FFPROBE_BIN:-ffprobe}
v4l2_ctl_bin=${V4L2_CTL_BIN:-v4l2-ctl}
engines_py=${ENGINES_PY:-${HOME:-/root}/.local/share/omarchy-m-test/omarchy_m_test/engines.py}
seconds=${AVE_ENCODE_SECONDS:-1}
verify_bitstream=0
no_live_encode=0
hardware_only=0
require_engines_fix=0

usage() {
  cat >&2 <<'EOF'
usage: ave-encode-check.sh [--v4l2-dir PATH] [--dev-dir PATH]
         [--ffmpeg-bin PATH] [--ffprobe-bin PATH] [--v4l2-ctl-bin PATH]
         [--engines-py PATH] [--seconds N] [--verify-bitstream]
         [--no-live-encode] [--hardware-only] [--require-engines-fix]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --v4l2-dir)
      (($# >= 2)) || usage
      v4l2_dir=$2
      shift
      ;;
    --dev-dir)
      (($# >= 2)) || usage
      dev_dir=$2
      shift
      ;;
    --ffmpeg-bin)
      (($# >= 2)) || usage
      ffmpeg_bin=$2
      shift
      ;;
    --ffprobe-bin)
      (($# >= 2)) || usage
      ffprobe_bin=$2
      shift
      ;;
    --v4l2-ctl-bin)
      (($# >= 2)) || usage
      v4l2_ctl_bin=$2
      shift
      ;;
    --engines-py)
      (($# >= 2)) || usage
      engines_py=$2
      shift
      ;;
    --seconds)
      (($# >= 2)) || usage
      seconds=$2
      shift
      ;;
    --verify-bitstream)
      verify_bitstream=1
      ;;
    --no-live-encode)
      no_live_encode=1
      ;;
    --hardware-only)
      hardware_only=1
      ;;
    --require-engines-fix)
      require_engines_fix=1
      ;;
    -h|--help)
      usage
      ;;
    *)
      printf 'unknown option: %s\n' "$1" >&2
      usage
      ;;
  esac
  shift
done

if [[ ! $seconds =~ ^[1-9][0-9]*$ ]]; then
  printf 'invalid --seconds value: %s (expected positive integer)\n' "$seconds" >&2
  usage
fi

issues=0
tmpdir=""
cleanup() {
  if [[ -n $tmpdir ]]; then
    rm -rf "$tmpdir"
  fi
}
trap cleanup EXIT

read_first_line() {
  local path=$1 line=""
  [[ -r $path ]] || return 1
  IFS= read -r line <"$path" || [[ -n $line ]] || return 1
  printf '%s' "$line"
}

uevent_value() {
  local path=$1 key=$2 line=""
  [[ -r $path ]] || return 1
  while IFS= read -r line; do
    if [[ $line == "$key="* ]]; then
      printf '%s' "${line#*=}"
      return 0
    fi
  done <"$path"
  return 1
}

parse_v4l2_fourccs() {
  awk -F"'" '/\[[0-9]+\]: '\''[A-Z0-9]{4}'\''/ { if (out != "") out = out ","; out = out $2 } END { print out }'
}

# --- 1. Apple AVE V4L2 M2M device ---
ave_node=""
ave_name=""
ave_driver=""
ave_compat=""
ave_raw_fmts=""
ave_coded_fmts=""

find_ave_device() {
  local d node name fallback_node="" fallback_name=""
  shopt -s nullglob
  local -a entries=("$v4l2_dir"/video*)
  shopt -u nullglob

  for d in "${entries[@]}"; do
    node=$(basename "$d")
    [[ $node =~ ^video[0-9]{1,3}$ ]] || continue
    [[ -r $d/name ]] || continue
    name=$(read_first_line "$d/name" || true)
    if [[ $name == "apple-ave" ]]; then
      ave_node=$node
      ave_name=$name
      return 0
    fi
    if [[ -z $fallback_node && $name =~ (^|[^A-Za-z0-9_])ave([^A-Za-z0-9_]|$) ]]; then
      fallback_node=$node
      fallback_name=$name
    fi
  done

  if [[ -n $fallback_node ]]; then
    ave_node=$fallback_node
    ave_name=$fallback_name
    return 0
  fi
  return 1
}

if find_ave_device; then
  ave_driver=$(uevent_value "$v4l2_dir/$ave_node/device/uevent" DRIVER || printf 'unknown')
  ave_compat=$(uevent_value "$v4l2_dir/$ave_node/device/uevent" OF_COMPATIBLE_0 || printf 'none')

  extra_ave=""
  if command -v "$v4l2_ctl_bin" >/dev/null 2>&1 && [[ -e "$dev_dir/$ave_node" ]]; then
    out_fmts_raw=$("$v4l2_ctl_bin" -d "$dev_dir/$ave_node" --list-formats-out 2>/dev/null || true)
    cap_fmts_raw=$("$v4l2_ctl_bin" -d "$dev_dir/$ave_node" --list-formats 2>/dev/null || true)
    ave_raw_fmts=$(printf '%s\n' "$out_fmts_raw" | parse_v4l2_fourccs)
    ave_coded_fmts=$(printf '%s\n' "$cap_fmts_raw" | parse_v4l2_fourccs)
    [[ -n $ave_raw_fmts ]] && extra_ave+=" raw_fmts=$ave_raw_fmts"
    [[ -n $ave_coded_fmts ]] && extra_ave+=" coded_fmts=$ave_coded_fmts"
  fi

  if [[ -n $ave_raw_fmts && ",$ave_raw_fmts," != *",NV12,"* ]]; then
    printf 'ave_device: FAIL (node=%s name=%s driver=%s compatible=%s%s reason=missing_NV12_output_format)\n' \
      "$ave_node" "$ave_name" "$ave_driver" "$ave_compat" "$extra_ave"
    issues=$((issues + 1))
  else
    printf 'ave_device: PASS (node=%s name=%s driver=%s compatible=%s%s)\n' \
      "$ave_node" "$ave_name" "$ave_driver" "$ave_compat" "$extra_ave"
  fi
else
  printf 'ave_device: FAIL (no apple-ave V4L2 device under %s)\n' "$v4l2_dir"
  issues=$((issues + 1))
fi

# --- 2. ffmpeg h264_v4l2m2m encoder availability ---
ffmpeg_ok=0
ffmpeg_version="unknown"

if command -v "$ffmpeg_bin" >/dev/null 2>&1; then
  ver_out=$("$ffmpeg_bin" -version 2>/dev/null || true)
  ffmpeg_version=$(printf '%s\n' "$ver_out" | awk 'NR == 1 && /^ffmpeg version / { print $3; exit }')
  [[ -n $ffmpeg_version ]] || ffmpeg_version="unknown"

  enc_help_rc=0
  enc_help_out=$("$ffmpeg_bin" -nostdin -hide_banner -h encoder=h264_v4l2m2m 2>&1) || enc_help_rc=$?
  if (( enc_help_rc == 0 )) && printf '%s\n' "$enc_help_out" | grep -Fq 'Encoder h264_v4l2m2m'; then
    ffmpeg_ok=1
    printf 'ffmpeg_encoder: PASS (encoder=h264_v4l2m2m version=%s)\n' "$ffmpeg_version"
  else
    printf 'ffmpeg_encoder: FAIL (encoder=h264_v4l2m2m version=%s reason=encoder_unavailable)\n' "$ffmpeg_version"
    issues=$((issues + 1))
  fi
else
  printf 'ffmpeg_encoder: FAIL (missing=%s)\n' "$ffmpeg_bin"
  issues=$((issues + 1))
fi

# --- 3. Live H.264 V4L2 M2M encode with -pix_fmt nv12 ---
expected_frames=$((seconds * 30))

if (( no_live_encode )); then
  printf 'nv12_encode: INFO (skipped=no_live_encode seconds=%s)\n' "$seconds"
elif [[ -z $ave_node || $ffmpeg_ok -eq 0 ]]; then
  printf 'nv12_encode: INFO (skipped=missing_prerequisite)\n'
else
  enc_target="-"
  enc_fmt="null"
  if (( verify_bitstream )); then
    tmpdir=$(mktemp -d /tmp/ave-encode-check.XXXXXXXX)
    enc_target="$tmpdir/test.h264"
    enc_fmt="h264"
  fi

  enc_rc=0
  enc_out=$("$ffmpeg_bin" -nostdin -hide_banner -benchmark \
    -f lavfi -i "testsrc2=size=1920x1080:rate=30" -t "$seconds" \
    -c:v h264_v4l2m2m -pix_fmt nv12 -f "$enc_fmt" "$enc_target" 2>&1) || enc_rc=$?

  norm_out=$(printf '%s\n' "$enc_out" | tr '\r' '\n')
  enc_frames=$(printf '%s\n' "$norm_out" | awk '
    {
      s = $0
      while (match(s, /frame=[[:space:]]*[0-9]+/)) {
        tok = substr(s, RSTART, RLENGTH)
        sub(/^frame=[[:space:]]*/, "", tok)
        last = tok
        s = substr(s, RSTART + RLENGTH)
      }
    }
    END { print last }
  ')
  enc_rtime=$(printf '%s\n' "$norm_out" | awk '
    {
      s = $0
      while (match(s, /rtime=[0-9]+(\.[0-9]+)?s/)) {
        tok = substr(s, RSTART, RLENGTH)
        sub(/^rtime=/, "", tok)
        sub(/s$/, "", tok)
        last = tok
        s = substr(s, RSTART + RLENGTH)
      }
    }
    END { print last }
  ')
  used_dev=$(printf '%s\n' "$norm_out" | awk '
    /Using device \/dev\/video[0-9]+/ {
      match($0, /\/dev\/video[0-9]+/)
      if (RSTART > 0) dev = substr($0, RSTART, RLENGTH)
    }
    END { print dev }
  ')

  if (( enc_rc != 0 )) || [[ ! $enc_frames =~ ^[0-9]+$ ]] || (( 10#$enc_frames < expected_frames )); then
    err_reason=$(printf '%s\n' "$norm_out" | awk '
      /Encoder requires .* pixel format/ { msg = $0; found = 1 }
      NF { last = $0 }
      END { print (found ? msg : last) }
    ')
    err_reason=${err_reason// /_}
    [[ -n $err_reason ]] || err_reason="exit_$enc_rc"
    printf 'nv12_encode: FAIL (rc=%d frames=%s/%d reason=%s)\n' \
      "$enc_rc" "${enc_frames:-0}" "$expected_frames" "$err_reason"
    issues=$((issues + 1))
  else
    enc_fps="unknown"
    if [[ -n $enc_rtime ]] && awk -v r="$enc_rtime" 'BEGIN { exit !(r + 0 > 0) }'; then
      enc_fps=$(awk -v f="$enc_frames" -v r="$enc_rtime" 'BEGIN { printf "%.0f", f / r }')
    fi

    bitstream_info=""
    bitstream_fail=0
    if (( verify_bitstream )); then
      if ! command -v "$ffprobe_bin" >/dev/null 2>&1; then
        bitstream_info=" bitstream=ffprobe_missing"
        bitstream_fail=1
      else
        probe_rc=0
        probe_out=$("$ffprobe_bin" -hide_banner -v error -count_frames -select_streams v:0 \
          -show_entries stream=codec_name,profile,width,height,nb_read_frames \
          -of default=nw=1 "$enc_target" 2>&1) || probe_rc=$?

        p_codec=$(printf '%s\n' "$probe_out" | awk -F= '$1 == "codec_name" { print $2; exit }')
        p_profile=$(printf '%s\n' "$probe_out" | awk -F= '$1 == "profile" { print $2; exit }')
        p_width=$(printf '%s\n' "$probe_out" | awk -F= '$1 == "width" { print $2; exit }')
        p_height=$(printf '%s\n' "$probe_out" | awk -F= '$1 == "height" { print $2; exit }')
        p_frames=$(printf '%s\n' "$probe_out" | awk -F= '$1 == "nb_read_frames" { print $2; exit }')

        dec_rc=0
        dec_err=$("$ffmpeg_bin" -nostdin -hide_banner -v error -i "$enc_target" -f null - 2>&1) || dec_rc=$?
        dec_err_lines=0
        if [[ -n $dec_err ]]; then
          dec_err_lines=$(printf '%s\n' "$dec_err" | wc -l)
        fi

        if (( probe_rc != 0 || dec_rc != 0 || dec_err_lines > 0 )) \
           || [[ $p_codec != "h264" || $p_width != "1920" || $p_height != "1080" ]] \
           || [[ ! $p_frames =~ ^[0-9]+$ ]] || (( 10#$p_frames < expected_frames )); then
          bitstream_info=" bitstream=invalid(codec=${p_codec:-none},size=${p_width:-0}x${p_height:-0},frames=${p_frames:-0},dec_rc=$dec_rc,dec_err=$dec_err_lines)"
          bitstream_fail=1
        else
          bitstream_info=" bitstream=${p_codec}:${p_profile:-unknown}:${p_width}x${p_height}:${p_frames}frames:0err"
        fi
      fi
    fi

    extra_enc=""
    [[ -n $used_dev ]] && extra_enc+=" device=$used_dev"
    [[ -n $enc_rtime ]] && extra_enc+=" rtime=${enc_rtime}s"
    [[ $enc_fps != "unknown" ]] && extra_enc+=" fps=$enc_fps"
    extra_enc+=$bitstream_info

    if (( bitstream_fail )); then
      printf 'nv12_encode: FAIL (frames=%s/%d pix_fmt=nv12%s)\n' \
        "$enc_frames" "$expected_frames" "$extra_enc"
      issues=$((issues + 1))
    else
      printf 'nv12_encode: PASS (frames=%s/%d pix_fmt=nv12%s)\n' \
        "$enc_frames" "$expected_frames" "$extra_enc"
    fi
  fi
fi

# --- 4. omarchy-m-test engines.py ENCODE_ARGV check ---
check_engines_encode_argv() {
  local path=$1
  awk '
    BEGIN { in_def = 0; buf = "" }
    /^[[:space:]]*ENCODE_ARGV[[:space:]]*=/ { in_def = 1 }
    in_def {
      line = $0
      sub(/#.*$/, "", line)
      buf = buf " " line
      if (index(line, "]") > 0) {
        in_def = 0
        exit
      }
    }
    END {
      if (buf == "") {
        print "no_encode_argv"
        exit 0
      }
      has_codec = (buf ~ /["'\'']h264_v4l2m2m["'\'']/)
      has_nv12 = (buf ~ /["'\'']-pix_fmt["'\''][[:space:]]*,[[:space:]]*["'\'']nv12["'\'']/)
      if (has_codec && has_nv12) {
        print "ok"
      } else if (!has_codec) {
        print "no_h264_v4l2m2m"
      } else {
        print "missing_nv12"
      }
    }
  ' "$path"
}

if [[ -r $engines_py ]]; then
  engines_state=$(check_engines_encode_argv "$engines_py")
  case $engines_state in
    ok)
      printf 'engines_py: PASS (path=%s pix_fmt=nv12)\n' "$engines_py"
      ;;
    missing_nv12)
      if (( hardware_only && ! require_engines_fix )); then
        printf 'engines_py: INFO (path=%s pix_fmt=missing hardware_only=yes)\n' "$engines_py"
      else
        printf 'engines_py: FAIL (path=%s pix_fmt=missing reason=omits_-pix_fmt_nv12)\n' "$engines_py"
        issues=$((issues + 1))
      fi
      ;;
    *)
      if (( hardware_only && ! require_engines_fix )); then
        printf 'engines_py: INFO (path=%s state=%s hardware_only=yes)\n' "$engines_py" "$engines_state"
      else
        printf 'engines_py: FAIL (path=%s state=%s)\n' "$engines_py" "$engines_state"
        issues=$((issues + 1))
      fi
      ;;
  esac
else
  if (( require_engines_fix )); then
    printf 'engines_py: FAIL (missing=%s)\n' "$engines_py"
    issues=$((issues + 1))
  else
    printf 'engines_py: INFO (missing=%s)\n' "$engines_py"
  fi
fi

if (( issues == 0 )); then
  printf 'result: PASS (0 issues)\n'
  exit 0
else
  printf 'result: FAIL (%d issues)\n' "$issues"
  exit 1
fi
