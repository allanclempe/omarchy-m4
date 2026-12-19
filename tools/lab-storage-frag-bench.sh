#!/bin/bash
# How much a btrfs root loses to copy-on-write fragmentation, and what the
# usual remedies win back, as a `lab run --script` test (OMS-108).
#
#   lab run <mac> --script tools/lab-storage-frag-bench.sh --script-timeout 20m \
#       --payload fio.tar.gz=bench-fio-linux-arm64.tar.gz
#
# Each case fills a fresh 8 GiB file, reads it sequentially (bench-3's
# fio-seq-read), runs bench-3's fio-rand-write-4k for 30 s, counts the
# extents and reads it sequentially again. The fio arguments are copied from
# tools/lab-storage-bench.sh, whose test pins them to bench-3: change both
# together. Cases:
#   cow         the default: CoW, chattr +m as bench-3 sets it
#   nocow       chattr +C (no data CoW, no checksums), as for VM images
#   autodefrag  CoW with the root remounted autodefrag for this test only
# The remount is undone before exit (unless the root already had autodefrag),
# and only this one-shot boot sees it.
set -euo pipefail

in=${MACLAB_IN:?run this through lab run --script with --payload fio.tar.gz=...}
work=$(mktemp -d /var/tmp/oms108-frag.XXXXXX)
remounted=0
cleanup() {
    if ((remounted)); then mount -o remount,noautodefrag / || true; fi
    rm -rf "$work" || true
}
trap cleanup EXIT

tar -xzf "$in/fio.tar.gz" -C "$work"
fio=$work/bench-fio/bin/fio
echo "== kernel $(uname -r), root $(findmnt -no OPTIONS /)"

path=$work/scratch
common=(--direct=1 --ioengine=psync --thread --iodepth=1 --output-format=json)
# fio JSON -> "MB/s" (read or write side) or "kIOPS p50" for the write side.
fio_json() {
    python3 -I - "$@" <<'PY'
import json, sys
path, what = sys.argv[1], sys.argv[2]
job = json.load(open(path))["jobs"][0]
if what == "kiops":
    w = job["write"]
    print("%.2f kIOPS p50 %.1f us" % (w["iops"] / 1000, w["clat_ns"]["percentile"]["50.000000"] / 1000))
else:
    print("%.1f MB/s" % (job[what]["bw_bytes"] / 1e6))
PY
}
mbs() { fio_json "$1" "$2"; }
kiops() { fio_json "$1" kiops; }
seqread() {
    "$fio" --name=read --filename="$path" --rw=read --bs=1M --numjobs=1 --size=8G \
        "${common[@]}" --output="$work/r.json" >/dev/null
    mbs "$work/r.json" read
}

case_run() { # name attr
    rm -f "$path"
    touch "$path"
    chattr "$2" "$path"
    "$fio" --name=fill --filename="$path" --rw=write --bs=1M --size=8G "${common[@]}" \
        --refill_buffers --output="$work/fill.json" >/dev/null
    sync
    local before after
    before=$(seqread)
    "$fio" --name=randwrite --filename="$path" --rw=randwrite --bs=4k "${common[@]}" \
        --refill_buffers --numjobs=32 --size=256M --offset=0 --offset_increment=256M \
        --time_based --runtime=30 --norandommap --randrepeat=0 --group_reporting \
        --output="$work/w.json" >/dev/null
    sync
    # autodefrag works from a background thread; give it a moment.
    [[ $1 == autodefrag ]] && sleep 20
    after=$(seqread)
    printf '%-11s seq-read fresh %s | rand-write-4k %s | %s extents | seq-read after %s\n' \
        "$1" "$before" "$(kiops "$work/w.json")" "$(filefrag "$path" | awk '{print $2}')" "$after"
}

# Where a chattr +C file's extents come from: after the fill, after 5 s of
# one writer and after 5 s of 32 writers, with fio's default preallocation
# (fallocate=native) and with none. On the J293 a plain dd overwrite of a +C
# file stays in place while fio's does not (JOURNEY 9.126).
nocow_trace() { # fio fallocate mode
    rm -f "$path"
    touch "$path"
    chattr +C "$path"
    "$fio" --name=fill --filename="$path" --rw=write --bs=1M --size=8G "${common[@]}" \
        --fallocate="$1" --refill_buffers --output="$work/fill.json" >/dev/null
    sync
    echo "nocow trace, fallocate=$1: filled, $(filefrag "$path" | awk '{print $2}') extents"
    local jobs
    for jobs in 1 32; do
        "$fio" --name=rw --filename="$path" --rw=randwrite --bs=4k "${common[@]}" --refill_buffers \
            --fallocate="$1" --numjobs=$jobs --size=256M --offset=0 --offset_increment=256M \
            --time_based --runtime=5 --norandommap --randrepeat=0 --group_reporting \
            --output="$work/t.json" >/dev/null
        sync
        echo "nocow trace, fallocate=$1: after 5 s of $jobs writer(s), $(filefrag "$path" | awk '{print $2}') extents"
    done
}
nocow_trace native
nocow_trace none
case_run cow +m
case_run nocow +C
# A root already mounted autodefrag is left as it is.
if findmnt -no OPTIONS / | tr ',' '\n' | grep -qx autodefrag; then
    case_run autodefrag +m
else
    remounted=1
    mount -o remount,autodefrag /
    case_run autodefrag +m
    mount -o remount,noautodefrag /
    remounted=0
fi
rm -f "$path"
