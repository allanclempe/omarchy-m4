#!/bin/bash
# Host unit tests for tools/nvme-scheduler-check.sh,
# tools/image/60-omarchy-io-scheduler.rules, and
# patches/omarchy-nvme-scheduler-shared-tagset.patch (OMS-60).
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/../.." && pwd)
CHECK="$REPO_ROOT/tools/nvme-scheduler-check.sh"
PATCH="$REPO_ROOT/patches/omarchy-nvme-scheduler-shared-tagset.patch"
IMAGE_RULE="$REPO_ROOT/tools/image/60-omarchy-io-scheduler.rules"
DERIVE="$REPO_ROOT/tools/derive-j616c-image"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0

run_case() {
  local name=$1 want_rc=$2
  shift 2
  local out err rc
  out="$TMP/stdout"
  err="$TMP/stderr"
  set +e
  "$@" >"$out" 2>"$err"
  rc=$?
  set -e
  if [[ $rc -ne $want_rc ]]; then
    echo "FAIL [$name]: expected rc=$want_rc, got rc=$rc" >&2
    echo "  stdout: $(cat "$out")" >&2
    echo "  stderr: $(cat "$err")" >&2
    fail=$((fail + 1))
    return 1
  fi
  pass=$((pass + 1))
}

assert_contains() {
  local name=$1 file=$2 needle=$3
  if ! grep -Fq -- "$needle" "$file"; then
    echo "FAIL [$name]: expected '$needle' in $file" >&2
    echo "  actual: $(cat "$file")" >&2
    fail=$((fail + 1))
    return 1
  fi
  pass=$((pass + 1))
}

assert_not_contains() {
  local name=$1 file=$2 needle=$3
  if grep -Fq -- "$needle" "$file"; then
    echo "FAIL [$name]: did not expect '$needle' in $file" >&2
    echo "  actual: $(cat "$file")" >&2
    fail=$((fail + 1))
    return 1
  fi
  pass=$((pass + 1))
}

# Fixture builders
write_pristine_upstream_rule() {
  local dst=$1
  mkdir -p "$(dirname "$dst")"
  cat >"$dst" <<'EOF'
# Kyber keeps reads in their own queue and throttles the depth it submits to
# hold a 2ms read latency target, so interactive reads keep flowing while a
# large build, copy, or package upgrade floods the disk with writes. The
# kernel's own pick (none or mq-deadline, depending on the device) does not
# regulate latency once the queue fills. Whole disks only: partitions have no
# scheduler of their own, and zram is memory with nothing to schedule. Zoned
# btrfs disks are moved back to mq-deadline by 64-btrfs-zoned.rules.
ACTION=="add|change", SUBSYSTEM=="block", ENV{DEVTYPE}=="disk", KERNEL=="nvme*|sd*|mmcblk*|vd*", ATTR{queue/scheduler}="kyber"
EOF
}

make_nvme_disk() {
  local sys_root=$1 name=$2 nsid=$3 sectors=$4 active_sched=$5 nr_req=$6 async_d=$7 driver=$8 transport=$9 zoned=${10:-none}
  local d="$sys_root/$name"
  local drv_target="$TMP/drivers/$driver"
  mkdir -p "$drv_target" "$d/queue" "$d/device/device"
  ln -sfn "$drv_target" "$d/device/device/driver"
  printf '%s\n' "$nsid" >"$d/nsid"
  printf '%s\n' "$sectors" >"$d/size"
  printf '%s\n' "$nr_req" >"$d/queue/nr_requests"
  printf '%s\n' "$async_d" >"$d/queue/async_depth"
  printf '0\n' >"$d/queue/rotational"
  printf '2000\n' >"$d/queue/wbt_lat_usec"
  printf '%s\n' "$zoned" >"$d/queue/zoned"
  printf '%s\n' "$transport" >"$d/device/transport"

  local s line=""
  for s in none mq-deadline kyber bfq; do
    if [[ $s == "$active_sched" ]]; then
      line+="[$s] "
    else
      line+="$s "
    fi
  done
  printf '%s\n' "$line" >"$d/queue/scheduler"

  # Decoy identifying sysfs attributes that must NEVER be read or leaked
  printf 'SECRET_NVME_SERIAL_99999\n' >"$d/device/serial"
  printf 'nvme.106b-SECRET_WWID_88888-00000001\n' >"$d/wwid"
  printf 'de ad be ef 00 11 22 33\n' >"$d/eui"
  printf '00112233-4455-6677-8899-aabbccddeeff\n' >"$d/nguid"
  printf '11223344-5566-7788-99aa-bbccddeeff00\n' >"$d/uuid"
  printf 'nqn.2026-12.example:SECRET_NQN_77777\n' >"$d/device/subsysnqn"
  printf 'DEVNAME=%s\nID_SERIAL=SECRET_UEVENT_66666\n' "$name" >"$d/uevent"
}

make_apple_trio() {
  local sys_root=$1 s1=$2 s2=$3 s3=$4
  rm -rf "$sys_root"
  mkdir -p "$sys_root"
  local nr1=63 ad1=63 nr2=63 ad2=63 nr3=63 ad3=63
  [[ $s1 == "kyber" ]] && { nr1=126; ad1=94; }
  [[ $s2 == "kyber" ]] && { nr2=126; ad2=94; }
  [[ $s3 == "kyber" ]] && { nr3=126; ad3=94; }
  make_nvme_disk "$sys_root" nvme0n1 1 1954210120 "$s1" "$nr1" "$ad1" nvme-apple apple-nvme
  make_nvme_disk "$sys_root" nvme0n2 2 6144 "$s2" "$nr2" "$ad2" nvme-apple apple-nvme
  make_nvme_disk "$sys_root" nvme0n3 3 262144 "$s3" "$nr3" "$ad3" nvme-apple apple-nvme
}

# 1. Patch format, git apply, byte-for-byte sync with tools/image/, and udevadm verify
run_case "patch uses standard a/ and b/ prefixes" 0 \
  grep -Eq '^diff --git a/etc/udev/rules\.d/60-omarchy-io-scheduler\.rules b/etc/udev/rules\.d/60-omarchy-io-scheduler\.rules$' "$PATCH"

run_case "patch has no mnemonic i/w prefixes" 1 \
  grep -Eq '^diff --git [iw]/' "$PATCH"

PATCH_WORK="$TMP/omarchy-patch-work"
mkdir -p "$PATCH_WORK"
write_pristine_upstream_rule "$PATCH_WORK/etc/udev/rules.d/60-omarchy-io-scheduler.rules"
cp "$PATCH_WORK/etc/udev/rules.d/60-omarchy-io-scheduler.rules" "$TMP/pristine-60.rules"

run_case "patch git apply --check on pristine upstream rule" 0 \
  bash -c 'cd "$1" && git apply --check "$2"' _ "$PATCH_WORK" "$PATCH"

run_case "patch git apply on pristine upstream rule" 0 \
  bash -c 'cd "$1" && git apply "$2"' _ "$PATCH_WORK" "$PATCH"

PATCHED_RULE="$PATCH_WORK/etc/udev/rules.d/60-omarchy-io-scheduler.rules"
run_case "patched upstream rule matches tools/image/60-omarchy-io-scheduler.rules byte-for-byte" 0 \
  cmp -s "$PATCHED_RULE" "$IMAGE_RULE"

if command -v udevadm >/dev/null 2>&1; then
  run_case "udevadm verify passes on patched upstream rule" 0 \
    udevadm verify "$PATCHED_RULE"
  run_case "udevadm verify passes on tools/image/60-omarchy-io-scheduler.rules" 0 \
    udevadm verify "$IMAGE_RULE"
fi

if [[ -r /etc/udev/rules.d/60-omarchy-io-scheduler.rules ]] &&
   ! grep -Fq 'DRIVERS=="nvme-apple"' /etc/udev/rules.d/60-omarchy-io-scheduler.rules; then
  LIVE_PATCH_WORK="$TMP/live-rule-work"
  mkdir -p "$LIVE_PATCH_WORK/etc/udev/rules.d"
  cp /etc/udev/rules.d/60-omarchy-io-scheduler.rules "$LIVE_PATCH_WORK/etc/udev/rules.d/60-omarchy-io-scheduler.rules"
  run_case "patch git apply --check on copy of installed 60-omarchy-io-scheduler.rules" 0 \
    bash -c 'cd "$1" && git apply --check "$2"' _ "$LIVE_PATCH_WORK" "$PATCH"
fi

# 2. Udev rule parser/evaluator verifying red-before-patch and green-after-patch behavior
cat >"$TMP/eval_udev.py" <<'PY'
import fnmatch
import re
import sys

def split_tokens(line):
    tokens = []
    cur = []
    in_quote = False
    for ch in line:
        if ch == '"':
            in_quote = not in_quote
            cur.append(ch)
        elif ch == ',' and not in_quote:
            tok = ''.join(cur).strip()
            if tok:
                tokens.append(tok)
            cur = []
        else:
            cur.append(ch)
    tok = ''.join(cur).strip()
    if tok:
        tokens.append(tok)
    return tokens

def udev_match(pattern, value):
    # udev supports | alternation of glob patterns
    return any(fnmatch.fnmatchcase(value, part) for part in pattern.split('|'))

def eval_rules(rule_path, dev):
    with open(rule_path, 'r', encoding='utf-8') as f:
        lines = [ln.strip() for ln in f]
    label_pos = {}
    for idx, ln in enumerate(lines):
        if not ln or ln.startswith('#'):
            continue
        for tok in split_tokens(ln):
            m = re.fullmatch(r'LABEL="([^"]+)"', tok)
            if m:
                label_pos[m.group(1)] = idx

    writes = []
    runs = []
    i = 0
    while i < len(lines):
        ln = lines[i]
        i += 1
        if not ln or ln.startswith('#'):
            continue
        toks = split_tokens(ln)
        matches = []
        parent_matches = []
        actions = []
        for tok in toks:
            m = re.fullmatch(r'([A-Z]+(?:\{[^}]+\})?)(==|!=|\+=|:=|=)"([^"]*)"', tok)
            if not m:
                raise SystemExit(f"Unparsed udev token: {tok}")
            key, op, val = m.groups()
            if op in ('==', '!='):
                if key in ('SUBSYSTEMS', 'DRIVERS', 'KERNELS') or key.startswith('ATTRS{'):
                    parent_matches.append((key, op, val))
                else:
                    matches.append((key, op, val))
            else:
                actions.append((key, op, val))

        ok = True
        for key, op, val in matches:
            present = True
            if key == 'ACTION':
                actual = dev['action']
            elif key == 'SUBSYSTEM':
                actual = dev['subsystem']
            elif key == 'KERNEL':
                actual = dev['kernel']
            elif key.startswith('ENV{'):
                ek = key[4:-1]
                actual = dev.get('env', {}).get(ek, '')
            elif key.startswith('ATTR{'):
                ak = key[5:-1]
                attrs = dev.get('attrs', {})
                if ak not in attrs:
                    present = False
                    actual = ''
                else:
                    actual = attrs[ak]
            else:
                raise SystemExit(f"Unsupported match key: {key}")
            if not present:
                ok = False
                break
            hit = udev_match(val, actual)
            if (op == '==' and not hit) or (op == '!=' and hit):
                ok = False
                break

        if ok and parent_matches:
            # All parent keys in one rule must match on ONE single parent device
            # (or the event device itself, per udev(7)).
            chain = [dev] + dev.get('parents', [])
            parent_ok = False
            for node in chain:
                node_ok = True
                for key, op, val in parent_matches:
                    if key == 'SUBSYSTEMS':
                        actual = node.get('subsystem', '')
                    elif key == 'DRIVERS':
                        actual = node.get('driver', '')
                    elif key == 'KERNELS':
                        actual = node.get('kernel', '')
                    elif key.startswith('ATTRS{'):
                        ak = key[6:-1]
                        actual = node.get('attrs', {}).get(ak, '')
                    else:
                        raise SystemExit(f"Unsupported parent key: {key}")
                    hit = udev_match(val, actual)
                    if (op == '==' and not hit) or (op == '!=' and hit):
                        node_ok = False
                        break
                if node_ok:
                    parent_ok = True
                    break
            if not parent_ok:
                ok = False

        if not ok:
            continue

        for key, op, val in actions:
            if key == 'GOTO':
                if val not in label_pos:
                    raise SystemExit(f"Missing GOTO label: {val}")
                i = label_pos[val] + 1
                break
            elif key == 'LABEL':
                continue
            elif key.startswith('ATTR{'):
                writes.append((key[5:-1], val))
            elif key.startswith('RUN'):
                runs.append(val)
    return writes, runs

pristine, patched = sys.argv[1], sys.argv[2]

apple_parents = [
    {'subsystem': 'nvme', 'driver': '', 'kernel': 'nvme0', 'attrs': {'transport': 'apple-nvme'}},
    {'subsystem': 'platform', 'driver': 'nvme-apple', 'kernel': '44dcc0000.nvme', 'attrs': {}},
]
pcie_parents = [
    {'subsystem': 'nvme', 'driver': '', 'kernel': 'nvme1', 'attrs': {'transport': 'pcie'}},
    {'subsystem': 'pci', 'driver': 'nvme', 'kernel': '0000:01:00.0', 'attrs': {}},
]
sata_parents = [
    {'subsystem': 'scsi', 'driver': 'sd', 'kernel': '0:0:0:0', 'attrs': {}},
    {'subsystem': 'pci', 'driver': 'ahci', 'kernel': '0000:00:17.0', 'attrs': {}},
]
mmc_parents = [
    {'subsystem': 'mmc', 'driver': 'mmcblk', 'kernel': 'mmc0:0001', 'attrs': {}},
]
virtio_parents = [
    {'subsystem': 'virtio', 'driver': 'virtio_blk', 'kernel': 'virtio0', 'attrs': {}},
]

def mkdev(kernel, nsid=None, devtype='disk', action='add', subsystem='block', parents=None):
    attrs = {}
    if nsid is not None:
        attrs['nsid'] = str(nsid)
    return {
        'action': action,
        'subsystem': subsystem,
        'kernel': kernel,
        'env': {'DEVTYPE': devtype},
        'attrs': attrs,
        'parents': parents or [],
    }

# Red check: pristine rule writes kyber to ALL 3 Apple namespaces (causing -EBUSY race!)
for name, nsid in [('nvme0n1', 1), ('nvme0n2', 2), ('nvme0n3', 3)]:
    w, r = eval_rules(pristine, mkdev(name, nsid=nsid, parents=apple_parents))
    assert w == [('queue/scheduler', 'kyber')], f"pristine {name}: expected kyber write, got {w}"

# Green check: patched rule writes kyber ONLY to Apple nsid=1, skips nsid=2 and nsid=3
w, r = eval_rules(patched, mkdev('nvme0n1', nsid=1, action='add', parents=apple_parents))
assert w == [('queue/scheduler', 'kyber')] and r == [], f"patched nvme0n1 add: {w} {r}"
w, r = eval_rules(patched, mkdev('nvme0n1', nsid=1, action='change', parents=apple_parents))
assert w == [('queue/scheduler', 'kyber')] and r == [], f"patched nvme0n1 change: {w} {r}"
for name, nsid in [('nvme0n2', 2), ('nvme0n3', 3)]:
    for act in ('add', 'change'):
        w, r = eval_rules(patched, mkdev(name, nsid=nsid, action=act, parents=apple_parents))
        assert w == [] and r == [], f"patched {name} {act}: expected skip, got {w} {r}"

# Partitions, remove events, and non-disk virtual devices skipped
for d in [
    mkdev('nvme0n1p4', nsid=None, devtype='partition', parents=apple_parents),
    mkdev('nvme0n1', nsid=1, action='remove', parents=apple_parents),
    mkdev('zram0', devtype='disk'),
    mkdev('loop0', devtype='disk'),
    mkdev('dm-0', devtype='disk'),
]:
    w, r = eval_rules(patched, d)
    assert w == [] and r == [], f"expected skip for {d['kernel']} {d['action']}: {w} {r}"

# Non-Apple PCIe NVMe (both nsid 1 and nsid 2), SATA, MMC, VirtIO all keep kyber with zero RUN+=
for d in [
    mkdev('nvme1n1', nsid=1, parents=pcie_parents),
    mkdev('nvme1n2', nsid=2, parents=pcie_parents),
    mkdev('sda', parents=sata_parents),
    mkdev('mmcblk0', parents=mmc_parents),
    mkdev('vda', parents=virtio_parents),
]:
    w, r = eval_rules(patched, d)
    assert w == [('queue/scheduler', 'kyber')] and r == [], f"non-Apple {d['kernel']}: {w} {r}"

# Zoned btrfs disk ordering check: 60- writes ATTR synchronously (zero RUN+=),
# so 64-btrfs-zoned.rules's ATTR{queue/scheduler}="mq-deadline" runs afterward and wins.
zoned_disk = mkdev('sda', parents=sata_parents)
zoned_disk['attrs']['queue/zoned'] = 'host-managed'
zoned_disk['env']['ID_FS_TYPE'] = 'btrfs'
w60, r60 = eval_rules(patched, zoned_disk)
assert w60 == [('queue/scheduler', 'kyber')] and r60 == [], f"zoned 60-: {w60} {r60}"

print("all rule evaluator assertions passed")
PY

run_case "udev rule evaluator verifies pristine race and patched Apple/non-Apple behavior" 0 \
  python3 "$TMP/eval_udev.py" "$TMP/pristine-60.rules" "$PATCHED_RULE"

# 3. Live read-only udevadm test against real sysfs (using ENV probe mirror of patched rule)
if command -v udevadm >/dev/null 2>&1 && [[ -e /sys/class/block/nvme0n1/nsid ]]; then
  PROBE_DIR="$TMP/udev-probe"
  mkdir -p "$PROBE_DIR"
  sed 's/ATTR{queue\/scheduler}="kyber"/ENV{OMS60_WOULD_SET_KYBER}="1"/' "$IMAGE_RULE" >"$PROBE_DIR/99-oms60-probe.rules"
  run_case "udevadm verify passes on read-only ENV mirror of image rule" 0 \
    udevadm verify "$PROBE_DIR/99-oms60-probe.rules"

  run_case "live udevadm test matches nvme0n1" 0 \
    udevadm test -a add -D "$PROBE_DIR" /sys/class/block/nvme0n1
  assert_contains "live nvme0n1 sets kyber" "$TMP/stdout" "OMS60_WOULD_SET_KYBER=1"

  if [[ -e /sys/class/block/nvme0n2/nsid ]]; then
    run_case "live udevadm test skips nvme0n2" 0 \
      udevadm test -a add -D "$PROBE_DIR" /sys/class/block/nvme0n2
    assert_not_contains "live nvme0n2 skips kyber" "$TMP/stdout" "OMS60_WOULD_SET_KYBER=1"
  fi
  if [[ -e /sys/class/block/nvme0n3/nsid ]]; then
    run_case "live udevadm test skips nvme0n3" 0 \
      udevadm test -a add -D "$PROBE_DIR" /sys/class/block/nvme0n3
    assert_not_contains "live nvme0n3 skips kyber" "$TMP/stdout" "OMS60_WOULD_SET_KYBER=1"
  fi
fi

# 4. Healthy fixed J616c fixture + privacy/no-serial-leakage check
SYS_OK="$TMP/sys-ok"
UDEV_OK="$TMP/udev-ok"
VENDOR_EMPTY="$TMP/vendor-empty"
J_CLEAN="$TMP/journal-clean.log"
mkdir -p "$UDEV_OK" "$VENDOR_EMPTY"
make_apple_trio "$SYS_OK" kyber none none
cp "$IMAGE_RULE" "$UDEV_OK/60-omarchy-io-scheduler.rules"
printf 'Dec 02 21:21:14 archlinux kernel: io scheduler kyber registered\n' >"$J_CLEAN"

run_case "healthy J616c fixture passes with --require-rule-fix --require-apple-nvme" 0 \
  bash "$CHECK" --require-rule-fix --require-apple-nvme \
    --sys-block-dir "$SYS_OK" --udev-rules-dir "$UDEV_OK" \
    --vendor-udev-rules-dir "$VENDOR_EMPTY" --journal-file "$J_CLEAN"
assert_contains "healthy output shows nvme0n1 kyber" "$TMP/stdout" "disk=nvme0n1 role=apple-primary nsid=1 size=931.8GiB driver=nvme-apple transport=apple-nvme sched=kyber nr_requests=126"
assert_contains "healthy output shows nvme0n2 none" "$TMP/stdout" "disk=nvme0n2 role=apple-firmware nsid=2 size=3.0MiB driver=nvme-apple transport=apple-nvme sched=none nr_requests=63"
assert_contains "healthy output shows policy=skip-fw-ns" "$TMP/stdout" "policy=skip-fw-ns"
assert_contains "healthy output shows RESULT: PASS" "$TMP/stdout" "RESULT: PASS"
assert_not_contains "no decoy serial leaked" "$TMP/stdout" "SECRET_NVME_SERIAL_99999"
assert_not_contains "no decoy wwid leaked" "$TMP/stdout" "SECRET_WWID_88888"
assert_not_contains "no decoy eui leaked" "$TMP/stdout" "de ad be ef"
assert_not_contains "no decoy nguid leaked" "$TMP/stdout" "00112233-4455-6677-8899-aabbccddeeff"
assert_not_contains "no decoy uuid leaked" "$TMP/stdout" "11223344-5566-7788-99aa-bbccddeeff00"
assert_not_contains "no decoy nqn leaked" "$TMP/stdout" "SECRET_NQN_77777"
assert_not_contains "no decoy uevent leaked" "$TMP/stdout" "SECRET_UEVENT_66666"

# 5. Healthy J616c + external PCIe NVMe + zoned NVMe + numeric sorting (nvme0n10 after nvme0n3)
SYS_MULTI="$TMP/sys-multi"
make_apple_trio "$SYS_MULTI" kyber none none
make_nvme_disk "$SYS_MULTI" nvme0n10 10 8192 none 63 63 nvme-apple apple-nvme
make_nvme_disk "$SYS_MULTI" nvme1n1 1 3907029168 kyber 128 96 nvme pcie
make_nvme_disk "$SYS_MULTI" nvme2n1 1 3907029168 mq-deadline 128 96 nvme pcie host-managed

run_case "healthy Apple + PCIe + zoned NVMe passes" 0 \
  bash "$CHECK" --require-rule-fix \
    --sys-block-dir "$SYS_MULTI" --udev-rules-dir "$UDEV_OK" \
    --vendor-udev-rules-dir "$VENDOR_EMPTY" --journal-file "$J_CLEAN"
assert_contains "external PCIe NVMe listed" "$TMP/stdout" "disk=nvme1n1 role=non-apple nsid=1"
assert_contains "zoned NVMe listed" "$TMP/stdout" "disk=nvme2n1 role=non-apple nsid=1"
# Check numeric sorting: nvme0n3 appears before nvme0n10
cp "$TMP/stdout" "$TMP/multi.out"
run_case "numeric sort puts nvme0n3 before nvme0n10" 0 \
  python3 -c '
s = open("'"$TMP/multi.out"'").read()
assert s.index("disk=nvme0n3 ") < s.index("disk=nvme0n10 "), s
'

# 6. Live boot 0 broken replay: nvme0n2 stole kyber, nvme0n1/n3 on none, 4 EBUSY lines, unpatched 60-
SYS_BOOT0="$TMP/sys-boot0"
UDEV_UNPATCHED="$TMP/udev-unpatched"
J_BOOT0="$TMP/journal-boot0.log"
make_apple_trio "$SYS_BOOT0" none kyber none
write_pristine_upstream_rule "$UDEV_UNPATCHED/60-omarchy-io-scheduler.rules"
cat >"$J_BOOT0" <<'EOF'
Dec 02 21:21:45 host (udev-worker)[977]: nvme0n3: /etc/udev/rules.d/60-omarchy-io-scheduler.rules:8 ATTR{queue/scheduler}="kyber": Failed to write "kyber" to sysfs attribute "queue/scheduler", ignoring: Device or resource busy
Dec 02 21:21:45 host (udev-worker)[979]: nvme0n1: /etc/udev/rules.d/60-omarchy-io-scheduler.rules:8 ATTR{queue/scheduler}="kyber": Failed to write "kyber" to sysfs attribute "queue/scheduler", ignoring: Device or resource busy
Dec 02 21:26:14 host (udev-worker)[7656]: nvme0n3: /etc/udev/rules.d/60-omarchy-io-scheduler.rules:8 ATTR{queue/scheduler}="kyber": Failed to write "kyber" to sysfs attribute "queue/scheduler", ignoring: Device or resource busy
Dec 02 21:26:14 host (udev-worker)[7689]: nvme0n1: /etc/udev/rules.d/60-omarchy-io-scheduler.rules:8 ATTR{queue/scheduler}="kyber": Failed to write "kyber" to sysfs attribute "queue/scheduler", ignoring: Device or resource busy
EOF

run_case "boot 0 replay fails with all issues reported" 1 \
  bash "$CHECK" --require-rule-fix \
    --sys-block-dir "$SYS_BOOT0" --udev-rules-dir "$UDEV_UNPATCHED" \
    --vendor-udev-rules-dir "$VENDOR_EMPTY" --journal-file "$J_BOOT0"
assert_contains "boot 0 flags nvme0n1 none" "$TMP/stdout" "FAIL: nvme0n1 (nvme-apple primary nsid=1) has scheduler 'none', expected 'kyber'"
assert_contains "boot 0 flags nvme0n2 kyber" "$TMP/stdout" "FAIL: nvme0n2 (nvme-apple firmware nsid=2, 3.0MiB) has scheduler 'kyber', expected 'none'"
assert_contains "boot 0 flags unpatched rule" "$TMP/stdout" "lacks an nvme-apple guard"
assert_contains "boot 0 counts 4 EBUSY lines" "$TMP/stdout" "total=4 ebusy=4 disks=nvme0n1:2,nvme0n3:2"

# 7. Boot -1 replay: nvme0n3 stole kyber, nvme0n1/n2 failed EBUSY
SYS_BOOTM1="$TMP/sys-bootm1"
J_BOOTM1="$TMP/journal-bootm1.log"
make_apple_trio "$SYS_BOOTM1" none none kyber
cat >"$J_BOOTM1" <<'EOF'
Dec 02 13:51:20 host (udev-worker)[1001]: nvme0n1: /etc/udev/rules.d/60-omarchy-io-scheduler.rules:8 ATTR{queue/scheduler}="kyber": Failed to write "kyber" to sysfs attribute "queue/scheduler", ignoring: Device or resource busy
Dec 02 13:51:20 host (udev-worker)[984]: nvme0n2: /etc/udev/rules.d/60-omarchy-io-scheduler.rules:8 ATTR{queue/scheduler}="kyber": Failed to write "kyber" to sysfs attribute "queue/scheduler", ignoring: Device or resource busy
EOF

run_case "boot -1 replay fails when nvme0n3 steals kyber" 1 \
  bash "$CHECK" --sys-block-dir "$SYS_BOOTM1" --udev-rules-dir "$UDEV_UNPATCHED" \
    --vendor-udev-rules-dir "$VENDOR_EMPTY" --journal-file "$J_BOOTM1"
assert_contains "boot -1 flags nvme0n3 kyber" "$TMP/stdout" "FAIL: nvme0n3 (nvme-apple firmware nsid=3, 128.0MiB) has scheduler 'kyber', expected 'none'"
assert_contains "boot -1 counts 2 EBUSY lines" "$TMP/stdout" "total=2 ebusy=2 disks=nvme0n1:1,nvme0n2:1"

# 8. Lucky boot (-3/-4) replay: nvme0n1 happened to win kyber, but journal still has 2 EBUSY lines
J_LUCKY="$TMP/journal-lucky.log"
cat >"$J_LUCKY" <<'EOF'
Dec 01 22:34:50 host (udev-worker)[981]: nvme0n3: /etc/udev/rules.d/60-omarchy-io-scheduler.rules:8 ATTR{queue/scheduler}="kyber": Failed to write "kyber" to sysfs attribute "queue/scheduler", ignoring: Device or resource busy
Dec 01 22:34:50 host (udev-worker)[976]: nvme0n2: /etc/udev/rules.d/60-omarchy-io-scheduler.rules:8 ATTR{queue/scheduler}="kyber": Failed to write "kyber" to sysfs attribute "queue/scheduler", ignoring: Device or resource busy
EOF

run_case "lucky boot with nvme0n1 kyber still fails on EBUSY journal lines" 1 \
  bash "$CHECK" --sys-block-dir "$SYS_OK" --udev-rules-dir "$UDEV_UNPATCHED" \
    --vendor-udev-rules-dir "$VENDOR_EMPTY" --journal-file "$J_LUCKY"
assert_contains "lucky boot reports EBUSY errors" "$TMP/stdout" "disks=nvme0n2:1,nvme0n3:1"

# 9. Alternative --expected-primary-sched none policy + policy mismatch checks
SYS_ALL_NONE="$TMP/sys-all-none"
UDEV_SKIP_ALL="$TMP/udev-skip-all"
mkdir -p "$UDEV_SKIP_ALL"
make_apple_trio "$SYS_ALL_NONE" none none none
cat >"$UDEV_SKIP_ALL/60-omarchy-io-scheduler.rules" <<'EOF'
ACTION!="add|change", GOTO="omarchy_io_scheduler_end"
SUBSYSTEM!="block", GOTO="omarchy_io_scheduler_end"
ENV{DEVTYPE}!="disk", GOTO="omarchy_io_scheduler_end"
SUBSYSTEMS=="platform", DRIVERS=="nvme-apple", GOTO="omarchy_io_scheduler_end"
KERNEL=="nvme*|sd*|mmcblk*|vd*", ATTR{queue/scheduler}="kyber"
LABEL="omarchy_io_scheduler_end"
EOF

run_case "skip-all rule passes with --expected-primary-sched none --require-rule-fix" 0 \
  bash "$CHECK" --expected-primary-sched none --require-rule-fix \
    --sys-block-dir "$SYS_ALL_NONE" --udev-rules-dir "$UDEV_SKIP_ALL" \
    --vendor-udev-rules-dir "$VENDOR_EMPTY" --journal-file "$J_CLEAN"
assert_contains "skip-all policy detected" "$TMP/stdout" "policy=skip-all"

run_case "skip-all rule conflicts with --expected-primary-sched kyber --require-rule-fix" 1 \
  bash "$CHECK" --expected-primary-sched kyber --require-rule-fix \
    --sys-block-dir "$SYS_OK" --udev-rules-dir "$UDEV_SKIP_ALL" \
    --vendor-udev-rules-dir "$VENDOR_EMPTY" --journal-file "$J_CLEAN"
assert_contains "policy conflict message" "$TMP/stdout" "conflicts with --expected-primary-sched=kyber"

run_case "skip-fw-ns rule conflicts with --expected-primary-sched none --require-rule-fix" 1 \
  bash "$CHECK" --expected-primary-sched none --require-rule-fix \
    --sys-block-dir "$SYS_ALL_NONE" --udev-rules-dir "$UDEV_OK" \
    --vendor-udev-rules-dir "$VENDOR_EMPTY" --journal-file "$J_CLEAN"
assert_contains "skip-fw-ns conflict message" "$TMP/stdout" "conflicts with --expected-primary-sched=none"

# 10. Broken 61- drop-in over unpatched 60- trap (apply-oms57-fixes.sh pattern)
UDEV_61="$TMP/udev-61"
mkdir -p "$UDEV_61"
write_pristine_upstream_rule "$UDEV_61/60-omarchy-io-scheduler.rules"
cat >"$UDEV_61/61-j616c-nvme-scheduler.rules" <<'EOF'
ACTION=="add|change", SUBSYSTEM=="block", ENV{DEVTYPE}=="disk", KERNEL=="nvme0n1", RUN+="/usr/bin/flock /run/nvme0-sched.lock /bin/sh -c 'echo kyber > /sys%p/queue/scheduler'"
EOF

run_case "61- drop-in over unpatched 60- fails under --require-rule-fix" 1 \
  bash "$CHECK" --require-rule-fix \
    --sys-block-dir "$SYS_OK" --udev-rules-dir "$UDEV_61" \
    --vendor-udev-rules-dir "$VENDOR_EMPTY" --journal-file "$J_CLEAN"
assert_contains "later rule reported" "$TMP/stdout" "later_scheduler_rules=61-j616c-nvme-scheduler.rules"
assert_contains "61- after unpatched 60- explained" "$TMP/stdout" "run after unpatched 60-omarchy-io-scheduler.rules"

# 11. Unsafe RUN+= inside 60-omarchy-io-scheduler.rules (would clobber 64-btrfs-zoned.rules)
UDEV_RUN="$TMP/udev-run"
mkdir -p "$UDEV_RUN"
cat >"$UDEV_RUN/60-omarchy-io-scheduler.rules" <<'EOF'
ACTION=="add|change", SUBSYSTEM=="block", ENV{DEVTYPE}=="disk", KERNEL=="nvme*|sd*", RUN+="/usr/bin/flock /run/io.lock /bin/sh -c 'echo kyber > /sys%p/queue/scheduler'"
EOF

run_case "unsafe RUN+= in 60- rule fails" 1 \
  bash "$CHECK" --sys-block-dir "$SYS_OK" --udev-rules-dir "$UDEV_RUN" \
    --vendor-udev-rules-dir "$VENDOR_EMPTY" --journal-file "$J_CLEAN"
assert_contains "unsafe-run policy reported" "$TMP/stdout" "policy=unsafe-run"
assert_contains "clobbers 64-btrfs-zoned explained" "$TMP/stdout" "clobbers 64-btrfs-zoned.rules"

# 12. Broken syntax caught by udevadm verify, and dangling GOTO caught even without udevadm
UDEV_BAD_SYNTAX="$TMP/udev-bad-syntax"
mkdir -p "$UDEV_BAD_SYNTAX"
printf 'ACTION=="add", BOGUS_KEY=="oops", ATTR{queue/scheduler}="kyber"\n' >"$UDEV_BAD_SYNTAX/60-omarchy-io-scheduler.rules"
if command -v udevadm >/dev/null 2>&1; then
  run_case "broken udev syntax fails udevadm verify" 1 \
    bash "$CHECK" --sys-block-dir "$SYS_OK" --udev-rules-dir "$UDEV_BAD_SYNTAX" \
      --vendor-udev-rules-dir "$VENDOR_EMPTY" --journal-file "$J_CLEAN"
  assert_contains "udevadm verify failure noted" "$TMP/stdout" "udevadm verify failed"
fi

UDEV_DANGLING="$TMP/udev-dangling"
mkdir -p "$UDEV_DANGLING"
cat >"$UDEV_DANGLING/60-omarchy-io-scheduler.rules" <<'EOF'
SUBSYSTEMS=="platform", DRIVERS=="nvme-apple", ATTR{nsid}!="1", GOTO="missing_label"
KERNEL=="nvme*", ATTR{queue/scheduler}="kyber"
EOF
run_case "dangling GOTO label fails --require-rule-fix even with --skip-udevadm-verify" 1 \
  bash "$CHECK" --require-rule-fix --skip-udevadm-verify \
    --sys-block-dir "$SYS_OK" --udev-rules-dir "$UDEV_DANGLING" \
    --vendor-udev-rules-dir "$VENDOR_EMPTY" --journal-file "$J_CLEAN"
assert_contains "dangling GOTO treated as unpatched" "$TMP/stdout" "policy=unpatched"

# 13. Non-Apple NVMe stuck on none fails
SYS_PCIE_BAD="$TMP/sys-pcie-bad"
mkdir -p "$SYS_PCIE_BAD"
make_nvme_disk "$SYS_PCIE_BAD" nvme0n1 1 1953525168 none 128 128 nvme pcie
run_case "non-Apple PCIe NVMe stuck on none fails" 1 \
  bash "$CHECK" --sys-block-dir "$SYS_PCIE_BAD" --udev-rules-dir "$UDEV_OK" \
    --vendor-udev-rules-dir "$VENDOR_EMPTY" --journal-file "$J_CLEAN"
assert_contains "non-Apple NVMe mismatch reported" "$TMP/stdout" "FAIL: nvme0n1 (non-Apple NVMe, driver=nvme) has scheduler 'none', expected 'kyber'"

# 14. >300 KiB journal without SIGPIPE (clean and trailing EBUSY + decoy secret redaction)
J_BIG_CLEAN="$TMP/journal-big-clean.log"
J_BIG_BAD="$TMP/journal-big-bad.log"
python3 - "$J_BIG_CLEAN" "$J_BIG_BAD" <<'PY'
import sys
line = "Dec 02 21:21:45 host kernel: benign log padding line for sigpipe coverage 0123456789abcdef\n"
payload = line * 4200  # ~380 KiB
with open(sys.argv[1], "w") as f:
    f.write(payload)
with open(sys.argv[2], "w") as f:
    f.write(payload)
    f.write('Dec 02 21:21:45 host (udev-worker)[979]: nvme0n1: SECRET_JRNL_SN_55555 /etc/udev/rules.d/60-omarchy-io-scheduler.rules:8 ATTR{queue/scheduler}="kyber": Failed to write "kyber" to sysfs attribute "queue/scheduler", ignoring: Device or resource busy\n')
PY

run_case ">300 KiB clean journal exits 0 without SIGPIPE" 0 \
  bash "$CHECK" --require-rule-fix \
    --sys-block-dir "$SYS_OK" --udev-rules-dir "$UDEV_OK" \
    --vendor-udev-rules-dir "$VENDOR_EMPTY" --journal-file "$J_BIG_CLEAN"

run_case ">300 KiB journal with trailing EBUSY fails without SIGPIPE or leaking secret" 1 \
  bash "$CHECK" --sys-block-dir "$SYS_OK" --udev-rules-dir "$UDEV_OK" \
    --vendor-udev-rules-dir "$VENDOR_EMPTY" --journal-file "$J_BIG_BAD"
assert_contains "trailing EBUSY detected" "$TMP/stdout" "total=1 ebusy=1 disks=nvme0n1:1"
assert_not_contains "secret in journal line never echoed" "$TMP/stdout" "SECRET_JRNL_SN_55555"

# 15. Failing journalctl command degrades gracefully with NOTE
MOCK_JCTL="$TMP/mock-jctl-fail.sh"
printf '#!/bin/bash\nexit 1\n' >"$MOCK_JCTL"
chmod +x "$MOCK_JCTL"
run_case "failing journalctl degrades with NOTE when disks/rule healthy" 0 \
  bash "$CHECK" --require-rule-fix \
    --sys-block-dir "$SYS_OK" --udev-rules-dir "$UDEV_OK" \
    --vendor-udev-rules-dir "$VENDOR_EMPTY" --journalctl-cmd "$MOCK_JCTL"
assert_contains "journalctl failure noted" "$TMP/stdout" "NOTE: could not read journal"

# 16. Empty sysfs with --require-apple-nvme fails rc=1; without it passes rc=0
SYS_EMPTY="$TMP/sys-empty"
mkdir -p "$SYS_EMPTY"
run_case "empty sysfs without --require-apple-nvme exits 0" 0 \
  bash "$CHECK" --sys-block-dir "$SYS_EMPTY" --udev-rules-dir "$UDEV_OK" \
    --vendor-udev-rules-dir "$VENDOR_EMPTY" --journal-file "$J_CLEAN"
run_case "empty sysfs with --require-apple-nvme exits 1" 1 \
  bash "$CHECK" --require-apple-nvme --sys-block-dir "$SYS_EMPTY" --udev-rules-dir "$UDEV_OK" \
    --vendor-udev-rules-dir "$VENDOR_EMPTY" --journal-file "$J_CLEAN"

# 17. Exit-2 usage and missing explicit input checks
run_case "invalid --expected-primary-sched exits 2" 2 \
  bash "$CHECK" --expected-primary-sched bfq
run_case "unknown option exits 2" 2 \
  bash "$CHECK" --no-such-flag
run_case "unreadable explicit --sys-block-dir exits 2" 2 \
  bash "$CHECK" --sys-block-dir "$TMP/does-not-exist"
run_case "unreadable explicit --udev-rules-dir exits 2" 2 \
  bash "$CHECK" --udev-rules-dir "$TMP/does-not-exist"
run_case "unreadable explicit --journal-file exits 2" 2 \
  bash "$CHECK" --journal-file "$TMP/does-not-exist"

# 18. Derivation wiring check
run_case "derive-j616c-image passes bash -n" 0 bash -n "$DERIVE"
run_case "derive-j616c-image wires 60-omarchy-io-scheduler.rules" 0 \
  grep -Fq '/tools/image/60-omarchy-io-scheduler.rules' "$DERIVE"

echo "nvme-scheduler-rule-test: $pass passed, $fail failed"
(( fail == 0 ))
