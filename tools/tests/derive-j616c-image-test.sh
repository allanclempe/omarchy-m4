#!/bin/bash
# Host unit tests for tools/derive-j616c-image (3.1 promotion + kernel/module/DTB
# verification) and tools/j616c-holds-check.sh (OMS-51, JOURNEY 9.118).
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
derive=$repo_root/tools/derive-j616c-image
holds_check=$repo_root/tools/j616c-holds-check.sh

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0

ok() {
  pass=$((pass + 1))
}

bad() {
  printf 'FAIL: %s\n' "$*" >&2
  fail=$((fail + 1))
}

expect_rc() {
  local name=$1 want=$2
  shift 2
  local out rc=0
  out=$("$@" 2>&1) || rc=$?
  if [[ $rc -eq $want ]]; then
    ok
  else
    bad "$name: expected rc=$want, got rc=$rc; output: $out"
  fi
}

expect_match() {
  local name=$1 want_rc=$2 needle=$3
  shift 3
  local out rc=0
  out=$("$@" 2>&1) || rc=$?
  if [[ $rc -eq $want_rc ]] && grep -qF -- "$needle" <<<"$out"; then
    ok
  else
    bad "$name: expected rc=$want_rc and '$needle', got rc=$rc; output: $out"
  fi
}

# --- 1. Syntax & static derivation checks ---
expect_rc "derive bash -n" 0 bash -n "$derive"
expect_rc "holds-check bash -n" 0 bash -n "$holds_check"
expect_match "holds-check --derive-only PASS" 0 "derive_pins: PASS kernel=7.3.0.aurora1-3.1" \
  bash "$holds_check" --derive-only

# Mutate derive copies to verify holds-check catches pin/hold/sha/check regressions.
cp "$derive" "$tmp/derive-23"
sed -i 's/\[linux-aurora\]=7\.3\.0\.aurora1-3\.1/[linux-aurora]=7.3.0.aurora1-2.3/' "$tmp/derive-23"
expect_match "holds-check catches 2.3 kernel pin regression" 1 "kernel_pin_mismatch" \
  bash "$holds_check" --derive "$tmp/derive-23" --derive-only

cp "$derive" "$tmp/derive-no-hold"
sed -i 's/aquamarine //' "$tmp/derive-no-hold"
expect_match "holds-check catches missing IgnorePkg hold" 1 "missing_holds:aquamarine" \
  bash "$holds_check" --derive "$tmp/derive-no-hold" --derive-only

cp "$derive" "$tmp/derive-bad-sha"
sed -i 's/1fe7c524b9c9b7395bf252d4aafc76a08d53d4c8ce79b3ec4109946b408c1afc/not-a-sha/' "$tmp/derive-bad-sha"
expect_match "holds-check catches bad SHA-256" 1 "bad_sha256:" \
  bash "$holds_check" --derive "$tmp/derive-bad-sha" --derive-only

cp "$derive" "$tmp/derive-no-check"
sed -i 's/afk_name_fallback/removed_field/g' "$tmp/derive-no-check"
expect_match "holds-check catches missing OMS-59 check" 1 "missing_kernel_checks:" \
  bash "$holds_check" --derive "$tmp/derive-no-check" --derive-only

# --- 2. Synthetic ELF64 + BTF + vmlinuz + DTB fixtures for --verify-kernel ---
# Helper script builds a minimal valid ELF64 LE aurora.ko and appledrm.ko with
# controllable feature flags so every 3.1 check and every negative case is exercised.
cat >"$tmp/make_fixture.py" <<'PY'
import gzip, os, struct, sys

def build_elf(sections, symbols):
    """Build a minimal ELF64 little-endian relocatable object with given sections and symbols.
    sections: list of (name, sh_type, data, link_name, info_name, entsize)
    symbols: list of (name, sec_name, value, size)
    """
    # Section 0 is SHT_NULL; add .symtab, .strtab, .shstrtab at the end.
    strtab = bytearray(b"\0")
    sym_entries = [b"\0" * 24]  # STN_UNDEF
    sec_names = [""] + [s[0] for s in sections] + [".symtab", ".strtab", ".shstrtab"]
    sec_idx = {n: i for i, n in enumerate(sec_names)}

    for sname, sec_ref, val, sz in symbols:
        name_off = len(strtab)
        strtab.extend(sname.encode() + b"\0")
        shndx = sec_idx[sec_ref] if sec_ref else 0
        sym_entries.append(struct.pack("<IBBHQQ", name_off, 0, 0, shndx, val, sz))

    symtab_bytes = b"".join(sym_entries)
    shstrtab = bytearray(b"\0")
    name_offs = [0]
    for n in sec_names[1:]:
        name_offs.append(len(shstrtab))
        shstrtab.extend(n.encode() + b"\0")

    all_secs = []
    for sname, sh_type, data, link_name, info_name, entsize in sections:
        all_secs.append((sname, sh_type, bytes(data), link_name, info_name, entsize))
    all_secs.append((".symtab", 2, symtab_bytes, ".strtab", "", 24))
    all_secs.append((".strtab", 3, bytes(strtab), "", "", 0))
    all_secs.append((".shstrtab", 3, bytes(shstrtab), "", "", 0))

    # Layout: 64B ELF header, then section payloads aligned to 8B, then section header table.
    out = bytearray(64)
    sh_metas = [(0, 0, 0, 0, 0, 0, 0)]  # SHT_NULL
    for idx, (sname, sh_type, data, link_name, info_name, entsize) in enumerate(all_secs, start=1):
        while len(out) % 8 != 0:
            out.append(0)
        off = len(out)
        out.extend(data)
        link = sec_idx[link_name] if link_name else 0
        info = sec_idx[info_name] if info_name else 0
        sh_metas.append((name_offs[idx], sh_type, off, len(data), link, info, entsize))

    while len(out) % 8 != 0:
        out.append(0)
    shoff = len(out)
    for nm, stype, off, sz, link, info, entsize in sh_metas:
        out.extend(struct.pack("<IIQQQQIIQQ", nm, stype, 0, 0, off, sz, link, info, 8, entsize))

    e_shstrndx = sec_idx[".shstrtab"]
    struct.pack_into(
        "<16sHHIQQQIHHHHHH",
        out,
        0,
        b"\x7fELF\x02\x01\x01" + b"\x00" * 9,
        1, 183, 1, 0, 0, shoff, 0, 64, 0, 0, 64, len(sh_metas), e_shstrndx,
    )
    return bytes(out)

def make_aurora_ko(has_3496=True, has_3767=True, has_3775=True):
    # AArch64 instructions for Rings::drain_report:
    # ldrb w8, [x2, #900] -> 0x39400000 | (900<<10) | (2<<5) | 8
    # mov x22, #0x5fff0000 -> 0xd2abfff6
    # movk x22, #0x1, lsl #32 -> 0xf2c00036
    # ldrb w8, [x2, #901] -> 0x39400000 | (901<<10) | (2<<5) | 8
    # mov w8, #0x5fff0000 -> 0x52abffe8
    ldrb_m5 = 0x39400000 | (900 << 10) | (2 << 5) | 8
    ldrb_v26 = 0x39400000 | (901 << 10) | (2 << 5) | 8
    mov_x = 0xd2abfff6
    movk_1 = 0xf2c00036
    mov_w = 0x52abffe8
    nop = 0xd503201f
    if has_3767:
        insns = [nop, ldrb_m5, mov_x, movk_1, ldrb_v26, mov_w, nop]
    else:
        insns = [nop, ldrb_m5, mov_x, mov_w, movk_1, nop, nop]
    text = b"".join(struct.pack("<I", w) for w in insns)

    ro = bytearray()
    if has_3496:
        ro.extend(b"Apple GFX 26B123 for T6041 (normalized loaded image, 32-core J616C)\0")
    else:
        ro.extend(b"Apple GFX 26B123 for T6041 (normalized loaded image)\0")
    while len(ro) % 8 != 0:
        ro.append(0)
    build_name = b"macOS 27.2 (26B123, iBoot mBoot-20457.41.3)"
    name_off = len(ro)
    ro.extend(build_name + b"\0")
    while len(ro) % 8 != 0:
        ro.append(0)
    var_off = len(ro)
    variant = bytearray(96)
    if has_3775:
        struct.pack_into("<QB", variant, 24, 192000, 1)
    ro.extend(variant)
    build_off = len(ro)
    build_struct = bytearray(64)
    struct.pack_into("<Q", build_struct, 8, len(build_name))
    ro.extend(build_struct)

    # Symbol 1 = .rodata base (for RELA), Symbol 2 = drain_report
    # RELA entries: (r_offset, r_info=(sym_idx<<32)|257, r_addend)
    rela = bytearray()
    rela.extend(struct.pack("<QQq", build_off + 0, (1 << 32) | 257, name_off))
    rela.extend(struct.pack("<QQq", build_off + 32, (1 << 32) | 257, var_off))

    return build_elf(
        [
            (".text", 1, text, "", "", 0),
            (".rodata", 1, ro, "", "", 0),
            (".rela.rodata", 4, rela, ".symtab", ".rodata", 24),
        ],
        [
            ("", ".rodata", 0, 0),
            ("_RNvMs_NtNtCsTESTHASH123_10asahi_core3g177channelNtB4_5Rings12drain_report", ".text", 0, len(text)),
        ],
    )

def make_appledrm_ko(has_s2r=True, has_btf_field=True, t6041_val=1, t6030_val=1):
    # Simulate split BTF with a non-zero vmlinux base_str_len (e.g. 100000).
    base_str_len = 100000
    btf_str = bytearray(b"dummy\0")
    s_rel = len(btf_str)
    btf_str.extend(b"apple_dcp_hw_data\0")
    other_rel = len(btf_str)
    btf_str.extend(b"num_dptx_ports\0")
    f_rel = len(btf_str)
    if has_btf_field:
        btf_str.extend(b"afk_name_fallback\0")
    else:
        btf_str.extend(b"other_field\0")

    # BTF_KIND_STRUCT (kind=4), vlen=2, size=96
    btf_types = bytearray()
    info = (4 << 24) | 2
    btf_types.extend(struct.pack("<III", base_str_len + s_rel, info, 96))
    btf_types.extend(struct.pack("<III", base_str_len + other_rel, 1, 32))
    btf_types.extend(struct.pack("<III", base_str_len + f_rel, 1, 85 * 8))

    btf_hdr = struct.pack("<HBBIIIII", 0xeb9f, 1, 0, 24, 0, len(btf_types), len(btf_types), len(btf_str))
    btf = btf_hdr + btf_types + btf_str

    ro = bytearray()
    if has_s2r:
        ro.extend(b"T6041 S2R: down by the host stop, own suspend skipped\0")
    while len(ro) % 8 != 0:
        ro.append(0)
    t6041_off = len(ro)
    t6041 = bytearray(96)
    t6041[4] = 2
    t6041[85] = t6041_val
    ro.extend(t6041)
    t6030_off = len(ro)
    t6030 = bytearray(96)
    t6030[4] = 1
    t6030[85] = t6030_val
    ro.extend(t6030)

    return build_elf(
        [
            (".rodata", 1, ro, "", "", 0),
            (".BTF", 1, btf, "", "", 0),
        ],
        [
            ("apple_dcp_hw_t6041", ".rodata", t6041_off, 96),
            ("apple_dcp_hw_t6030", ".rodata", t6030_off, 96),
        ],
    )

def write_tree(root, kver="7.3.0-1-3.1-ARCH", opts=None):
    opts = opts or {}
    base = os.path.join(root, "usr/lib/modules", kver)
    for d in [
        "dtbs",
        "build",
        "kernel/drivers/accel/ane",
        "kernel/drivers/media/platform/apple/isp",
        "kernel/drivers/media/platform/apple/ave",
        "kernel/drivers/gpu/drm/asahi",
        "kernel/drivers/gpu/drm/apple",
    ]:
        os.makedirs(os.path.join(base, d), exist_ok=True)

    if opts.get("dtb", True):
        dtb_bytes = b"\xd0\x0d\xfe\xed" + (b"apple,high-power-mode\0" if opts.get("dtb_hpm", True) else b"apple,clpc\0")
        open(os.path.join(base, "dtbs/t6041-j616c.dtb"), "wb").write(dtb_bytes)

    ane = b""
    if opts.get("ane_26b123", True):
        ane += b"26B123\0"
    if opts.get("ane_32core", True):
        ane += b"H16 27.2 26B123 J616C 32-core\0"
    open(os.path.join(base, "kernel/drivers/accel/ane/ane_t6021.ko"), "wb").write(ane)

    isp = b"isp_setfile_snf_radial\0" if opts.get("isp_snf", True) else b"isp_legacy\0"
    open(os.path.join(base, "kernel/drivers/media/platform/apple/isp/apple-isp.ko"), "wb").write(isp)

    ave = b"\x00\xd1\xde\xba\x05\x00" if opts.get("ave_26b123", True) else b"\x00\x00\x00\x00"
    open(os.path.join(base, "kernel/drivers/media/platform/apple/ave/apple-ave.ko"), "wb").write(ave)

    aurora_bytes = make_aurora_ko(
        has_3496=opts.get("gpu_3496", True),
        has_3767=opts.get("gpu_3767", True),
        has_3775=opts.get("gpu_3775", True),
    )
    open(os.path.join(base, "kernel/drivers/gpu/drm/asahi/aurora.ko"), "wb").write(aurora_bytes)

    dcp_bytes = make_appledrm_ko(
        has_s2r=opts.get("dcp_s2r", True),
        has_btf_field=opts.get("dcp_btf", True),
        t6041_val=opts.get("dcp_t6041", 1),
    )
    open(os.path.join(base, "kernel/drivers/gpu/drm/apple/appledrm.ko"), "wb").write(dcp_bytes)

    vml = b"MZ\x00\x00"
    if opts.get("vmlinuz_clpc", True):
        vml += b"devm_platform_profile_register\0apple_clpc_profile_probe\0"
    if opts.get("vmlinuz_gz", False):
        vml = gzip.compress(vml)
    open(os.path.join(base, "vmlinuz"), "wb").write(vml)

    cfg = "CONFIG_APPLE_CLPC=y\n"
    if opts.get("kconfig_pp", True):
        cfg += "CONFIG_ACPI_PLATFORM_PROFILE=y\n"
    open(os.path.join(base, "build/.config"), "w").write(cfg)

    smap = "ffff800080998070 t apple_clpc_profile_probe\n"
    if opts.get("smap_pp", True):
        smap += "ffff80008092240c T devm_platform_profile_register\n"
    open(os.path.join(base, "build/System.map"), "w").write(smap)

mode = sys.argv[1]
dest = sys.argv[2]
opts = {}
for arg in sys.argv[3:]:
    k, v = arg.split("=", 1)
    if v in ("true", "false"):
        opts[k] = (v == "true")
    else:
        opts[k] = int(v)
write_tree(dest, opts=opts)
PY

python3 "$tmp/make_fixture.py" build "$tmp/fx-ok"
expect_match "synthetic 3.1 tree PASS" 0 "CLPC platform profiles" \
  bash "$derive" --verify-kernel "$tmp/fx-ok"

# Test compressed modules (.ko.zst, .ko.xz, .ko.gz) and gzipped vmlinuz.
cp -a "$tmp/fx-ok" "$tmp/fx-compressed"
zstd -q --rm "$tmp/fx-compressed/usr/lib/modules/7.3.0-1-3.1-ARCH/kernel/drivers/gpu/drm/asahi/aurora.ko"
xz "$tmp/fx-compressed/usr/lib/modules/7.3.0-1-3.1-ARCH/kernel/drivers/gpu/drm/apple/appledrm.ko"
gzip "$tmp/fx-compressed/usr/lib/modules/7.3.0-1-3.1-ARCH/kernel/drivers/accel/ane/ane_t6021.ko"
gzip -c "$tmp/fx-compressed/usr/lib/modules/7.3.0-1-3.1-ARCH/vmlinuz" >"$tmp/fx-compressed/vmlinuz.gz"
mv "$tmp/fx-compressed/vmlinuz.gz" "$tmp/fx-compressed/usr/lib/modules/7.3.0-1-3.1-ARCH/vmlinuz"
expect_match "synthetic 3.1 compressed modules + gz vmlinuz PASS" 0 "CLPC platform profiles" \
  bash "$derive" --verify-kernel "$tmp/fx-compressed"

# Every negative case must fail with its concrete diagnostic!
python3 "$tmp/make_fixture.py" build "$tmp/fx-no-dtb" dtb=false
expect_match "missing t6041-j616c.dtb FAIL" 1 "no t6041-j616c.dtb" \
  bash "$derive" --verify-kernel "$tmp/fx-no-dtb"

python3 "$tmp/make_fixture.py" build "$tmp/fx-no-1954" ane_26b123=false ane_32core=false
expect_match "missing #1954 ANE 26B123 FAIL" 1 "aurora-silicon/linux#1954" \
  bash "$derive" --verify-kernel "$tmp/fx-no-1954"

python3 "$tmp/make_fixture.py" build "$tmp/fx-no-2233" isp_snf=false
expect_match "missing #2233 ISP SNF FAIL" 1 "aurora-silicon/linux#2233" \
  bash "$derive" --verify-kernel "$tmp/fx-no-2233"

python3 "$tmp/make_fixture.py" build "$tmp/fx-no-3496" gpu_3496=false
expect_match "missing #3496 32-core GPU image FAIL" 1 "aurora-silicon/linux#3496" \
  bash "$derive" --verify-kernel "$tmp/fx-no-3496"

python3 "$tmp/make_fixture.py" build "$tmp/fx-no-3596" ave_26b123=false
expect_match "missing #3596 AVE 27.2 CRC FAIL" 1 "aurora-silicon/linux#3596" \
  bash "$derive" --verify-kernel "$tmp/fx-no-3596"

python3 "$tmp/make_fixture.py" build "$tmp/fx-no-3690" ane_32core=false
expect_match "missing #3690 32-core ANE preload FAIL" 1 "aurora-silicon/linux#3690" \
  bash "$derive" --verify-kernel "$tmp/fx-no-3690"

python3 "$tmp/make_fixture.py" build "$tmp/fx-no-3687" dcp_s2r=false
expect_match "missing #3687 DCP S2R FAIL" 1 "aurora-silicon/linux#3687" \
  bash "$derive" --verify-kernel "$tmp/fx-no-3687"

python3 "$tmp/make_fixture.py" build "$tmp/fx-no-3767" gpu_3767=false
expect_match "missing OMS-50 #3767 tag-32 FAIL" 1 "missing #3767 self.v26b123" \
  bash "$derive" --verify-kernel "$tmp/fx-no-3767"

python3 "$tmp/make_fixture.py" build "$tmp/fx-no-3775" gpu_3775=false
expect_match "missing OMS-50 #3775 PSTATE_8MS FAIL" 1 "aurora-silicon/linux#3775" \
  bash "$derive" --verify-kernel "$tmp/fx-no-3775"

python3 "$tmp/make_fixture.py" build "$tmp/fx-no-vml-clpc" vmlinuz_clpc=false
expect_match "missing OMS-58 vmlinuz CLPC FAIL" 1 "vmlinuz lacks CLPC platform-profile" \
  bash "$derive" --verify-kernel "$tmp/fx-no-vml-clpc"

python3 "$tmp/make_fixture.py" build "$tmp/fx-no-kcfg-pp" kconfig_pp=false
expect_match "missing OMS-58 .config PLATFORM_PROFILE FAIL" 1 "CONFIG_ACPI_PLATFORM_PROFILE=y" \
  bash "$derive" --verify-kernel "$tmp/fx-no-kcfg-pp"

python3 "$tmp/make_fixture.py" build "$tmp/fx-no-smap-pp" smap_pp=false
expect_match "missing OMS-58 System.map symbol FAIL" 1 "System.map lacks devm_platform_profile_register" \
  bash "$derive" --verify-kernel "$tmp/fx-no-smap-pp"

python3 "$tmp/make_fixture.py" build "$tmp/fx-no-dtb-hpm" dtb_hpm=false
expect_match "missing OMS-58 DTB apple,high-power-mode FAIL" 1 "apple,high-power-mode" \
  bash "$derive" --verify-kernel "$tmp/fx-no-dtb-hpm"

python3 "$tmp/make_fixture.py" build "$tmp/fx-no-dcp-btf" dcp_btf=false
expect_match "missing OMS-59 .BTF afk_name_fallback FAIL" 1 "lacks apple_dcp_hw_data.afk_name_fallback" \
  bash "$derive" --verify-kernel "$tmp/fx-no-dcp-btf"

python3 "$tmp/make_fixture.py" build "$tmp/fx-t6030-only" dcp_t6041=0
expect_match "OMS-59 rejects T6030-only #3815 (t6041=0) FAIL" 1 "apple_dcp_hw_t6041.afk_name_fallback is 0" \
  bash "$derive" --verify-kernel "$tmp/fx-t6030-only"

# --- 3. Real staged 3.1 package verification (gated to host with staged packages) ---
k31_pkg=/home/clempe/build/oms57/k-audit/linux-aurora-7.3.0.aurora1-3.1-aarch64.pkg.tar.xz
h31_pkg=/home/clempe/build/oms57/k-audit/linux-aurora-headers-7.3.0.aurora1-3.1-aarch64.pkg.tar.xz
if [[ -f $k31_pkg && -f $h31_pkg ]]; then
  expect_match "real staged 3.1 pkgs SHA-256 PASS" 0 "staged_pkgs: PASS checked=2" \
    bash "$holds_check" --derive-only --pkgs-dir /home/clempe/build/oms57/k-audit

  mkdir -p "$tmp/real31"
  bsdtar -xf "$k31_pkg" -C "$tmp/real31" \
    usr/lib/modules/7.3.0-1-3.1-ARCH/vmlinuz \
    usr/lib/modules/7.3.0-1-3.1-ARCH/dtbs/t6041-j616c.dtb \
    usr/lib/modules/7.3.0-1-3.1-ARCH/kernel/drivers/accel/ane/ane_t6021.ko \
    usr/lib/modules/7.3.0-1-3.1-ARCH/kernel/drivers/media/platform/apple/isp/apple-isp.ko \
    usr/lib/modules/7.3.0-1-3.1-ARCH/kernel/drivers/media/platform/apple/ave/apple-ave.ko \
    usr/lib/modules/7.3.0-1-3.1-ARCH/kernel/drivers/gpu/drm/asahi/aurora.ko \
    usr/lib/modules/7.3.0-1-3.1-ARCH/kernel/drivers/gpu/drm/apple/appledrm.ko
  bsdtar -xf "$h31_pkg" -C "$tmp/real31" \
    usr/lib/modules/7.3.0-1-3.1-ARCH/build/.config \
    usr/lib/modules/7.3.0-1-3.1-ARCH/build/System.map

  expect_match "real 3.1 unpacked package PASS" 0 "kernel 7.3.0-1-3.1-ARCH" \
    bash "$derive" --verify-kernel "$tmp/real31"

  # Discriminate against live 2.3 kernel tree when installed on this host.
  if [[ -d /usr/lib/modules/7.3.0-1-2.3-ARCH ]]; then
    expect_match "real 2.3 live tree fails OMS-50" 1 "missing #3767 self.v26b123" \
      bash "$derive" --verify-kernel / 7.3.0-1-2.3-ARCH

    cp -a "$tmp/real31" "$tmp/real31-23vml"
    cp /usr/lib/modules/7.3.0-1-2.3-ARCH/vmlinuz "$tmp/real31-23vml/usr/lib/modules/7.3.0-1-3.1-ARCH/vmlinuz"
    expect_match "real 3.1 with 2.3 vmlinuz fails OMS-58" 1 "vmlinuz lacks CLPC platform-profile" \
      bash "$derive" --verify-kernel "$tmp/real31-23vml"

    cp -a "$tmp/real31" "$tmp/real31-23cfg"
    cp /usr/lib/modules/7.3.0-1-2.3-ARCH/build/.config "$tmp/real31-23cfg/usr/lib/modules/7.3.0-1-3.1-ARCH/build/.config"
    expect_match "real 3.1 with 2.3 .config fails OMS-58" 1 "CONFIG_ACPI_PLATFORM_PROFILE=y" \
      bash "$derive" --verify-kernel "$tmp/real31-23cfg"

    cp -a "$tmp/real31" "$tmp/real31-23smap"
    cp /usr/lib/modules/7.3.0-1-2.3-ARCH/build/System.map "$tmp/real31-23smap/usr/lib/modules/7.3.0-1-3.1-ARCH/build/System.map"
    expect_match "real 3.1 with 2.3 System.map fails OMS-58" 1 "System.map lacks devm_platform_profile_register" \
      bash "$derive" --verify-kernel "$tmp/real31-23smap"

    cp -a "$tmp/real31" "$tmp/real31-23dcp"
    cp /usr/lib/modules/7.3.0-1-2.3-ARCH/kernel/drivers/gpu/drm/apple/appledrm.ko \
      "$tmp/real31-23dcp/usr/lib/modules/7.3.0-1-3.1-ARCH/kernel/drivers/gpu/drm/apple/appledrm.ko"
    expect_match "real 3.1 with 2.3 appledrm.ko fails OMS-59" 1 "lacks apple_dcp_hw_data.afk_name_fallback" \
      bash "$derive" --verify-kernel "$tmp/real31-23dcp"
  fi
fi

expect_rc "--verify-kernel missing root exits 1" 1 bash "$derive" --verify-kernel "$tmp/no-such-root"
expect_rc "--verify-kernel bad arg count exits 1" 1 bash "$derive" --verify-kernel

# --- 4. Unit tests for tools/j616c-holds-check.sh (mock root + pacman.conf + -Q/-Si) ---
mkdir -p "$tmp/mockroot/etc/default" \
  "$tmp/mockroot/etc/omarchy-mac-boot" \
  "$tmp/mockroot/etc/udev/rules.d" \
  "$tmp/mockroot/etc/systemd/system/containerd.service.d" \
  "$tmp/mockroot/usr/lib/omarchy/mac-first-boot" \
  "$tmp/mockroot/usr/lib/omarchy-mac/boot/setup" \
  "$tmp/mockroot/usr/share/omarchy/install/provisioning" \
  "$tmp/mockroot/usr/lib/udev/rules.d" \
  "$tmp/mockroot/usr/lib/firmware/rtl_nic" \
  "$tmp/mockroot/usr/local/lib/systemd/system-generators"

cat >"$tmp/mockroot/etc/pacman.conf" <<'EOF'
# private comment SECRET_TOKEN_NEVER_PRINT
[options]
IgnorePkg = linux-aurora linux-aurora-headers aquamarine hyprland hyprpm omarchy-hyprland-titlebars
[omarchy]
Server = https://private-mirror.invalid/SECRET_URL_NEVER_PRINT/$arch
EOF
printf 'export LC_ALL=C\n#M1N1=/usr/local/lib/aura/m1n1-5a244b5bcbaf.bin\n' >"$tmp/mockroot/etc/default/update-m1n1"
printf 'systemctl enable --force greetd.service\n' >"$tmp/mockroot/usr/lib/omarchy/mac-first-boot/omarchy-mac-first-boot"
printf 'wanted_cmdline="user4k=on"\n' >"$tmp/mockroot/usr/lib/omarchy-mac/boot/setup/grub-console.sh"
printf 'if [[ $fb_name == "msmdrmfb" ]]; then drm_args=(--no-drm); fi\n' >"$tmp/mockroot/usr/share/omarchy/install/provisioning/kmscon.sh"
printf 'KERNEL=="pcmC*D2c", ATTRS{id}=="AppleJ615", TAG+="systemd", ENV{SYSTEMD_WANTS}="speakersafetyd.service"\n' >"$tmp/mockroot/usr/lib/udev/rules.d/95-speakersafetyd.rules"
printf 'KERNEL=="pcmC*D2c", ATTRS{id}=="AppleJ616", TAG+="systemd", ENV{SYSTEMD_WANTS}="speakersafetyd.service"\n' >"$tmp/mockroot/etc/udev/rules.d/96-speakersafetyd-j616.rules"
printf '[Service]\nExecStart=/usr/bin/userpages 4k /usr/bin/containerd\n' >"$tmp/mockroot/etc/systemd/system/containerd.service.d/50-user4k.conf"
printf '#!/bin/bash\nexit 0\n' >"$tmp/mockroot/usr/local/lib/systemd/system-generators/omarchy-esp-generator"
chmod +x "$tmp/mockroot/usr/local/lib/systemd/system-generators/omarchy-esp-generator"
: >"$tmp/mockroot/usr/lib/firmware/rtl_nic/rtl8153b-2.fw"

cat >"$tmp/mock-q.txt" <<'EOF'
linux-aurora 7.3.0.aurora1-2.3
linux-aurora-headers 7.3.0.aurora1-2.3
aquamarine 0.16.0-1.4
hyprland 0.57.2-11.2
omarchy-hyprland-titlebars 0.5.0-1
qemu-user-static 1:11.1.3-1
qemu-user-static-binfmt 1:11.1.3-1
aurora-userpages 7.3.0.aurora4-1
aura 1.0.0b17.r20261202-2
omarchy-mac-boot 20261129-3
omarchy-mac 0.2.12-1
speakersafetyd 3.0.0-1
libva-v4l2_request-avd 1.3.r11.r169.gc653eaa-2
mesa-aurora 1:26.3.0_devel.20261201.234660.a47a8a6766b-1
vulkan-aurora 1:26.3.0_devel.20261201.234660.a47a8a6766b-1
linux-firmware-realtek 20261124-1
aurora-touchid-rearm 20261128-1
EOF

cat >"$tmp/mock-si.txt" <<'EOF'
linux-aurora omarchy/7.3.0.aurora4-1
linux-aurora-headers omarchy/7.3.0.aurora4-1
aquamarine omarchy/0.16.0-1.3
hyprland omarchy/0.57.2-12
hyprpm omarchy/0.57.2-12
omarchy-hyprland-titlebars omarchy/0.7.2-3
qemu-user-static omarchy/1:11.1.3-1
qemu-user-static-binfmt omarchy/1:11.1.3-1
aurora-userpages omarchy/7.3.0.aurora4-1
aura omarchy/1.0.0b17.r20261202-2
omarchy-mac-boot omarchy/20261129-3
omarchy-mac omarchy/0.2.12-1
speakersafetyd omarchy/3.0.0-1
libva-v4l2_request-avd omarchy/1.3.r11.r169.gc653eaa-2
mesa-aurora omarchy/1:26.3.0_devel.20261201.234660.a47a8a6766b-1
vulkan-aurora omarchy/1:26.3.0_devel.20261201.234660.a47a8a6766b-1
linux-firmware-realtek core/20261124-1
aurora-touchid-rearm omarchy/20261128-1
EOF

mock_out=$(bash "$holds_check" --root "$tmp/mockroot" --pacman-q-file "$tmp/mock-q.txt" --pacman-si-file "$tmp/mock-si.txt" 2>&1)
for needle in \
  "live_ignorepkg: PASS (source=fallback count=6" \
  "qemu_pkgrel_note: WARN" \
  "workaround[aura_stage12_pin]: READY_AT_NEXT_EDGE_BUMP" \
  "workaround[omarchy_mac_boot_209]: READY_AT_NEXT_EDGE_BUMP" \
  "workaround[aurora_userpages_pkgs]: READY_AT_NEXT_EDGE_BUMP" \
  "workaround[kmscon_no_drm]: STILL_NEEDED" \
  "workaround[speakersafetyd_j616_udev]: STILL_NEEDED" \
  "workaround[speaker_volume_unlock_210]: STILL_NEEDED" \
  "workaround[containerd_user4k_dropin]: STILL_NEEDED" \
  "workaround[omarchy_esp_generator]: STILL_NEEDED" \
  "result: PASS (0 issues, 1 warnings)"; do
  if grep -qF -- "$needle" <<<"$mock_out"; then
    ok
  else
    bad "mock holds-check missing '$needle'"
  fi
done

# Privacy check: Server URL and comment tokens must never leak.
if grep -Eq 'SECRET_TOKEN_NEVER_PRINT|SECRET_URL_NEVER_PRINT|private-mirror\.invalid' <<<"$mock_out"; then
  bad "holds-check leaked pacman.conf Server URL or comment"
else
  ok
fi

# Missing required hold in live pacman.conf -> FAIL.
cp "$tmp/mockroot/etc/pacman.conf" "$tmp/pconf-missing"
sed -i 's/hyprland //' "$tmp/pconf-missing"
expect_match "missing live hold FAIL" 1 "missing=hyprland" \
  bash "$holds_check" --root "$tmp/mockroot" --pacman-conf "$tmp/pconf-missing" \
    --pacman-q-file "$tmp/mock-q.txt" --pacman-si-file "$tmp/mock-si.txt"

# Extra hold in live pacman.conf -> WARN by default, FAIL with --strict-live.
cp "$tmp/mockroot/etc/pacman.conf" "$tmp/pconf-extra"
sed -i 's/IgnorePkg = /IgnorePkg = extra-pkg /' "$tmp/pconf-extra"
expect_match "extra live hold WARN by default" 0 "extra=extra-pkg" \
  bash "$holds_check" --root "$tmp/mockroot" --pacman-conf "$tmp/pconf-extra" \
    --pacman-q-file "$tmp/mock-q.txt" --pacman-si-file "$tmp/mock-si.txt"
expect_match "extra live hold FAIL under --strict-live" 1 "extra=extra-pkg" \
  bash "$holds_check" --root "$tmp/mockroot" --pacman-conf "$tmp/pconf-extra" \
    --pacman-q-file "$tmp/mock-q.txt" --pacman-si-file "$tmp/mock-si.txt" --strict-live

# Workaround readiness transitions when upstream ships fixes.
cp -a "$tmp/mockroot" "$tmp/mockroot-ready"
printf 'if [[ $fb_name == "appledrmfb" ]]; then drm_args=(--no-drm); fi\n' >"$tmp/mockroot-ready/usr/share/omarchy/install/provisioning/kmscon.sh"
printf 'KERNEL=="pcmC*D2c", ATTRS{id}=="AppleJ616", TAG+="systemd", ENV{SYSTEMD_WANTS}="speakersafetyd.service"\n' >>"$tmp/mockroot-ready/usr/lib/udev/rules.d/95-speakersafetyd.rules"
mkdir -p "$tmp/mockroot-ready/usr/lib/omarchy-mac" "$tmp/mockroot-ready/usr/lib/systemd/system/speakersafetyd.service.d" \
  "$tmp/mockroot-ready/usr/lib/systemd/system/containerd.service.d" "$tmp/mockroot-ready/usr/lib/systemd/system-generators"
printf '#!/bin/bash\n' >"$tmp/mockroot-ready/usr/lib/omarchy-mac/select-speaker-volume-unlock"
printf 'ExecStartPre=-+/usr/lib/omarchy-mac/select-speaker-volume-unlock\n' >"$tmp/mockroot-ready/usr/lib/systemd/system/speakersafetyd.service.d/60-omarchy-mac-volume-unlock.conf"
printf '[Service]\nExecStart=/usr/bin/userpages 4k /usr/bin/containerd\n' >"$tmp/mockroot-ready/usr/lib/systemd/system/containerd.service.d/50-user4k.conf"
printf '#!/bin/bash\n' >"$tmp/mockroot-ready/usr/lib/systemd/system-generators/omarchy-esp-generator"
chmod +x "$tmp/mockroot-ready/usr/lib/systemd/system-generators/omarchy-esp-generator"

ready_out=$(bash "$holds_check" --root "$tmp/mockroot-ready" --pacman-q-file "$tmp/mock-q.txt" --pacman-si-file "$tmp/mock-si.txt" 2>&1)
for needle in \
  "workaround[kmscon_no_drm]: READY_TO_DROP" \
  "workaround[speakersafetyd_j616_udev]: READY_TO_DROP" \
  "workaround[speaker_volume_unlock_210]: READY_TO_DROP" \
  "workaround[containerd_user4k_dropin]: READY_TO_DROP" \
  "workaround[omarchy_esp_generator]: READY_TO_DROP"; do
  if grep -qF -- "$needle" <<<"$ready_out"; then
    ok
  else
    bad "ready-root holds-check missing '$needle'"
  fi
done

# Staged --pkgs-dir mismatch -> FAIL.
mkdir -p "$tmp/badpkgs"
printf 'corrupt\n' >"$tmp/badpkgs/linux-aurora-7.3.0.aurora1-3.1-aarch64.pkg.tar.xz"
printf 'corrupt\n' >"$tmp/badpkgs/linux-aurora-headers-7.3.0.aurora1-3.1-aarch64.pkg.tar.xz"
expect_match "staged --pkgs-dir SHA mismatch FAIL" 1 "sha_mismatch:linux-aurora-7.3.0.aurora1-3.1-aarch64.pkg.tar.xz" \
  bash "$holds_check" --derive-only --pkgs-dir "$tmp/badpkgs"

# Usage / missing explicit path error exits 2.
expect_rc "unknown option exits 2" 2 bash "$holds_check" --no-such-flag
expect_rc "missing explicit --derive exits 2" 2 bash "$holds_check" --derive "$tmp/nonexistent"
expect_rc "missing explicit --pkgs-dir exits 2" 2 bash "$holds_check" --pkgs-dir "$tmp/nonexistent"

printf 'derive-j616c-image-test: %d passed, %d failed\n' "$pass" "$fail"
(( fail == 0 ))
