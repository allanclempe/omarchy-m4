#!/bin/bash
# Run the Omarchy Mac Lab's bench-3 storage tests on the booted kernel, three
# passes each, as a `lab run --script` test (OMS-108).
#
#   lab run <mac> --kernel <build> --script tools/lab-storage-bench.sh --script-timeout 20m \
#       --payload fio.tar.gz=bench-fio-linux-arm64.tar.gz
#
# The fio arguments match bench.py's fio_args() and fill_args() for bench-3:
# an 8 GiB scratch file with chattr +m (no btrfs compression), filled once,
# then fio-seq-read, fio-seq-write (1M, QD1, psync, direct) and
# fio-rand-read-4k, fio-rand-write-4k (4K, 32 jobs of 256M each, QD1, 30 s).
# Use the Lab's pinned fio (bench-3: fio 3.43, sha256 19dd37b3...) so the
# figures line up with `lab compare`. The scratch file is removed on exit.
# It lives under WORK_BASE (default /var/tmp, the btrfs root); not TMPDIR,
# which may point at a tmpfs too small for 8 GiB.
set -euo pipefail

PASSES=${PASSES:-3}
in=${MACLAB_IN:?run this through lab run --script with --payload fio.tar.gz=...}
work=$(mktemp -d "${WORK_BASE:-/var/tmp}/oms108-fio.XXXXXX")
trap 'rm -rf "$work"' EXIT

tar -xzf "$in/fio.tar.gz" -C "$work"
fio=$work/bench-fio/bin/fio
"$fio" --version

echo "== kernel $(uname -r)"
for c in /sys/devices/system/cpu/cpu[0-9]*; do
    printf '%s cap=%s gov=%s\n' "${c##*/}" "$(cat "$c/cpu_capacity")" \
        "$(cat "$c/cpufreq/scaling_governor" 2>/dev/null || echo -)"
done
echo "scheduler: $(cat /sys/block/nvme0n1/queue/scheduler)"
# No --showkeys: the kernel then prints no key. A keyring reference still
# names the volume, so it is masked too.
dmsetup table 2>/dev/null | sed -E 's/ [0-9a-fA-F]{32,}| :[0-9]+:[a-z]+:[^ ]+/ <key>/g' || true
for p in /sys/module/dm_crypt/parameters/* /sys/module/nvme_apple/parameters/*; do
    [[ -r $p ]] && echo "${p#/sys/module/}=$(cat "$p")"
done

path=$work/scratch
common=(--direct=1 --ioengine=psync --thread --iodepth=1 --output-format=json)
# A fresh, sequentially written file for every pass: the random writes leave
# a CoW file in 4K extents, and a second sequential pass on it would measure
# the fragmentation rather than the kernel (JOURNEY 9.126).
fill() {
    rm -f "$path"
    touch "$path"
    chattr +m "$path"
    "$fio" --name=fill --filename="$path" --rw=write --bs=1M --size=8G "${common[@]}" \
        --refill_buffers --output="$work/fill.json" >/dev/null
}
extents() { filefrag "$path" | awk '{print $2}'; }

result() { # rw json -> "MB/s" or "kIOPS" with mean latency
    python3 -I - "$1" "$2" <<'PY'
import json, sys
rw, path = sys.argv[1], sys.argv[2]
job = json.load(open(path))["jobs"][0]
side = job["read"] if "read" in rw else job["write"]
lat = side["clat_ns"]["mean"] / 1000
p50 = side["clat_ns"]["percentile"]["50.000000"] / 1000
if rw.startswith("rand"):
    print(f"{side['iops'] / 1000:.2f} kIOPS  clat mean {lat:.1f} us p50 {p50:.1f} us")
else:
    print(f"{side['bw_bytes'] / 1e6:.1f} MB/s  clat mean {lat:.1f} us p50 {p50:.1f} us")
PY
}

run() { # label rw bs [random]
    local label=$1 rw=$2 bs=$3 out=$work/$1.json
    local a=(--name="$rw" --filename="$path" --rw="$rw" --bs="$bs" "${common[@]}" --output="$out")
    [[ $rw == *write* ]] && a+=(--refill_buffers)
    if [[ ${4:-} == random ]]; then
        a+=(--numjobs=32 --size=256M --offset=0 --offset_increment=256M --time_based
            --runtime=30 --norandommap --randrepeat=0 --group_reporting)
    else
        a+=(--numjobs=1 --size=8G)
    fi
    "$fio" "${a[@]}" >/dev/null
    printf '%-18s pass %d: %s\n' "$label" "$pass" "$(result "$rw" "$out")"
}

for pass in $(seq "$PASSES"); do
    fill
    echo "pass $pass: filled, $(extents) extents"
    run fio-seq-read read 1M
    run fio-seq-write write 1M
    run fio-rand-read-4k randread 4k random
    run fio-rand-write-4k randwrite 4k random
    echo "pass $pass: after random writes, $(extents) extents"
    # Not a bench-3 test: the same sequential read on the now fragmented file.
    run seq-read-fragmented read 1M
done
echo "page cache holds $(fincore --bytes --noheadings --output RES "$path") bytes of the 8 GiB file"
ps -eo psr,comm | awk '$2 ~ /kcryptd/ {n[$2" cpu"$1]++} END {for (k in n) print "worker", k, n[k]}' | sort
