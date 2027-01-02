#!/bin/bash
# Tests for tools/lab-storage-bench.sh: its fio calls must stay those of the
# Lab's bench-3 storage tests (bench.py fio_args/fill_args), with a fresh fill
# before every pass. Runs as a normal user on any Linux:
#   bash tools/tests/lab-storage-bench-test.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
script=$here/../lab-storage-bench.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
fails=0
check() { # description command...
    if "${@:2}"; then echo "ok - $1"; else echo "not ok - $1"; fails=$((fails + 1)); fi
}

# A fake fio, shipped as the Lab's tarball would ship it: it logs each call's
# arguments as one line and writes the JSON the script parses.
mkdir -p "$tmp/pkg/bench-fio/bin" "$tmp/in" "$tmp/bin"
cat >"$tmp/pkg/bench-fio/bin/fio" <<'EOF'
#!/bin/bash
[[ $1 == --version ]] && { echo fio-3.43; exit 0; }
echo "$*" >>"$FIO_LOG"
for a; do [[ $a == --output=* ]] && out=${a#--output=}; done
cat >"$out" <<'JSON'
{"jobs":[{"read":{"bw_bytes":2000000000,"iops":250000,"clat_ns":{"mean":500000,"percentile":{"50.000000":450000}}},
          "write":{"bw_bytes":2500000000,"iops":45000,"clat_ns":{"mean":700000,"percentile":{"50.000000":150000}}}}]}
JSON
EOF
chmod +x "$tmp/pkg/bench-fio/bin/fio"
tar -czf "$tmp/in/fio.tar.gz" -C "$tmp/pkg" bench-fio
# chattr and filefrag act on the scratch file; fincore reports no cached bytes.
printf '#!/bin/sh\necho "$*" >>"$CHATTR_LOG"\n' >"$tmp/bin/chattr"
printf '#!/bin/sh\necho "$1: 3 extents found"\n' >"$tmp/bin/filefrag"
printf '#!/bin/sh\necho 0\n' >"$tmp/bin/fincore"
printf '#!/bin/sh\nexit 0\n' >"$tmp/bin/dmsetup"
chmod +x "$tmp/bin/"*

mkdir "$tmp/work"
PATH=$tmp/bin:$PATH MACLAB_IN=$tmp/in WORK_BASE=$tmp/work FIO_LOG=$tmp/fio.log CHATTR_LOG=$tmp/chattr.log PASSES=2 \
    bash "$script" >"$tmp/out" 2>"$tmp/err" || { cat "$tmp/err"; exit 1; }

calls() { grep -c -- "$1" "$tmp/fio.log" || true; }
common='--direct=1 --ioengine=psync --thread --iodepth=1 --output-format=json'
check "fills the file once per pass" test "$(calls '--name=fill')" -eq 2
check "fill is bench-3's fill_args" \
    grep -q -- "--name=fill .*--rw=write --bs=1M --size=8G $common .*--refill_buffers" "$tmp/fio.log"
check "sets chattr +m on each fresh file" test "$(grep -c '^+m ' "$tmp/chattr.log")" -eq 2
check "sequential read is 1M QD1 over 8G" \
    grep -q -- "--name=read .*--rw=read --bs=1M $common .*--numjobs=1 --size=8G" "$tmp/fio.log"
check "sequential reads carry no --refill_buffers" \
    bash -c "! grep -- '--rw=read ' '$tmp/fio.log' | grep -q -- --refill_buffers"
check "sequential write refills its buffers" \
    grep -q -- "--rw=write --bs=1M $common .*--refill_buffers --numjobs=1 --size=8G" "$tmp/fio.log"
rand="--numjobs=32 --size=256M --offset=0 --offset_increment=256M --time_based --runtime=30 --norandommap --randrepeat=0 --group_reporting"
check "random read is 32 jobs of 256M for 30 s" \
    grep -q -- "--rw=randread --bs=4k $common .* $rand" "$tmp/fio.log"
check "random write is the same, refilling buffers" \
    grep -q -- "--rw=randwrite --bs=4k $common .*--refill_buffers $rand" "$tmp/fio.log"
check "prints every bench-3 metric each pass" \
    test "$(grep -c -E '^(fio-seq-read|fio-seq-write|fio-rand-read-4k|fio-rand-write-4k) +pass' "$tmp/out")" -eq 8
check "reports sequential figures in MB/s" grep -q 'fio-seq-read       pass 1: 2000.0 MB/s' "$tmp/out"
check "reports random figures in kIOPS" grep -q 'fio-rand-write-4k  pass 2: 45.00 kIOPS' "$tmp/out"
check "measures the fragmented read after the random writes" \
    test "$(grep -c '^seq-read-fragmented pass' "$tmp/out")" -eq 2
check "works under WORK_BASE" grep -q -- "--filename=$tmp/work/oms108-fio\." "$tmp/fio.log"
check "removes its scratch folder" test -z "$(ls -A "$tmp/work")"

echo
((fails == 0)) && echo "all passed" || { echo "$fails failed"; exit 1; }
