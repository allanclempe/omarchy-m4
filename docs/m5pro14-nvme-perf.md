# M5 Pro 14" (`m5pro14`, J714s / T6050) NVMe Storage Performance

## Target and Baseline Context

- **Device:** Apple MacBook Pro 14-inch (M5 Pro, 2026), board `J714s`, SoC `T6050`, 15-core CPU, 1 TB `APPLE SSD AP1024Z`, LUKS2 (`aes-xts-plain64`, 512-bit key) + btrfs (`crc32c`, `chattr +m` on scratch file), stock I/O scheduler `mq-deadline`.
- **Benchmark:** Exact `bench-3` storage suite (`fio 3.43`, 8 GiB scratch file with `chattr +m`, `direct=1`, `ioengine=psync`, `--thread`):
  - `fio-seq-read`: `--rw=read --bs=1m --size=8g --iodepth=1`
  - `fio-seq-write`: `--rw=write --bs=1m --size=8g --iodepth=1 --refill_buffers`
  - `fio-rand-read-4k`: `--rw=randread --bs=4k --numjobs=32 --iodepth=1 --size=256m --offset_increment=256m --time_based --runtime=30 --norandommap --randrepeat=0 --group_reporting`
  - `fio-rand-write-4k`: same + `--refill_buffers`
- **macOS reference (measured directly on the same `m5pro14`):** macOS 27.2.1 (`26B131`, `Mac17,9`, APFS + FileVault On, AC power, pinned `bench-fio-darwin-arm64.tar.gz` `fio 3.43`, exact `bench-3` 8 GiB / 30 s settings).

## Hardware Characterization on `m5pro14`

- **CPU topology (T6050, 15 cores across 3 clusters):**
  - `cpu0–9`: M5-M cores (`4.38 GHz`, `cpu_capacity = 754`, clusters 0 and 1) — `10.83 GB/s/core` AES-256-XTS (`106.3 GB/s` aggregate across 10 cores)
  - `cpu10–14`: M5-S cores (`4.61 GHz`, `cpu_capacity = 1024`, cluster 2) — `14.04 GB/s/core` AES-256-XTS (`63.6 GB/s` aggregate across 5 cores)
  - Aggregate AES-256-XTS across all 15 cores: `153.1 GB/s`
- **Raw unencrypted NVMe read ceilings (`/dev/nvme0n1p6`, `sched=none`):**
  - `psync` 1M QD1: `8,676.7 MB/s` (`120.6 µs`)
  - `io_uring --hipri` 1M QD1: `11,897.4 MB/s` (`84.7 µs` mean, `71.2 µs` p50)
  - `io_uring --hipri` 256K QD4: `13,094.4 MB/s` (`78.0 µs`)
  - `psync` 4K `randread` 32 jobs: `305.6 kIOPS`
  - `io_uring --hipri` 4K `randread` QD32 / QD64: `377.1 kIOPS` / `493.5 kIOPS`

## Results Summary

All numbers below are exact `bench-3` (8 GiB sequential / 30 s random) over full LUKS2 AES-256-XTS + btrfs CRC32C under stock `mq-deadline` unless noted, with `fincore = 0` and bit-exact 4-way cross-checksums (`fast_xts=1` vs `0`, direct vs buffered).

| Workload (`bench-3`, same `m5pro14`) | macOS 27.2.1 (APFS + FileVault) | Stock `v272-28` (`mq-deadline`) | Upstream `main` (`903fd5d7`) | OMS-97 (`125caee5`) | Final `66a090eb` (`j1211-175527-28bd`, `mq-deadline`) | Linux vs macOS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `fio-seq-read` (1M QD1) | 5,457.4 MB/s (`192.0 µs`) | 3,493.3 MB/s | 6,669.2 MB/s | 8,212.2 MB/s | **11,347.3 MB/s** (`92.3 µs`, `p50=89.6 µs`, `p99=107.0 µs`) | **2.08×** |
| `fio-seq-write` (1M QD1) | 8,555.7 MB/s (`98.8 µs`, `p50=96.8 µs`) | 4,147.7 MB/s | 5,426.4 MB/s | 7,568.2 MB/s | **8,267.5 MB/s** (`97.4 µs`, `p50=94.7 µs`) | **0.97×** (lower kernel `p50`) |
| `fio-rand-read-4k` (32j QD1) | 231.11 kIOPS (`137.8 µs`) | 304.82 kIOPS | 299.87 kIOPS | 309.42 kIOPS | **340.08 kIOPS** (`93.8 µs`, `p50=88.6 µs`) | **1.47×** |
| `fio-rand-write-4k` (32j QD1) | 42.96 kIOPS (`742.9 µs`, `p50=497.7 µs`) | 43.86 kIOPS | 45.09 kIOPS | 43.89 kIOPS | **133.07 kIOPS** (`240.0 µs`, `p50=69.1 µs`, 4 commits / 1.41 s) | **3.10×** |

Additional measurements and other builds/configs on the same `m5pro14`:

- **Earlier sweep builds (`mq-deadline`, exact 8 GiB / 30 s `bench-3`):** `v2` hit `8,589.9 MB/s` (`96.6 µs`, `p50=93.7 µs`) on `fio-seq-write` (`1.00×` macOS) and `v4` hit `347.58 kIOPS` (`91.8 µs`, `p50=87.6 µs`, `1.50×` macOS) on `fio-rand-read-4k`.
- **Multi-QD sequential ceiling (QD8, 1M, 2 GiB fresh file):** Linux encrypted `io_uring` QD8 (`mq-deadline`) hit **13,854.7 MB/s** read / **12,558.4 MB/s** write vs macOS 27.2.1 `8j psync` **13,094.4 MB/s** read (`1.06×`) / **12,271.3 MB/s** write (`1.02×`).
- **macOS `fill` (8 GiB sequential write on fresh file):** `8,429.8 MB/s` (`100.5 µs`, `p50=98.8 µs`).
- **Encrypted `sched=none` (2 GiB fresh sequential file, `v2`/`v4`/`final`, not directly size-matched to 8 GiB `bench-3`):** up to **12,064.5 MB/s** (`86.7 µs`) seq read, **9,023.0 MB/s** (`88.2 µs`) seq write, **343.1 kIOPS** 4K randread, **124.7–130.0 kIOPS** 4K randwrite.
- **Vs raw unencrypted NVMe:** Encrypted LUKS2 + btrfs `psync` QD1 read (`11,347 MB/s` 8 GiB `mq-deadline`; `12,065 MB/s` 2 GiB `none`) beats raw unencrypted `psync` QD1 (`8,677 MB/s`) by +31–39% by driving 8-way internal NVMe parallelism from a single 1 MiB `pread`, and encrypted 4K `randread` (`340.1 kIOPS` on `66a090eb`) reaches **90%** of the raw polled `io_uring --hipri` QD32 hardware ceiling (`377.1 kIOPS`).

## Root Causes and Optimizations

Built on top of the OMS-97 foundation (`125caee563a4`, based on `aurora-silicon/linux` `main` `903fd5d7c50c`), five T6050 / M5 Pro bottlenecks were identified and fixed in `m5pro14/nvme-perf-final` (`66a090ebd1ca`, refined to `d8c1c3d60474` after M2 Max cross-generation testing and `1eaecf1b299d` / `74872f8f12e2` after code-review hardening):

1. **15-core heterogeneous fast-core worker admission (`drivers/md/dm-crypt.c`):**
   - OMS-97 admitted only CPUs with `cap > smallest`, which on T6050 excluded all 10 M5-M cores (`cap=754`, 10.83 GB/s AES-XTS each) and left only 5 `kcryptd_pc` workers (`cpu10–14`), collapsing 8×128 KiB reads to `3,186 MB/s`.
   - Admitting `cap >= DIV_ROUND_UP(largest * 2, 3)` (`>= 683` for `largest = 1024`, keeping the `smallest >= largest` early return so homogeneous CPUs/VMs do not spawn workers) admits all 15 T6050 fast cores (`754` and `1024`) while excluding M2 Max (`t6021`) E-cores once `apple-soc-cpufreq` has normalized capacities (`cap = 522`, `> 50%` of `1024`). `kcryptd_queue_crypt_now()` also checks live `arch_scale_cpu_capacity(cand) < cc->pcore_min_cap` (`74872f8f12e2`), so even if LUKS root unlocks in initramfs before `apple-soc-cpufreq` normalizes M1–M3 E-core capacities (`714`–`870` raw DT), bulk crypto stops dispatching to E-cores as soon as cpufreq loads. Only T6050 and post-cpufreq M2 Max were hardware-checked. `pcore_prefer_top` (`is_top` for `cap == largest`) schedules idle M5-S cores first (`+1,020 MB/s` measured A/B).
   - Keeping `pcore_small_io=N` avoids contending pinned bulk workers against 32 random-4K threads (`+24.8 kIOPS` measured A/B).
2. **Last-only inline decrypt in `blk_bdev_poll_wait()` (`block/blk-core.c`, `drivers/md/dm-crypt.c`, `include/linux/blk-bdev-poll.h`):**
   - Previously `blk_bdev_poll_wait()` flushed `dm_crypt_poll_deferred_read` synchronously on every poll iteration that found a CQE. Because NVMe delivers 8×128 KiB CQEs spaced ~8.5 µs apart, the polling core serially decrypted 4–5 chunks inline instead of offloading chunks `0..6` immediately to idle M5 cores.
   - Checking `blk_mq_poll_has_inflight(q)` via `sbitmap_any_bit_set` on the driver-tag bitmap after `iob.complete(&iob)` frees completed tags lets `dm_crypt_poll_flush_deferred(bool inline_now)` offload intermediate chunks immediately (<0.5 µs) and decrypt the final in-flight chunk inline on single-stream polled reads (note: this is a device-wide heuristic, so concurrent background I/O on the same NVMe keeps `inline_now = false` and queues the final chunk to a worker instead).
   - Combined with `verify_read_part_kb=128`, `verify_read_tail_kb=128`, and `verify_read_nomerge=Y` (`fs/btrfs/bio.c`), `fio-seq-read` under stock `mq-deadline` jumped from `8,212 MB/s` → **11,347 MB/s** (`12,065 MB/s` on 2 GiB `none`).
3. **Inline encryption of the final pipelined write chunk + `REQ_NOMERGE` + `async_csum_min_kb=128` (`fs/btrfs/direct-io.c`, `fs/btrfs/bio.c`, `drivers/md/dm-crypt.c`, `block/blk-core.c`):**
   - Setting `pipeline_write_nomerge=Y` (`REQ_NOMERGE` on shared-ordered pipelined writes), `dio_poll_writes=Y`, and `async_csum_min_kb=128` (avoiding async checksum workqueue hops for writes `< 128 KiB`) prevents `mq-deadline` from merging pipelined write chunks and eliminates IRQ wakeup latency on sync writes.
   - Marking the final chunk of a pipelined sync direct write (`file_offset + dip->bytes == ordered->file_offset + ordered->num_bytes`) via a sleep-safe per-CPU `current` hint (`blk_crypt_inline_write_begin`/`end`) encrypts the last 256 KiB inline on the caller core while hot in L2 from `bio_iov_iter_bounce()` (`+867 MB/s` and 8× lower `p99`: `1,073 µs → 136 µs` measured A/B).
   - Note: `fio-seq-write` spends ~25 µs/MiB in userspace (`usr=20–21%`) inside `fio --refill_buffers`; kernel `pwrite(1M)` latency is `96.6–97.4 µs` (`~10.8 GB/s` effective kernel throughput).
4. **Small-I/O inline fast-XTS + submit-path NVMe CQ piggybacking (`drivers/nvme/host/apple.c`, `drivers/nvme/host/apple-m5-sleep.h`, `drivers/md/dm-crypt.c`, `fs/btrfs/bio.c`):**
   - `nvme_apple.piggyback_cq=Y` reaps pending I/O CQEs while `anv->lock` is already held on submit (`apple_nvme_submit_cmd` and `apple_nvme_submit_cmds`), completing 4K reads and writes across all 15 CPUs rather than bottlenecking on a single hardirq CPU (`+56.8 kIOPS` on `none`, `+28.7 kIOPS` on `mq-deadline` in `66a090eb`).
   - Because `->queue_rq`/`->queue_rqs` run inside `blk_mq_run_dispatch_ops()`'s `rcu_read_lock()`, `1eaecf1b299d` wraps `apple_nvme_piggyback_complete()` in `local_bh_disable()`/`local_bh_enable()`, keeps `dm-crypt` `inline_small_read_kb=16` atomic (`!in_softirq()` check on `cond_resched()`), gates sleepable `btrfs` `inline_read_endio`/`inline_write_endio` on `!in_softirq()` (leaving atomic `btrfs_dio_end_io_inline` for writes and `endio_workers` for reads), and returns `false` immediately in `btrfs_try_inline_read_endio()` when `owner->csum_state <= 0` to prevent self-deadlock on deferred-csum split reads.
   - `apple_nvme` tracks `admin_inflight` so admin commands always wait in `apple_nvme_wait_late_cqe()` (preserving `apple-kunit.c` semantics), arms a 200 µs `HRTIMER_MODE_REL_SOFT` backstop timer unconditionally under `anv->lock` when `apple_nvme_irq()` claims a `polled` interrupt with I/O in flight, and stops/cancels the timer after controller disable/quiesce across remove, shutdown, suspend, and M5 sleep prepare.
5. **Bounded btrfs virtual metadata overcommit + pre-commit chunk cap (`fs/btrfs/space-info.c`):**
   - Stock btrfs triggered **124 full `COMMIT_TRANS` stalls (15.96 s out of 30 s)** during 32-thread 4K CoW direct writes because `calc_available_free_space()` caps `FLUSH_ALL` overcommit at `avail >> 6` (only ~624 MiB out of 39 GiB usable DUP free space on a 120 GiB partition), while pending ordered extents hold pessimistic worst-case `bytes_may_use` reservations.
   - Widening `FLUSH_ALL` virtual overcommit for `check_can_overcommit()` / `btrfs_calc_reclaim_metadata_size()` to `avail >> 2` (`meta_overcommit_shift=2`, capped at `meta_overcommit_max_mb=6144`, never below stock `avail >> 6`, while keeping `need_preemptive_reclaim()` on stock `avail >> 6` in `1eaecf1b299d`) plus `alloc_chunk_before_commit=Y` capped at `min(max_meta_alloc_mb=2048, disk/16)` cut 30 s commits from **124 → 4 (`1.41 s`)**, jumping `fio-rand-write-4k` from **45.1 → 133.1 kIOPS** (`p50=69.1 µs`) with zero metadata chunk growth during the final run. Fill-to-ENOSPC (`xfstests` `btrfs/enospc`) validation is still required before proposing these defaults upstream.

## Approaches Tested and Rejected

- **`dio_poll_min_kb=4`:** 32 threads spinning on 15 cores collapsed 4K `randread` (`345.7 → 190.3 kIOPS`, `p99=4.05 ms`). Kept at `64`.
- **`pcore_small_io=1`:** Pinned bulk workers hurt 4K `randread` by `-24.8 kIOPS`. Default `false`.
- **`inline_small_write_kb=256`:** Inlining all 4 write chunks serialized encryption (`8,911 → 6,066 MB/s`). Kept at `16` + final-chunk-only inline.
- **`pipeline_write_head_kb=64` / `128`:** Adding a 5th write chunk disrupted L2/cluster locality for `fio --refill_buffers`, dropping `fio-seq-write` by `-1,000 to -1,365 MB/s`. Dropped.
- **`verify_read_tail_kb=64`:** Splitting 1 MiB into 9 chunks (`7×128K + 2×64K`) lost `-297 MB/s` vs uniform `8×128K` (`11,141` vs `11,438 MB/s`) on 8 GiB `mq-deadline`. Kept at `128`.
- **Uncapped `alloc_chunk_before_commit`:** Grew real `Metadata, DUP` allocation to `18.25 GiB` during 30 s 4K `randwrite`. Replaced by bounded `meta_overcommit_shift=2` (`max 6 GiB`) + `2 GiB` real-chunk cap.

## Cross-Generation Verification on M2 Max (`m2-max`, J416c / T6021)

Verified on lab `m2-max` (`Apple MacBook Pro 16-inch, M2 Max, 2023`, 12 cores: 4 E-cores `cpu0–3` at `cpu_capacity=522` + 8 P-cores `cpu4–11` at `1024`, 92% full / 25 GiB free, LUKS2 AES-256-XTS + btrfs CRC32C, `fincore=0`, zero new kernel errors; 4-way cross-checksums verified bit-exact on `66a090eb` in `j1211-200234-21dd`):

- Initial run (`66a090ebd1ca`, `j1211-200234-21dd`) caught that M2 Max E-cores report `cap = 522` (`> 50%` of `1024`), spawning `kcryptd_pc` workers on `cpu0–3` as well.
- Raising the threshold to `>= 2/3` (`d8c1c3d60474`, build `b1211-200907-21b2`, job `j1211-201906-937d`) confirmed `kcryptd_pc` workers run strictly on P-cores `cpu4–11` and boosted `sched=none` 4K `randread` from `176.09 → 198.67 kIOPS` (`+12.8%`, beating macOS `197 kIOPS`) and `fio-seq-write` to `5,005.8 MB/s`. Note that under `mq-deadline`, `fio-rand-read-4k` (`178.49 kIOPS`) sat ~0.7% below stock (`179.77 kIOPS`).

| Workload (`bench-3`, `m2-max` / `j416c`) | macOS 27.2.1 (lab published) | Stock `7.3.0-11` (`mq-deadline`) | `d8c1c3d6` (`mq-deadline`, 8 GiB / 30 s) | `d8c1c3d6` (`none`, 2 GiB / 15 s) | Linux `d8c1c3d6` vs macOS |
| --- | ---: | ---: | ---: | ---: | ---: |
| `fio-seq-read` (1M QD1) | 3,315 MB/s | 1,361.3 MB/s | **2,718.3 MB/s** (`2.00×` stock) | **2,933.7 MB/s** (`2.16×` stock) | **82% / 88.5%** (up from 41%) |
| `fio-seq-write` (1M QD1) | 4,598 MB/s | 3,173.2 MB/s | **4,743.2 MB/s** (`1.49×` stock) | **5,005.8 MB/s** (`1.58×` stock) | **1.03× / 1.09×** |
| `fio-rand-read-4k` (32j) | 197 kIOPS | 179.77 kIOPS | **178.49 kIOPS** (`150.5 µs` p50) | **198.67 kIOPS** (`136.2 µs` p50) | **91% / 1.01×** |
| `fio-rand-write-4k` (32j) | 36.6 kIOPS | 32.64 kIOPS | **59.89 kIOPS** (`1.83×` stock, `44.8 µs` p50) | **71.06 kIOPS** (`2.18×` stock, `41.7 µs` p50) | **1.64× / 1.94×** |

Encrypted `io_uring` QD8 on `m2-max` reached **6,468.3 MB/s** read / **6,690.0 MB/s** write (`j1211-200234-21dd`).

## Verification

- **Patches (shipped head `74872f8f12e2`):**
  - `patches/linux-m5pro14-nvme-storage-perf.patch` (full patch against `aurora-silicon/linux` `main` `903fd5d7c50c5fc7ff26e981833f03724464b3d8` to `74872f8f12e2fdf8b165ff814a29f7e40e55344c`)
  - `patches/linux-m5pro14-nvme-delta-over-oms97.patch` (delta against `oms97/nvme-perf-final` `125caee563a4cf68d37c228d77e8c1f0e00628b0` to `74872f8f12e2fdf8b165ff814a29f7e40e55344c`, `scripts/checkpatch.pl --no-tree`: 0 errors, 0 warnings across 978 lines)
- **Hardware lab jobs & pending exact-head checks:**
  - `m5pro14` on `66a090ebd1ca` (`7.3.0-lab66a090eb-9d73`, build `b1211-175335-758c`, job `j1211-175527-28bd`): `boot-health` PASS, `new_kernel_errors`: None, 4-way 64 MiB cross-checksum bit-exact, `fincore=0`, `omarchy-m-test` zero storage regressions (same pre-existing `main` vs `v272-28` audio/unit diffs as `j1211-164654-63cd`).
  - `m2-max` on `d8c1c3d60474` (`7.3.0-labd8c1c3d6-3a9e`, build `b1211-200907-21b2`, job `j1211-201906-937d`): `boot-health` PASS, `new_kernel_errors`: None, `kcryptd_pc` workers verified on `cpu4–11` only, `fincore=0` (4-way cross-checksum bit-exact on `66a090eb` in `j1211-200234-21dd`).
  - **Pending on exact head `74872f8f12e2`:** exact-head lab re-runs on `m5pro14` (especially to measure `fio-rand-read-4k` after moving `apple_nvme_piggyback_complete()` to `local_bh_disable()` so `btrfs` read endio runs in `endio_workers` rather than inside `rcu_read_lock()`), `CONFIG_DEBUG_ATOMIC_SLEEP` + `CONFIG_PROVE_RCU` verification, and mixed data+metadata `xfstests` ENOSPC validation before proposing upstream.
