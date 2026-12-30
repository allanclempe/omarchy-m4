#!/bin/bash
# Read-only hold-audit and derivation consistency check for J616c (OMS-51, JOURNEY 9.118).
#
# Verifies:
#   1. tools/derive-j616c-image syntax, 7.3.0.aurora1-3.1 kernel/headers pins,
#      SHA-256 table completeness, IgnorePkg holds, and 3.1 module/DTB checks.
#   2. Optional staged .pkg.tar.xz SHA-256 verification (--pkgs-dir).
#   3. Live /etc/pacman.conf IgnorePkg alignment against HOLDS and installed (-Q)
#      vs repository (-Si) versions (read-only; never runs sudo or pacman -Sy).
#   4. Every J616c image workaround's live state and concrete drop criterion.
#
# Never prints pacman Server/Include URLs, mirrorlists, credentials, hostnames,
# or raw $HOME paths.
#
# Usage:
#   bash tools/j616c-holds-check.sh \
#     [--derive PATH] [--pacman-conf PATH] [--pacman-conf-bin PATH] \
#     [--root PATH] [--pacman-q-file PATH] [--pacman-si-file PATH] \
#     [--pkgs-dir PATH] [--require-all-pkgs] [--derive-only] [--strict-live]
#
# Exit codes:
#   0  all required checks pass
#   1  one or more required checks failed
#   2  usage error or missing explicit input path
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
derive_path=$script_dir/derive-j616c-image
pacman_conf=${PACMAN_CONF:-/etc/pacman.conf}
pacman_conf_bin=${PACMAN_CONF_BIN:-pacman-conf}
root_dir=/
pacman_q_file=""
pacman_si_file=""
pkgs_dir=""
require_all_pkgs=0
derive_only=0
strict_live=0
explicit_pacman_conf=0

usage() {
  cat >&2 <<'EOF'
usage: j616c-holds-check.sh [--derive PATH] [--pacman-conf PATH]
         [--pacman-conf-bin PATH] [--root PATH] [--pacman-q-file PATH]
         [--pacman-si-file PATH] [--pkgs-dir PATH] [--require-all-pkgs]
         [--derive-only] [--strict-live]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --derive)
      (($# >= 2)) || usage
      derive_path=$2
      shift
      ;;
    --pacman-conf)
      (($# >= 2)) || usage
      pacman_conf=$2
      explicit_pacman_conf=1
      shift
      ;;
    --pacman-conf-bin)
      (($# >= 2)) || usage
      pacman_conf_bin=$2
      shift
      ;;
    --root)
      (($# >= 2)) || usage
      root_dir=${2%/}
      [[ -n $root_dir ]] || root_dir=/
      shift
      ;;
    --pacman-q-file)
      (($# >= 2)) || usage
      pacman_q_file=$2
      shift
      ;;
    --pacman-si-file)
      (($# >= 2)) || usage
      pacman_si_file=$2
      shift
      ;;
    --pkgs-dir)
      (($# >= 2)) || usage
      pkgs_dir=$2
      shift
      ;;
    --require-all-pkgs)
      require_all_pkgs=1
      ;;
    --derive-only)
      derive_only=1
      ;;
    --strict-live)
      strict_live=1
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

[[ -f $derive_path ]] || { printf 'error: derive script not found: %s\n' "$derive_path" >&2; exit 2; }
if [[ -n $pacman_q_file && ! -f $pacman_q_file ]]; then
  printf 'error: pacman -Q file not found: %s\n' "$pacman_q_file" >&2
  exit 2
fi
if [[ -n $pacman_si_file && ! -f $pacman_si_file ]]; then
  printf 'error: pacman -Si file not found: %s\n' "$pacman_si_file" >&2
  exit 2
fi
if [[ -n $pkgs_dir && ! -d $pkgs_dir ]]; then
  printf 'error: pkgs dir not found: %s\n' "$pkgs_dir" >&2
  exit 2
fi
if (( ! derive_only && explicit_pacman_conf )) && [[ ! -f $pacman_conf ]]; then
  printf 'error: pacman.conf not found: %s\n' "$pacman_conf" >&2
  exit 2
fi
if (( ! derive_only )) && [[ ! -d $root_dir ]]; then
  printf 'error: root dir not found: %s\n' "$root_dir" >&2
  exit 2
fi
if (( ! explicit_pacman_conf )) && [[ $root_dir != / ]]; then
  pacman_conf=$root_dir/etc/pacman.conf
fi

root_path() {
  if [[ $root_dir == / ]]; then
    printf '%s' "$1"
  else
    printf '%s%s' "$root_dir" "$1"
  fi
}

issues=0
warnings=0

# 1. Syntax check on tools/derive-j616c-image.
if bash -n "$derive_path" 2>/dev/null; then
  printf 'derive_syntax: PASS\n'
else
  printf 'derive_syntax: FAIL (bash -n failed)\n'
  issues=$((issues + 1))
fi

# 2. Static parse and consistency audit of tools/derive-j616c-image + optional --pkgs-dir.
derive_meta=$(python3 - "$derive_path" "$pkgs_dir" "$require_all_pkgs" <<'PY'
import hashlib, os, re, sys

derive_path, pkgs_dir, req_all = sys.argv[1], sys.argv[2], int(sys.argv[3])
text = open(derive_path, encoding="utf-8").read()

def parse_assoc(name):
    m = re.search(rf"declare -A {name}=\((.*?)\n\)", text, re.S)
    if not m:
        return {}
    out = {}
    for line in m.group(1).splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        kv = re.match(r"^\[([^\]]+)\]=(.+)$", line)
        if kv:
            out[kv.group(1)] = kv.group(2).strip().strip('"').strip("'")
    return out

def parse_var(name):
    m = re.search(rf'^{name}=(?:"([^"]*)"|\'([^\']*)\'|([^\s#]+))', text, re.M)
    if not m:
        return ""
    return next(g for g in m.groups() if g is not None)

edge_pins = parse_assoc("EDGE_PINS")
patched = parse_assoc("PATCHED")
pkg_sha = parse_assoc("PKG_SHA256")
holds = parse_var("HOLDS").split()
qemu_ver = parse_var("QEMU_VERSION")
stage1_sha = parse_var("STAGE1_SHA256")
stage2_sha = parse_var("STAGE2_SHA256")

# Expand $QEMU_VERSION in PKG_SHA256 keys cleanly.
pkg_sha_expanded = {k.replace("$QEMU_VERSION", qemu_ver): v for k, v in pkg_sha.items()}

hex64 = re.compile(r"^[0-9a-f]{64}$")
problems = []

kver_pin = patched.get("linux-aurora", "")
hver_pin = patched.get("linux-aurora-headers", "")
if kver_pin != "7.3.0.aurora1-3.1" or hver_pin != "7.3.0.aurora1-3.1":
    problems.append(f"kernel_pin_mismatch(linux-aurora={kver_pin or 'missing'},headers={hver_pin or 'missing'})")

req_holds = ["linux-aurora", "linux-aurora-headers", "aquamarine", "hyprland", "hyprpm", "omarchy-hyprland-titlebars"]
missing_holds = [h for h in req_holds if h not in holds]
if missing_holds:
    problems.append("missing_holds:" + ",".join(missing_holds))

for pkg, ver in patched.items():
    matches = [f for f in pkg_sha_expanded if f.startswith(f"{pkg}-{ver}-aarch64.pkg.tar.")]
    if not matches:
        problems.append(f"missing_pkg_sha256:{pkg}-{ver}")

for extra_pkg in ("qemu-user-static", "qemu-user-static-binfmt", "aurora-userpages"):
    if not any(f.startswith(f"{extra_pkg}-") for f in pkg_sha_expanded):
        problems.append(f"missing_pkg_sha256:{extra_pkg}")

for fname, digest in pkg_sha_expanded.items():
    if not hex64.match(digest):
        problems.append(f"bad_sha256:{fname}")

if not hex64.match(stage1_sha) or not hex64.match(stage2_sha):
    problems.append("bad_stage_sha256")

required_markers = [
    ("verify_kernel_tree", "verify_kernel_tree()"),
    ("26B123", "ane_26b123_#1954"),
    ("isp_setfile_snf_radial", "isp_snf_#2233"),
    ("26B123 for T6041 (normalized loaded image, 32-core J616C)", "gpu_32core_#3496"),
    (r"\xd1\xde\xba\x05", "ave_26b123_#3596"),
    ("H16 27.2 26B123 J616C 32-core", "ane_32core_#3690"),
    ("T6041 S2R: down by the host stop, own suspend skipped", "dcp_s2r_#3687"),
    ("5Rings12drain_report", "gpu_stats_tag32_#3767"),
    ("192000", "gpu_pstate_8ms_#3775"),
    ("CONFIG_ACPI_PLATFORM_PROFILE=y", "clpc_kconfig_#3995"),
    ("devm_platform_profile_register", "clpc_sym_#3995"),
    ("apple_clpc_profile_probe", "clpc_probe_#3995"),
    ("apple,high-power-mode", "clpc_dtb_high_power"),
    ("afk_name_fallback", "dcp_afk_btf_#3768"),
    ("apple_dcp_hw_t6041", "dcp_afk_t6041_oms59"),
]
missing_markers = [label for needle, label in required_markers if needle not in text]
if missing_markers:
    problems.append("missing_kernel_checks:" + ",".join(missing_markers))

if problems:
    print("DERIVE_CHECK=FAIL " + " ".join(problems))
else:
    print(f"DERIVE_CHECK=PASS kernel={kver_pin} holds={','.join(holds)} pkgs={len(pkg_sha_expanded)} checks={len(required_markers)}")

print("HOLDS=" + " ".join(holds))
print("KERNEL_PIN=" + kver_pin)

if pkgs_dir:
    pkg_issues = []
    checked = 0
    targets = list(pkg_sha_expanded.keys()) if req_all else [
        f for f in pkg_sha_expanded
        if f.startswith(f"linux-aurora-{kver_pin}-") or f.startswith(f"linux-aurora-headers-{hver_pin}-")
    ]
    for fname in sorted(targets):
        fpath = os.path.join(pkgs_dir, fname)
        if not os.path.isfile(fpath):
            pkg_issues.append(f"missing:{fname}")
            continue
        h = hashlib.sha256()
        with open(fpath, "rb") as fh:
            for chunk in iter(lambda: fh.read(1 << 20), b""):
                h.update(chunk)
        got = h.hexdigest()
        if got != pkg_sha_expanded[fname]:
            pkg_issues.append(f"sha_mismatch:{fname}")
        else:
            checked += 1
    if pkg_issues:
        print("PKGS_CHECK=FAIL " + " ".join(pkg_issues))
    else:
        print(f"PKGS_CHECK=PASS checked={checked}")
PY
)

derive_line=$(awk '/^DERIVE_CHECK=/ { sub(/^DERIVE_CHECK=/, ""); print }' <<<"$derive_meta")
holds_str=$(awk '/^HOLDS=/ { sub(/^HOLDS=/, ""); print }' <<<"$derive_meta")
pkgs_line=$(awk '/^PKGS_CHECK=/ { sub(/^PKGS_CHECK=/, ""); print }' <<<"$derive_meta")

if [[ $derive_line == PASS* ]]; then
  printf 'derive_pins: %s\n' "$derive_line"
else
  printf 'derive_pins: %s\n' "$derive_line"
  issues=$((issues + 1))
fi

if [[ -n $pkgs_line ]]; then
  if [[ $pkgs_line == PASS* ]]; then
    printf 'staged_pkgs: %s\n' "$pkgs_line"
  else
    printf 'staged_pkgs: %s\n' "$pkgs_line"
    issues=$((issues + 1))
  fi
fi

if (( derive_only )); then
  if (( issues == 0 )); then
    printf 'result: PASS (0 issues, %d warnings, derive-only)\n' "$warnings"
    exit 0
  else
    printf 'result: FAIL (%d issues, %d warnings, derive-only)\n' "$issues" "$warnings"
    exit 1
  fi
fi

# 3. Live /etc/pacman.conf IgnorePkg audit (never prints Server/Include/comments).
parse_ignorepkg_fallback() {
  awk '
    {
      line = $0
      sub(/#.*$/, "", line)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      if (line == "") next
      if (line ~ /^\[[^]]+\]$/) {
        in_opts = (line == "[options]")
        next
      }
      if (in_opts && line ~ /^IgnorePkg[[:space:]]*=/) {
        sub(/^IgnorePkg[[:space:]]*=[[:space:]]*/, "", line)
        n = split(line, parts, /[[:space:]]+/)
        for (i = 1; i <= n; i++) if (parts[i] != "") print parts[i]
      }
    }
  ' "$1"
}

ignore_source=fallback
declare -a live_ignores=()
if [[ -f $pacman_conf ]]; then
  if (( ! explicit_pacman_conf )) && [[ $root_dir == / ]] && command -v "$pacman_conf_bin" >/dev/null 2>&1; then
    if out=$("$pacman_conf_bin" IgnorePkg 2>/dev/null); then
      ignore_source=pacman-conf
      while IFS= read -r item; do
        [[ -n $item ]] && live_ignores+=("$item")
      done <<<"$out"
    fi
  fi
  if [[ $ignore_source == fallback ]]; then
    if [[ $root_dir == / ]] && command -v "$pacman_conf_bin" >/dev/null 2>&1 && out=$("$pacman_conf_bin" --config "$pacman_conf" IgnorePkg 2>/dev/null); then
      ignore_source=pacman-conf
      while IFS= read -r item; do
        [[ -n $item ]] && live_ignores+=("$item")
      done <<<"$out"
    else
      while IFS= read -r item; do
        [[ -n $item ]] && live_ignores+=("$item")
      done < <(parse_ignorepkg_fallback "$pacman_conf")
    fi
  fi
else
  printf 'live_ignorepkg: FAIL (missing %s)\n' "$pacman_conf"
  issues=$((issues + 1))
fi

if [[ -f $pacman_conf ]]; then
  declare -a missing_live=() extra_live=()
  read -r -a expected_holds <<<"$holds_str"
  for h in "${expected_holds[@]}"; do
    found=0
    if (( ${#live_ignores[@]} > 0 )); then
      for l in "${live_ignores[@]}"; do
        if [[ $l == "$h" ]]; then found=1; break; fi
      done
    fi
    (( found )) || missing_live+=("$h")
  done
  if (( ${#live_ignores[@]} > 0 )); then
    for l in "${live_ignores[@]}"; do
      found=0
      for h in "${expected_holds[@]}"; do
        if [[ $l == "$h" ]]; then found=1; break; fi
      done
      (( found )) || extra_live+=("$l")
    done
  fi
  if (( ${#missing_live[@]} > 0 )); then
    printf 'live_ignorepkg: FAIL (source=%s missing=%s)\n' "$ignore_source" "$(IFS=,; printf '%s' "${missing_live[*]}")"
    issues=$((issues + 1))
  elif (( ${#extra_live[@]} > 0 )); then
    if (( strict_live )); then
      printf 'live_ignorepkg: FAIL (source=%s extra=%s)\n' "$ignore_source" "$(IFS=,; printf '%s' "${extra_live[*]}")"
      issues=$((issues + 1))
    else
      printf 'live_ignorepkg: WARN (source=%s holds_ok=yes extra=%s)\n' "$ignore_source" "$(IFS=,; printf '%s' "${extra_live[*]}")"
      warnings=$((warnings + 1))
    fi
  else
    printf 'live_ignorepkg: PASS (source=%s count=%d holds=%s)\n' "$ignore_source" "${#live_ignores[@]}" "$(IFS=,; printf '%s' "${live_ignores[*]}")"
  fi
fi

# 4. Read-only package version audit (-Q vs -Si; never runs -Sy).
declare -A pkg_q=() pkg_si=()
audit_pkgs=(
  linux-aurora linux-aurora-headers aquamarine hyprland hyprpm omarchy-hyprland-titlebars
  qemu-user-static qemu-user-static-binfmt aurora-userpages
  aura omarchy-mac-boot omarchy-mac speakersafetyd libva-v4l2_request-avd
  mesa-aurora vulkan-aurora linux-firmware-realtek aurora-touchid-rearm
)

if [[ -n $pacman_q_file ]]; then
  while read -r p v _; do
    [[ -n $p && -n $v ]] && pkg_q[$p]=$v
  done <"$pacman_q_file"
elif command -v pacman >/dev/null 2>&1; then
  while read -r p v; do
    [[ -n $p && -n $v ]] && pkg_q[$p]=$v
  done < <(pacman -Q "${audit_pkgs[@]}" 2>/dev/null || true)
fi

if [[ -n $pacman_si_file ]]; then
  while read -r p v _; do
    [[ -n $p && -n $v ]] && pkg_si[$p]=$v
  done <"$pacman_si_file"
elif command -v pacman >/dev/null 2>&1; then
  for p in "${audit_pkgs[@]}"; do
    si_val=$(pacman -Si "$p" 2>/dev/null | awk '
      /^Repository[[:space:]]*:/ { r = $3 }
      /^Version[[:space:]]*:/    { v = $3; if (r != "") { print r "/" v; exit } }
    ' || true)
    [[ -n $si_val ]] && pkg_si[$p]=$si_val
  done
fi

declare -A pkg_disposition=(
  [linux-aurora]="MUST_HOLD"
  [linux-aurora-headers]="MUST_HOLD"
  [aquamarine]="MUST_HOLD"
  [hyprland]="MUST_HOLD"
  [hyprpm]="MUST_HOLD"
  [omarchy-hyprland-titlebars]="MUST_HOLD"
  [qemu-user-static]="MUST_KEEP_PKGS"
  [qemu-user-static-binfmt]="MUST_KEEP_PKGS"
  [aurora-userpages]="READY_AT_NEXT_EDGE_BUMP"
  [aura]="READY_AT_NEXT_EDGE_BUMP"
  [omarchy-mac-boot]="READY_AT_NEXT_EDGE_BUMP"
  [omarchy-mac]="READY_AT_NEXT_EDGE_BUMP"
  [speakersafetyd]="TRACKED"
  [libva-v4l2_request-avd]="TRACKED"
  [mesa-aurora]="TRACKED"
  [vulkan-aurora]="TRACKED"
  [linux-firmware-realtek]="TRACKED"
  [aurora-touchid-rearm]="TRACKED"
)

declare -A pkg_drop=(
  [linux-aurora]="edge linux-aurora passes all 9 verify_kernel_tree checks (#3496/#3596/#3670/#3687/#3688/#3690/#3767/#3775/#3995/OMS-59)"
  [linux-aurora-headers]="drop in lockstep with linux-aurora"
  [aquamarine]="omarchy-pkgs#2739 merges or T6041 fw27 primary plane exposes XR24"
  [hyprland]="omarchy-pkgs#3854 and direct-scanout swapchain fix merge or primary plane exposes XR24"
  [hyprpm]="drop in lockstep with hyprland"
  [omarchy-hyprland-titlebars]="drop in lockstep with hyprland (ABI-locked plugin)"
  [qemu-user-static]="both omarchy-pkgs#3602 (47-bit mmap) and #3603 (Linux AIO) merge (#3505 alone is insufficient)"
  [qemu-user-static-binfmt]="drop in lockstep with qemu-user-static"
  [aurora-userpages]="bump EDGE_PINS to omarchy/aurora-userpages and drop /etc/default/grub.d check"
  [aura]="bump EDGE_PINS to aura>=1.0.0b17.r20261202-2 and verify edge Stage 1/2 cold boot; drop M1N1= and owner-boot-chain"
  [omarchy-mac-boot]="bump EDGE_PINS to omarchy-mac-boot>=20261129-3 (#209 merged) and drop PKGS 20261128-0.1"
  [omarchy-mac]="bump EDGE_PINS to omarchy-mac>=0.2.12-1 and drop PKGS 0.2.8-1.1 (#210 still open separately)"
  [speakersafetyd]="95-speakersafetyd.rules adds AppleJ616 (drop 96-speakersafetyd-j616.rules)"
  [libva-v4l2_request-avd]="already in [omarchy] with aurora_drv_video.so alias (OMS-4 done)"
  [mesa-aurora]="keep in EDGE_PINS"
  [vulkan-aurora]="keep in EDGE_PINS"
  [linux-firmware-realtek]="base Mac image ships USB dongle firmware by default (OMS-7)"
  [aurora-touchid-rearm]="omarchy-mac carries OMS-40 greetd/login PAM re-arm patch"
)

for p in "${audit_pkgs[@]}"; do
  q=${pkg_q[$p]:-not_installed}
  si=${pkg_si[$p]:-unknown}
  printf 'pkg_audit[%s]: status=%s installed=%s repo=%s drop="%s"\n' \
    "$p" "${pkg_disposition[$p]}" "$q" "$si" "${pkg_drop[$p]}"
done

# Highlight qemu-user-static silent-overwrite hazard on live Mac (same version 1:11.1.3-1).
if [[ ${pkg_q[qemu-user-static]:-} == "1:11.1.3-1" && ${pkg_si[qemu-user-static]:-} == "omarchy/1:11.1.3-1" ]]; then
  printf 'qemu_pkgrel_note: WARN (installed and omarchy/ both 1:11.1.3-1; edge carries #3505 only, not #3602/#3603; next edge pkgrel bump before #3602/#3603 merge would drop 47-bit/AIO patches)\n'
  warnings=$((warnings + 1))
fi

# 5. Live image workarounds audit against --root.
# 5a. aura Stage 1/2 pin (M1N1= + owner-boot-chain)
m1n1_defaults=$(root_path /etc/default/update-m1n1)
owner_marker=$(root_path /etc/omarchy-mac-boot/owner-boot-chain)
m1n1_pinned=no
if [[ -f $m1n1_defaults ]] && grep -Eq '^[[:space:]]*(export[[:space:]]+)?M1N1=' "$m1n1_defaults"; then
  m1n1_pinned=yes
fi
owner_active=no
[[ -f $owner_marker ]] && owner_active=yes
aura_si=${pkg_si[aura]:-}
aura_ver=${aura_si#*/}
aura_ready=0
if [[ $aura_si == omarchy/* ]]; then
  if command -v vercmp >/dev/null 2>&1; then
    (( $(vercmp "$aura_ver" "1.0.0b17") >= 0 )) && aura_ready=1
  elif [[ $aura_ver =~ ^1\.0\.0b(1[7-9]|[2-9][0-9]) || $aura_ver =~ ^(1\.0\.0[^b]|1\.0\.[1-9]|1\.[1-9]|[2-9]\.) ]]; then
    aura_ready=1
  fi
fi
if (( aura_ready )); then
  printf 'workaround[aura_stage12_pin]: READY_AT_NEXT_EDGE_BUMP (repo=%s m1n1_pinned=%s owner_marker=%s)\n' "$aura_si" "$m1n1_pinned" "$owner_active"
else
  printf 'workaround[aura_stage12_pin]: STILL_NEEDED (repo=%s m1n1_pinned=%s owner_marker=%s)\n' "${aura_si:-unknown}" "$m1n1_pinned" "$owner_active"
fi

# 5b. omarchy-mac-boot #209 greetd first-boot
first_boot=$(root_path /usr/lib/omarchy/mac-first-boot/omarchy-mac-first-boot)
if [[ -f $first_boot ]] && grep -qF 'enable --force greetd.service' "$first_boot"; then
  printf 'workaround[omarchy_mac_boot_209]: READY_AT_NEXT_EDGE_BUMP (greetd_first_boot=present)\n'
else
  printf 'workaround[omarchy_mac_boot_209]: STILL_NEEDED (greetd_first_boot=absent)\n'
fi

# 5c. aurora-userpages PKGS override
grub_console=$(root_path /usr/lib/omarchy-mac/boot/setup/grub-console.sh)
if [[ ${pkg_si[aurora-userpages]:-} == omarchy/* ]] && [[ -f $grub_console ]] && grep -qF 'user4k=on' "$grub_console"; then
  printf 'workaround[aurora_userpages_pkgs]: READY_AT_NEXT_EDGE_BUMP (repo=%s grub_console_user4k=yes; drop /etc/default/grub.d check)\n' "${pkg_si[aurora-userpages]}"
else
  printf 'workaround[aurora_userpages_pkgs]: STILL_NEEDED (repo=%s)\n' "${pkg_si[aurora-userpages]:-unknown}"
fi

# 5d. kmscon --no-drm
kmscon_sh=$(root_path /usr/share/omarchy/install/provisioning/kmscon.sh)
if [[ -f $kmscon_sh ]] && grep -qF 'appledrmfb' "$kmscon_sh"; then
  printf 'workaround[kmscon_no_drm]: READY_TO_DROP (appledrmfb_handled=yes)\n'
else
  printf 'workaround[kmscon_no_drm]: STILL_NEEDED (appledrmfb_handled=no)\n'
fi

# 5e. 96-speakersafetyd-j616.rules
ss_rules=$(root_path /usr/lib/udev/rules.d/95-speakersafetyd.rules)
j616_rules=$(root_path /etc/udev/rules.d/96-speakersafetyd-j616.rules)
if [[ -f $ss_rules ]] && grep -Eq 'ATTRS\{id\}=="AppleJ616".*SYSTEMD_WANTS' "$ss_rules"; then
  printf 'workaround[speakersafetyd_j616_udev]: READY_TO_DROP (vendor_rule_has_j616=yes)\n'
else
  printf 'workaround[speakersafetyd_j616_udev]: STILL_NEEDED (vendor_rule_has_j616=no etc_rule=%s)\n' "$([[ -f $j616_rules ]] && echo present || echo absent)"
fi

# 5f. select-speaker-volume-unlock (#210)
vendor_unlock=$(root_path /usr/lib/omarchy-mac/select-speaker-volume-unlock)
vendor_ss_dir=$(root_path /usr/lib/systemd/system/speakersafetyd.service.d)
vendor_unlock_owned=no
if [[ -f $vendor_unlock && -d $vendor_ss_dir ]] && grep -qs 'select-speaker-volume-unlock' "$vendor_ss_dir"/*.conf 2>/dev/null; then
  if [[ $root_dir != / ]]; then
    vendor_unlock_owned=yes
  elif command -v pacman >/dev/null 2>&1 && pacman -Qo "$vendor_unlock" >/dev/null 2>&1; then
    vendor_unlock_owned=yes
  fi
fi
if [[ $vendor_unlock_owned == yes ]]; then
  printf 'workaround[speaker_volume_unlock_210]: READY_TO_DROP (package_owned=yes)\n'
else
  printf 'workaround[speaker_volume_unlock_210]: STILL_NEEDED (package_owned=no omarchy_mac_pkgs_210=open)\n'
fi

# 5g. linux-firmware-realtek (OMS-7)
rtl_fw=$(ls "$(root_path /usr/lib/firmware/rtl_nic)"/rtl8153b-2.fw* 2>/dev/null | head -1 || true)
printf 'workaround[linux_firmware_realtek]: STILL_NEEDED (rtl8153b_fw=%s; drop when base Mac image bundles USB dongle firmware)\n' "$([[ -n $rtl_fw ]] && echo present || echo absent)"

# 5h. containerd-user4k.conf (OMS-41)
ctd_etc=$(root_path /etc/systemd/system/containerd.service.d/50-user4k.conf)
ctd_vendor_dir=$(root_path /usr/lib/systemd/system/containerd.service.d)
if [[ -d $ctd_vendor_dir ]] && grep -qs 'userpages 4k' "$ctd_vendor_dir"/*.conf 2>/dev/null; then
  printf 'workaround[containerd_user4k_dropin]: READY_TO_DROP (vendor_dropin=yes)\n'
else
  printf 'workaround[containerd_user4k_dropin]: STILL_NEEDED (vendor_dropin=no etc_dropin=%s)\n' "$([[ -f $ctd_etc ]] && echo present || echo absent)"
fi

# 5i. omarchy-esp-generator (OMS-12, OMS-15)
esp_local=$(root_path /usr/local/lib/systemd/system-generators/omarchy-esp-generator)
esp_vendor=$(root_path /usr/lib/systemd/system-generators/omarchy-esp-generator)
if [[ -x $esp_vendor ]]; then
  printf 'workaround[omarchy_esp_generator]: READY_TO_DROP (vendor_generator=yes)\n'
else
  printf 'workaround[omarchy_esp_generator]: STILL_NEEDED (vendor_generator=no local_generator=%s)\n' "$([[ -x $esp_local ]] && echo present || echo absent)"
fi

if (( issues == 0 )); then
  printf 'result: PASS (0 issues, %d warnings)\n' "$warnings"
  exit 0
else
  printf 'result: FAIL (%d issues, %d warnings)\n' "$issues" "$warnings"
  exit 1
fi
