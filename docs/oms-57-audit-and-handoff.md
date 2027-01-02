# OMS-57: J616c Audit Baseline, Reproducible GPU Benchmark, G-20 Stack Map, and Reversible Handoff

Date: `2026-12-02` to `2026-12-03`
Goal: Clocktopus **G-20** (14 stacked branches through `OMS-57`, plus `OMS-72` on top; 4 superseded tasks closed after upstream audit)
Target machine: MacBook Pro 16-inch M4 Max (`Mac16,5`, board `J616c`, chip `apple,t6041`)

This document captures the full pre-change audit baseline on the J616c, explains the GPU/compute
roofline and real GPU fixes, records the build receipt for the staged `linux-aurora 7.3.0.aurora1-3.1`
kernel, maps every branch and upstream PR target across the G-20 stack, and gives a safe,
reversible host apply, verification, and rollback runbook.

---

## 1. System and baseline (`2026-12-02`)

| Component | Baseline value on the J616c |
| --- | --- |
| Machine / SoC | MacBook Pro 16-inch M4 Max (`Mac16,5`, board `J616c`, `apple,t6041`) |
| CPU | 14 cores (10 P-cores up to `4,512 MHz` + 4 E-cores up to `2,592 MHz`) |
| GPU | 32-core `G16C B1` (`AGX3B`, binned from 40-core die; `apple,core-mask` `0x000000f6fdbf6fdb`, popcount `32`; max OPP `1,578 MHz`) |
| Unified memory | 36 GiB physical (`MemTotal` `36,128,016 KiB` = `35,281 MiB` = `34.454 GiB`) |
| Boot stub & firmware | macOS 27.2 (`26B123`) stub; `aura 1.0.0b17` (`1.0.0b17.r20261202-2`) |
| Kernel | `linux-aurora 7.3.0.aurora1-2.3` (`7.3.0-1-2.3-ARCH`, `aurora-silicon/linux` `37a19f92` + OMS-47 ANE patch) |
| Graphics / Vulkan | `mesa-aurora` & `vulkan-aurora` `1:26.3.0_devel.20261201.234660.a47a8a6766b-1` (Borealis `git-a47a8a6766`) |
| MLX stack | `omarchy-mlx 0.7.40-4` (`mlx 0.32.4.dev202611101859+7ec53476`), `VK_DRIVER_FILES` overridden to system Borealis ICD |
| Omarchy Mac packages | `omarchy-mac 0.2.12-1`, `omarchy-mac-boot 20261129-3`, `omarchy-dev 4.6.0.r8775.g35a994f-1`, `omarchy-settings-dev 4.6.0.r8775.g35a994f-1` |
| Hardware test CLI | `lab 0.2.3` (catalogue v19), standalone `omarchy-m-test 0.2.0` |

---

## 2. "Before" test results (`2026-12-02`)

### 2.1 `lab test --unattended --dry-run` (`lab 0.2.3`, catalogue v19)

**Result: 44 pass, 4 fail, 41 skip (89 total)** (captured on battery, `87%` charge, `performance` profile).

#### All 4 failures

| Check ID | Layer | Baseline evidence | Root cause & G-20 resolution |
| --- | --- | --- | --- |
| `packages.repositories` | `omarchy` | `FAIL repos missing from pacman.conf: [asahi-alarm]` | `[asahi-alarm]` is retired (`omarchy-mac-drop-asahi-alarm` completed; live repos are `omarchy core extra alarm`). Vendored `mac-check` in `omarchy-m-test` still demanded it. Already handled upstream in open `omacom/omarchy-maclab#60` (OMS-67 closed). |
| `hardware.drivers` | `aurora` | 512 DT nodes: 298 claimed, 17 no-device, 5 no-driver-by-design, 178 disabled, **14 unclaimed** (`apple,t6041-cluster-pwrgate` ×1, `apple,t6041-display-power` ×2, `apple,t6041-pmgr-pwrstate` ×8, `cache` ×3); `devices_deferred` unreadable without passwordless sudo | All 14 nodes are intentionally unbound by design in Linux 7.3+ T6041. Fixed in **OMS-72** (`patches/omarchy-m-test-hardware-drivers-t6041.patch`). |
| `display.notch-strip` | `omarchy` | `FAIL - appledrm is showing the notch strip` | Linux 7.3 removed `/sys/module/appledrm/parameters/show_notch`; live panel **is** showing the 74 px notch (`3456x2234`, `/sys/class/drm/card2-eDP-1/notch` = `shown`). `omarchy-m-test` check handled upstream in open `omacom/omarchy-maclab#68`; stale `omarchy-mac` modprobe options fixed in **OMS-62** (`patches/omarchy-mac-pkgs-stale-modprobe.patch`). |
| `benchmark.h264-encode` | `asahi` | `encoder device: apple-ave`, `hardware encode failed (Conversion failed!)` | `omarchy_m_test/engines.py` omits `-pix_fmt nv12`; `apple-ave` accepts only `NV12`/`P010`, so `testsrc2`'s `yuv420p` aborts with `-EINVAL` (exit 234). With `-pix_fmt nv12` it encodes 150 frames 1080p H.264 in `0.70 s` (`213 fps`, 0 decode errors). Fixed in **OMS-63** (`patches/omarchy-m-test-h264-encode-nv12.patch`). |

#### Notable warning & key skips

| Check ID | Status | Baseline evidence | Root cause & G-20 resolution |
| --- | --- | --- | --- |
| `power.idle-draw` | `pass` (warn `> 15 W`) | `16.0 W` average over 30 s (`11.6 W` min, `25.0 W` max) | `~/.local/state/omarchy/powerprofiles/battery` was pinned to `performance`, locking all 10 P-cores at `4,512 MHz` and 4 E-cores at `2,592 MHz` on battery; compounded by `omarchy-powerprofiles-set autodetect` failing open to `ac` when UPower isn't up yet and missing `apple-clpc` platform profile on `2.3`. Fixed in **OMS-61** + **OMS-58**. |
| `gpu.mlx` | `skip` | `MLX isn't installed for python3 (import mlx.core failed)` | `omarchy-mlx` installs exclusively in `/usr/lib/omarchy-mlx/venv/bin/python`. Fixed in **OMS-71** (`patches/omarchy-m-test-gpu-mlx-venv.patch`; passes live once patched). |
| `input.auto-keyboard-light` & `input.keyboard-light-follows-room` | `skip` | `apple-display-check reported nothing for 'the ALS keyboard loop runs'`; `brightnessctl lists no kbd_backlight` | ALS (`aop-sensors-als`) passes `input.ambient-light`; `omarchy-brightness-keyboard-auto` is already open upstream in `omacom/omarchy#14557` / `#13148`, while `omarchy-m-test` hardcoded bare `kbd_backlight` instead of J616c's `apple::kbd_backlight` (fixed in **OMS-66**, `patches/omarchy-m-test-kbd-backlight-name.patch`). |
| `lab test --gpu-benchmark` | exit `4` | `"Benchmark result failed its privacy/schema boundary"` | Bundled `report.schema.json` drifted at `tool.name: const "omarchy-m-test"` while `LAB_TEST=1` emits `"lab"`, breaking both battery and AC runs; lacked fail-fast AC preflight and misclassified desktop Macs. Fixed in **OMS-64**. |

#### Additional baseline log findings (captured across `journalctl -k` and compositor logs)

- **OMS-50 (`aurora` GPU stats ring — closed, merged upstream):** `G17 Primary Statistics ring stopped: EIO` quarantines `agx_stats` on `2.3` (`utilisation_status: stale`, `utilisation_samples: 0`, `pstate_status: unsupported`). Fixed in staged `3.1` via merged `aurora-silicon/linux#3767` + `#3775`.
- **OMS-58 (`apple-clpc` platform profiles — closed, merged upstream):** `# CONFIG_ACPI is not set` prevented `CONFIG_ACPI_PLATFORM_PROFILE` from building, leaving `powerprofilesctl` on `PlatformDriver: placeholder`. Fixed in staged `3.1` (built via `#2549`, now merged upstream as `aurora-silicon/linux#3995`).
- **OMS-59 (internal DCP AFK error):** `apple-dcp 402e00000.dcp: AFK[ep:20]: failed to extract init props: -2` on every boot (last remaining boot-time kernel error on `2.3`). Fixed in staged `3.1` (`#3768` + T6041 `.afk_name_fallback = true`).
- **OMS-60 (NVMe udev `-EBUSY` race — closed, open upstream):** Parallel `kyber` writes to `nvme0n1`/`nvme0n2`/`nvme0n3` collide on Apple ANS2's shared `blk_mq_tag_set`, leaving the 931.8 GiB root disk `nvme0n1` on `[none]` in 4 of 6 boots while a 3 MiB firmware namespace ran `[kyber]`. Handled upstream in open `omacom/omarchy#18228`.
- **OMS-68 (`systemd-growfs` `EPERM`):** Every boot logged `crypt_resize() of /dev/nvme0n1p6 failed: Operation not permitted` because `/etc/fstab` retained `x-systemd.growfs` on a full-size keyring-backed LUKS2 root. Fixed in `patches/omarchy-mac-boot-growfs-luks.patch` + host `/etc/fstab` cleanup.
- **OMS-65 (`log_buf_len=16M` + post-wake EDAC source 9):** Leftover `log_buf_len=16M` in `/etc/default/grub` from OMS-53; PCIe/SDHCI/BT resume errors already fixed in `2.1`..`2.3` and hardened in `3.1`; post-wake `apple_soc_edac` `event-log source 9` (`AIC_IRQ 476`) root-caused to `t6041-sleep.c` `s->clkgen` writes and missing `t604x.dtsi` `event-log-handler` apertures (tracked for ADT dump follow-up).
- **OMS-69 (fw27 `XR24` fbdev warnings + `gpu0..3-thermal`):** 5 `XR24 not supported` lines are harmless cosmetic fallback (`fb0` registers cleanly as `AR24`); `gpu0..3-thermal` missing `sustainable-power = <48000>` causes CPU power budget to collapse to `~5.7 W` at `90 °C` (patched for `3.2`).
- **OMS-70 (MTP trackpad touch jumps):** 5 `kernel bug: Touch jump detected and discarded.` events in `hyprland.log` because `t6041-j616c.dts` omits `apple,touch-states;` on `&mtp_hid` (patched for `3.2`).
- **OMS-40 (Touch ID PAM re-arm):** `sudo` and `polkit-1` re-arm Touch ID, but local root login stacks (`greetd`, `login`) were unwired (`omarchy-apply-lock` lock-screen wiring was closed without merge upstream in `omacom/omarchy#20367` because `aurora-touchid-rearm` stays root-only `0600`). Local root logins patched in `patches/omarchy-mac-pkgs-touchid-rearm-pam.patch`.

---

### 2.2 GPU & MLX Vulkan baseline and hardware roofline

Baseline measurements (`custom-gpu-before.json` on `2.3`, confirmed by live `tools/j616c-gpu-bench.sh` and OMS-71 direct Vulkan compute microbenchmarks on Borealis `git-a47a8a6766`):

| Metric | Measured baseline | Hardware ceiling (32-core `G16C B1`) | % of ceiling |
| --- | --- | --- | --- |
| GLES 3.2 FP32 ALU (`j616c-gpu-bench.sh` / baseline) | **11.522 – 11.602 TFLOPS** | `12.927 TFLOPS` (`32 × 128 × 2 × 1,578 MHz`) | **89.1 – 89.8%** |
| GLES 3.2 Memory Bandwidth | **371.74 – 372.14 GB/s** | `410 GB/s` (J616c unified LPDDR5X) | **90.7 – 90.8%** |
| Direct Vulkan `matmad8_agx3` (`f16→f32` / `f16→f16` / `bf16→f32`) | **11.916 – 11.929 TFLOPS** | `12.927 TFLOPS` (`AGX3B` 1× rate) | **92.2 – 92.3%** |
| MLX Vulkan FP32 GEMM (`4096³` NN) | **10.181 – 10.264 TFLOPS** | `11.92 TFLOPS` (`matmad8`) / `12.93 TFLOPS` peak | **85.4 – 86.1%** of `matmad8` |
| MLX Vulkan FP16 GEMM (`4096³` NN) | **10.861 – 11.00 TFLOPS** | `11.92 TFLOPS` (`matmad8`) / `12.93 TFLOPS` peak | **91.1 – 92.2%** of `matmad8` |
| MLX Vulkan FP16/BF16 GEMM (`8192³` NN, OMS-71) | **11.14 TFLOPS** | `11.92 TFLOPS` (`matmad8`) | **93.5%** of `matmad8` |
| MLX Vulkan BF16 GEMM (`4096³` NN vs **NT**) | **10.986 NN / 6.438 NT TFLOPS** | `11.92 TFLOPS` (`matmad8`) | **92.2% NN / 54.0% NT (-41.4% real gap)** |
| `agx_stats` under load (`2.3`) | `utilisation_status: stale`, `samples: 0`, `pstate: unsupported` | `valid`, `samples > 0`, `pstate: valid` (`3.1`) | Quarantined on `2.3` (**OMS-50**) |
| `mx.device_info()["gpu_cores"]` | **`40`** (static `t6041` table) | **`32`** (`apple,core-mask` & `VK_AMD_shader_core_properties2`) | Wrong by +8 cores (**OMS-71**) |
| MLX `memory_size` vs kernel `client_limit` (`50%`) | **`18,897 MiB`** vs **`17,640 MiB`** | `<= 17,640 MiB` (`HK_SYSMEM=0` or upstream `db7a2c75`) | **+1,257 MiB over-promise** (**OMS-71**) |

#### Why a 100× GPU speedup is physically impossible

On the 32-core Apple M4 Max (`G16C B1`, `AGX3B`), the physical silicon ceiling is **`12.93 TFLOPS`** across FP32, FP16, and BF16 (`matmad8_agx3` runs at 1× rate across all three precisions; the wider `16×16` `matmad16_agx3` unit exists only on M5 `AGX3C`) and **`410 GB/s`** unified DRAM bandwidth. Both Borealis GLES/Vulkan (`89–91%` of silicon peak) and MLX Vulkan cooperative-matrix GEMM (`91–93.5%` of the measured `11.92 TFLOPS` `matmad8_agx3` ceiling) are already near physical hardware saturation — a 100× jump would require `~1.1 PFLOPS` and `~37 TB/s`.

#### The real GPU and compute fixes delivered or tracked in G-20

1. **GPU telemetry quarantine (fixed in `3.1` via merged `aurora-silicon/linux#3767` + `#3775`):** Admits firmware-27 tag-32 statistics (`#3767`) and enables `Protocol::PSTATE_8MS` (`#3775`) so `agx_stats` reports live utilization, p-state, achieved frequency, and `busy_ns` instead of `stale` / `0`.
2. **Hardware power profiles (fixed in `3.1`, merged upstream as `aurora-silicon/linux#3995`):** Enables `CONFIG_ACPI_PLATFORM_PROFILE` without ACPI so `apple-clpc` exposes `low-power`, `balanced`, and `performance` (Apple SMC High Power Mode `zETM` and `2,808 MHz` Low Power cap).
3. **OMS-71 (MLX accuracy, testing, and real `bf16 NT` gap):**
   - Fixes `lab test` `gpu.mlx` venv detection (`patches/omarchy-m-test-gpu-mlx-venv.patch`).
   - Fixes `gpu_cores: 40 -> 32` via `VK_AMD_shader_core_properties2::activeComputeUnitCount` (`patches/omarchy-mlx-vulkan-gpu-cores.patch`).
   - Documents two fixes already landed on `joshuaswarren/omarchy-mlx` `main` (`db7a2c75`) awaiting package rebuild past `0.7.40-4`: `cap_hk_sysmem_to_kernel_limit()` (eliminating the `+1,257 MiB` over-promise; temporary workaround `HK_SYSMEM=0`) and automatic packaged-to-system Borealis ICD fallback on M4.
   - Identifies the real **-41.4% `bfloat16 NT`** drop (`10.99 -> 6.44 TFLOPS`) due to missing `G16C` entries in `kDirectMatmulRows` (`matmul_direct_select.h`), tracked for a hardware-receipt PR on `joshuaswarren/omarchy-mlx`.
4. **OMS-69 (thermal budget under sustained GPU load, slated for `3.2`):** Sets `sustainable-power = <48000>` on `gpu0..3-thermal` so CPU power budget does not collapse to `~5.7 W` when GPU sensors cross `90 °C`.

Reproduce these measurements anytime with `bash tools/j616c-gpu-bench.sh --json` (read-only; host tests in `tools/tests/j616c-gpu-bench-test.sh`).

---

## 3. Staged `linux-aurora 7.3.0.aurora1-3.1` receipt

Built natively on the J616c (`~/build/oms57/k-audit/`) and promoted into `tools/derive-j616c-image` in **OMS-51** (`JOURNEY.md` section `9.118`):

- **Base tree:** `aurora-silicon/linux` `main` `db6da7821954eb92abce57b2ade4e2e31f4d3af5`
- **Carried patches (2):**
  1. CLPC platform profiles without ACPI (built via `#2549`; now merged upstream as `aurora-silicon/linux#3995`)
  2. `patches/linux-t6041-dcp-afk-name-fallback.patch` (**OMS-59**, `aurora-silicon/linux#3768` + T6041 `.afk_name_fallback = true`)
- **Verified package SHA-256s:**
  - `linux-aurora-7.3.0.aurora1-3.1-aarch64.pkg.tar.xz`:
    `1fe7c524b9c9b7395bf252d4aafc76a08d53d4c8ce79b3ec4109946b408c1afc`
  - `linux-aurora-headers-7.3.0.aurora1-3.1-aarch64.pkg.tar.xz`:
    `be7716055d0ffcd0aaf74cecb6f35d2ade74a5d882eaf32586c4fb82b6cbea3f`

### Verified merged PRs & binary/symbol checks inside `3.1`

All 9 checks in `tools/derive-j616c-image --verify-kernel` pass on the unpacked staged `3.1` tree and cleanly reject the running `2.3` kernel:

| PR / Task | Subsystem | Binary/artifact verification in `3.1` |
| --- | --- | --- |
| `#1954` | ANE 27.2 (`26B123`) | `apple-ane.ko` carries `26B123` firmware build entry |
| `#2233` | ISP camera | `apple-isp.ko` carries `isp_setfile_snf_radial` |
| `#3496` | 32-core J616c GPU | `aurora.ko` admits 32-core `26B123` GPU firmware image |
| `#3596` | AVE video encoder | `apple-ave.ko` carries 27.2 TEXT CRC `05baded1` (`NV12` H.264/HEVC) |
| `#3670`, `#3688` | T6041 S2R + SEP/PMP | Merged in `db6da7821954` (`t6041-sleep.c` SEP guard + PMP SRAM) |
| `#3687` | DCP T6041 S2R | `appledrm.ko` carries firmware-27 host-stop sleep fix |
| `#3690` | 32-core ANE preload | `apple-ane.ko` admits 32-core J616c `26B123` preload profile |
| `#3767`, `#3775` | G17 GPU stats + pstate | `aurora.ko` `Rings::drain_report` loads both `self.m5` & `self.v26b123` (`[900, 901]` vs `[876]` on `2.3`); `BUILD_26B123.variant` carries `Protocol::PSTATE_8MS` (`192000, 1`) |
| `#3995` (merged; built via `#2549`) | `apple-clpc` profiles | `vmlinuz` + `System.map` carry `devm_platform_profile_register` & `apple_clpc_profile_probe`; `.config` has `CONFIG_ACPI_PLATFORM_PROFILE=y` + `CONFIG_APPLE_CLPC=y`; `t6041-j616c.dtb` has `apple,high-power-mode` |
| `#3768` + T6041 (**OMS-59**) | Internal DCP AFK | `appledrm.ko` split `.BTF` resolves `apple_dcp_hw_data.afk_name_fallback` (byte `85`), `.rodata` `apple_dcp_hw_t6041[85] == 1` |
| `#3212`, `#3770`, `#3895`, `#3903`, `#3907` & PCIe/BT S2R | Audio, Force Touch, PCIe/Wi-Fi/BT | Merged in `db6da7821954` (`t6041_gp_ports_stop`, `brcmf_pcie_intr_quiesce`, `bcm4377_fixup_codecs_v2`, `dockchannel-hid` hyphenated `phys`, Force Touch haptics) |

### Future `3.2` kernel rebuild / upstream candidates (not inside `3.1`)

1. **OMS-69:** `patches/linux-t6041-gpu-thermal-sustainable-power.patch` — adds `sustainable-power = <48000>;` to `gpu0-thermal`..`gpu3-thermal` in `arch/arm64/boot/dts/apple/t6041-j614c-j616c.dtsi`.
2. **OMS-70:** `patches/linux-t6041-j616c-mtp-touch-states.patch` — adds `apple,touch-states;` to `&mtp_hid` `multi-touch` in `arch/arm64/boot/dts/apple/t6041-j616c.dts`.
3. **OMS-65 follow-up:** `apple_soc_edac` post-wake `event-log source 9` (`AIC_IRQ 476`) — pending J616c ADT dump of `/arm-io/event-log-handler` (`reg`, `apple,event-logs`) and `t6041-sleep.c` `s->clkgen` verification.

---

## 4. G-20 stacked branch & upstream PR routing table

Every active branch in the stack is pushed to `origin` (`allanclempe/omarchy-m4`), strictly stacked from `main` through `oms-57-audit-baseline-and-handoff` (followed by `OMS-72` `fix-lab-test-hardware-drivers-t6041` on top). Four earlier branches were closed after live upstream PR audit: `OMS-50` (`aurora-silicon/linux#3767`/`#3775` merged), `OMS-58` (`aurora-silicon/linux#3995` merged), `OMS-60` (`omacom/omarchy#18228` open), and `OMS-67` (`omacom/omarchy-maclab#60` open).

| # | Task | Branch (`head`) | Base branch | Repo deliverables (`patches/`, `tools/`, `tests/`, `docs/`) | Exact upstream PR repo & target |
| --- | --- | --- | --- | --- | --- |
| 1 | **OMS-59** | `oms-59-t6041-dcp-afk-name-fallback` | `main` | `patches/linux-t6041-dcp-afk-name-fallback.patch`, `tools/dcp-afk-check.sh`, `tools/tests/dcp-afk-check-test.sh` (40 tests), `JOURNEY.md` 9.104 | `aurora-silicon/linux` (`main`): open 1-line `.afk_name_fallback = true` on `apple_dcp_hw_t6041` follow-up PR (after `#3815` merged T6030-only); `omacom/omarchy-pkgs` `linux-aurora` intake |
| 2 | **OMS-65** | `oms-65-post-wake-edac-pcie-cmdline` | `oms-59-t6041-dcp-afk-name-fallback` | `tools/wake-edac-pcie-check.sh`, `tools/tests/wake-edac-pcie-check-test.sh` (55 tests), `JOURNEY.md` 9.105 | `aurora-silicon/linux` (`main`): EDAC source 9 follow-up after J616c ADT dump (PCIe/SDHCI/BT already merged in `db6da782`); `log_buf_len=16M` host-only |
| 3 | **OMS-69** | `oms-69-early-drm-xr24-and-gpu-thermal` | `oms-65-post-wake-edac-pcie-cmdline` | `patches/linux-t6041-gpu-thermal-sustainable-power.patch`, `tools/early-drm-thermal-check.sh`, `tools/tests/early-drm-thermal-check-test.sh` (64 tests), `JOURNEY.md` 9.106 | `aurora-silicon/linux` (`main`, `fix/` branch): open DT PR for `gpu0..3-thermal` `sustainable-power = <48000>` after boot verify; fw27 `XR24` fbdev warning is cosmetic core DRM |
| 4 | **OMS-70** | `oms-70-mtp-trackpad-touch-jump` | `oms-69-early-drm-xr24-and-gpu-thermal` | `patches/linux-t6041-j616c-mtp-touch-states.patch`, `tools/mtp-trackpad-check.sh`, `tools/tests/mtp-trackpad-check-test.sh` (78 tests), `JOURNEY.md` 9.107 | `aurora-silicon/linux` (`main`, `fix/` branch): open DT PR adding `apple,touch-states;` on `t6041-j616c.dts` after boot verify |
| 5 | **OMS-61** | `oms-61-battery-performance-idle-draw` | `oms-70-mtp-trackpad-touch-jump` | `patches/omarchy-battery-power-profile.patch`, `tools/battery-power-profile-check.sh`, `tools/tests/battery-power-profile-check-test.sh` (82 tests), `JOURNEY.md` 9.108 | `omacom/omarchy` (`quattro`): open PR for `bin/omarchy-powerprofiles-set` `autodetect` sysfs fallback; host `battery=performance` cleanup in OMS-57 |
| 6 | **OMS-68** | `oms-68-systemd-growfs-luks-eperm` | `oms-61-battery-performance-idle-draw` | `patches/omarchy-mac-boot-growfs-luks.patch`, `tools/growfs-luks-check.sh`, `tools/tests/growfs-luks-check-test.sh` (90 tests), `JOURNEY.md` 9.110 | `omacom/omarchy-mac-pkgs` (`main`): open PR updating `omarchy-mac-encrypt`, `factory-reset.sh`, `omarchy-mac-snapshot-check`, and `10-boot.md` |
| 7 | **OMS-62** | `oms-62-stale-modprobe-and-notch-check` | `oms-68-systemd-growfs-luks-eperm` | `patches/omarchy-mac-pkgs-stale-modprobe.patch`, `tools/modprobe-params-check.sh`, `tools/tests/modprobe-params-check-test.sh` (59 tests), `JOURNEY.md` 9.111 | `omacom/omarchy-mac-pkgs` (`main`): `notch-modprobe-sync` + `touchid-options` PR (`display.notch-strip` already open in `omacom/omarchy-maclab#68`) |
| 8 | **OMS-40** | `oms-40-touchid-lock-password-rearm` | `oms-62-stale-modprobe-and-notch-check` | `patches/omarchy-mac-pkgs-touchid-rearm-pam.patch`, `tools/touchid-rearm-check.sh`, `tools/tests/touchid-rearm-check-test.sh` (85 tests), `AGENTS.md`, `JOURNEY.md` 9.112 | `omacom/omarchy-mac-pkgs` (`main`): `touchid-pam` `greetd` + `login` PR (`omarchy-apply-lock` closed without merge in `omacom/omarchy#20367`) |
| 9 | **OMS-66** | `oms-66-auto-keyboard-backlight-als` | `oms-40-touchid-lock-password-rearm` | `patches/omarchy-m-test-kbd-backlight-name.patch`, `tools/als-kbd-backlight-check.sh`, `tools/tests/als-kbd-backlight-check-test.sh` (54 tests), `JOURNEY.md` 9.113 | `omacom/omarchy-maclab` (`main`): prefixed `*kbd_backlight*` LED PR (ALS loop already open in `omacom/omarchy#14557` / `#13148`) |
| 10 | **OMS-63** | `oms-63-lab-test-h264-encode-nv12` | `oms-66-auto-keyboard-backlight-als` | `patches/omarchy-m-test-h264-encode-nv12.patch`, `tools/ave-encode-check.sh`, `tools/tests/ave-encode-check-test.sh` (48 tests), `JOURNEY.md` 9.114 | `omacom/omarchy-maclab` (`main`): `engines.py` `ENCODE_ARGV` `-pix_fmt nv12` PR |
| 11 | **OMS-64** | `oms-64-lab-test-gpu-benchmark-ac-error` | `oms-63-lab-test-h264-encode-nv12` | `patches/omarchy-m-test-gpu-benchmark-ac.patch`, `tools/gpu-bench-ac-check.sh`, `tools/tests/gpu-bench-ac-check-test.sh` (53 tests), `JOURNEY.md` 9.115 | `omacom/omarchy-maclab` (`main`): `report.schema.json` sync + AC preflight + desktop `read_ac()` PR |
| 12 | **OMS-71** | `oms-71-mlx-vulkan-j616c-audit-and-fixes` | `oms-64-lab-test-gpu-benchmark-ac-error` | `patches/omarchy-m-test-gpu-mlx-venv.patch`, `patches/omarchy-mlx-vulkan-gpu-cores.patch`, `tools/mlx-vulkan-check.sh`, `tools/tests/mlx-vulkan-check-test.sh` (60 tests), `JOURNEY.md` 9.117 | 1) `omacom/omarchy-maclab` (`main`): `compute.py` `_mlx()` venv fallback PR; 2) `joshuaswarren/omarchy-mlx` (`main`): `VK_AMD_shader_core_properties2` `gpu_cores` PR (+ future `G16C` `kDirectMatmulRows` receipt PR) |
| 13 | **OMS-51** | `oms-51-promote-3-1-kernel-and-audit-holds` | `oms-71-mlx-vulkan-j616c-audit-and-fixes` | `tools/derive-j616c-image`, `tools/j616c-holds-check.sh`, `tools/tests/derive-j616c-image-test.sh`, `AGENTS.md`, `JOURNEY.md` 9.118 | Stays in `allanclempe/omarchy-m4` (tracks upstream holds on `omacom/omarchy-pkgs`, `omacom/omarchy-mac-pkgs#210`, `omacom/omarchy`, `AsahiLinux/speakersafetyd`) |
| 14 | **OMS-57** | `oms-57-audit-baseline-and-handoff` | `oms-51-promote-3-1-kernel-and-audit-holds` | `tools/j616c-gpu-bench.sh`, `tools/tests/j616c-gpu-bench-test.sh` (60 tests), `docs/oms-57-audit-and-handoff.md`, `AGENTS.md`, `JOURNEY.md` 9.119 | Stays in `allanclempe/omarchy-m4` (host handoff scripts staged locally in `~/build/oms57/`) |
| 15 | **OMS-72** | `fix-lab-test-hardware-drivers-t6041` | `oms-57-audit-baseline-and-handoff` | `patches/omarchy-m-test-hardware-drivers-t6041.patch`, `tools/tests/hardware-drivers-patch-test.sh`, `JOURNEY.md` 9.120 | `omacom/omarchy-maclab` (`main`): `inventory.py` T6041 by-design unbound DT nodes PR |

### Grouped net-new upstream PR checklist (ready for Allan's review & submission)

- **`aurora-silicon/linux` (`main`):**
  - Open 1-line T6041 `.afk_name_fallback = true` follow-up PR (**OMS-59**, after `#3815` merged T6030-only) with J616c `3.1` boot/wake receipt.
  - Open `fix/` PR for `patches/linux-t6041-gpu-thermal-sustainable-power.patch` (**OMS-69**) after boot verify.
  - Open `fix/` PR for `patches/linux-t6041-j616c-mtp-touch-states.patch` (**OMS-70**) after boot verify.
  - Follow up on post-wake `apple_soc_edac` source 9 after dumping `/arm-io/event-log-handler` from J616c ADT (**OMS-65**).
- **`omacom/omarchy` (`quattro`):**
  - `patches/omarchy-battery-power-profile.patch` (**OMS-61**, `omarchy-powerprofiles-set autodetect` sysfs fallback).
- **`omacom/omarchy-mac-pkgs` (`main`):**
  - `patches/omarchy-mac-boot-growfs-luks.patch` (**OMS-68**, resize btrfs + strip `x-systemd.growfs` on encrypted Mac roots).
  - `patches/omarchy-mac-pkgs-stale-modprobe.patch` (**OMS-62**, version-gated `asahi-notch.conf` & `omarchy-mac-touchid.conf`).
  - `patches/omarchy-mac-pkgs-touchid-rearm-pam.patch` (**OMS-40**, `touchid-pam` support for `greetd` and `login`).
- **`omacom/omarchy-maclab` (`main`, 5 net-new patches verified stacking cleanly in both directions):**
  - `patches/omarchy-m-test-kbd-backlight-name.patch` (**OMS-66**).
  - `patches/omarchy-m-test-h264-encode-nv12.patch` (**OMS-63**).
  - `patches/omarchy-m-test-gpu-benchmark-ac.patch` (**OMS-64**).
  - `patches/omarchy-m-test-gpu-mlx-venv.patch` (**OMS-71**).
  - `patches/omarchy-m-test-hardware-drivers-t6041.patch` (**OMS-72**).
- **`joshuaswarren/omarchy-mlx` (`main`):**
  - `patches/omarchy-mlx-vulkan-gpu-cores.patch` (**OMS-71**, `VK_AMD_shader_core_properties2::activeComputeUnitCount`).
  - Follow-up hardware-receipt PR for `G16C` rows in `matmul_direct_select.h` (`bfloat16 NT` +41% recovery) once upgraded past `0.7.40-4`.
- **`omacom/omarchy-pkgs` (`master`) & `AsahiLinux/speakersafetyd` (tracked holds from OMS-51):**
  - Advance `linux-aurora` past `#3995` + T6041 AFK; merge open `#2739` (`aquamarine`), `#3854` + PR #37 (`hyprland`), `#3602` + `#3603` (`qemu-user-static`); rebuild `omarchy-mlx` past `db7a2c75`; add `AppleJ616` to `95-speakersafetyd.rules`.

---

## 5. Safe, reversible host apply, reboot, verification, and rollback runbook

All local host handoff scripts live outside git under `~/build/oms57/`. Nothing in G-20 has modified the host yet.

### Step 1: Read-only preflight

```bash
# Confirm staged 3.1 kernel checksums, rollback 2.3 packages, udev rule, fstab, and planned actions
bash ~/build/oms57/apply-oms57-fixes.sh --dry-run

# Confirm holds & staged 3.1 packages
bash tools/j616c-holds-check.sh --pkgs-dir ~/build/oms57/k-audit
```

Expected: `sha256sum -c` prints `OK` for both `linux-aurora-7.3.0.aurora1-3.1` packages, rollback `2.3` packages are located, `udevadm verify` reports `Success: 1, Fail: 0`, `findmnt --verify` reports `Success`, and `j616c-holds-check.sh` exits `0`.

### Step 2: Apply staged fixes & `linux-aurora 7.3.0.aurora1-3.1` (with backups in `/var/backups/oms57/`)

Keep a root or `sudo` shell open in a second terminal while PAM edits apply.

```bash
bash ~/build/oms57/apply-oms57-fixes.sh
```

What `apply-oms57-fixes.sh` changes (every original saved once as `/var/backups/oms57/<name>.pre-oms57`, plus rollback `2.3` packages copied to `/var/backups/oms57/rollback-pkgs/`):
1. **OMS-61:** Backs up and removes `~/.local/state/omarchy/powerprofiles/battery`, then runs `omarchy-powerprofiles-set autodetect`.
2. **OMS-60:** Installs `tools/image/60-omarchy-io-scheduler.rules` to `/etc/udev/rules.d/60-omarchy-io-scheduler.rules`, removes any stale `61-*` rule, resets `nvme0n2`/`nvme0n3` to `none`, and reloads/triggers udev.
3. **OMS-68:** Strips only `x-systemd.growfs` from the active `/` row of `/etc/fstab` (validated with `findmnt --verify --tab-file` BEFORE atomic install), then reloads systemd.
4. **OMS-65:** Strips `log_buf_len=16M` from `/etc/default/grub` and refreshes Limine via `omarchy-mac-limine-cmdline`.
5. **OMS-62:** Keeps only `options apple_sep xart_guard=1` in `/etc/modprobe.d/omarchy-mac-touchid.conf` and masks `/usr/lib/modprobe.d/asahi-notch.conf` via `/etc/modprobe.d/asahi-notch.conf -> /dev/null`.
6. **OMS-40:** Wires `pam_aurora_touchid.so` atomically in `/etc/pam.d/{greetd,login,omarchy-lock-password}` (pass `--skip-pam` to omit).
7. **OMS-50/58/59/51:** Installs SHA-256-verified `linux-aurora` and `linux-aurora-headers` `7.3.0.aurora1-3.1` via `pacman -U` (triggering initramfs and Limine UKI rebuild).

### Step 3: Reboot and verify ("after" suite)

```bash
systemctl reboot
```

After logging back in on `7.3.0-1-3.1-ARCH`:

```bash
bash ~/build/oms57/run-after-tests.sh
```

Acceptance expectations after reboot:
- `uname -r` -> `7.3.0-1-3.1-ARCH`
- `/sys/class/platform-profile/platform-profile-0/name` -> `apple-clpc` (`choices`: `low-power balanced performance`), `powerprofilesctl` switches from `placeholder` to `platform_profile` (**OMS-58**)
- `journalctl -k -b -p err` -> `0` boot errors: no `AFK[ep:20]: failed to extract init props: -2` (**OMS-59**), no `G17 Primary Statistics ring stopped: EIO` (**OMS-50**), no `systemd-growfs` `crypt_resize()` `EPERM` (**OMS-68**), no `unknown parameter` warnings (**OMS-62**), and no `log_buf_len=16M` in `/proc/cmdline` (**OMS-65**)
- `nvme0n1` on `[kyber]`, `nvme0n2`/`nvme0n3` on `[none]`, `0` udev `-EBUSY` errors (**OMS-60**)
- `tools/j616c-gpu-bench.sh` -> matches baseline compute/BW (~`11.5–11.6` TFLOPS GLES3 FP32, ~`372` GB/s BW, ~`10.2` TFLOPS MLX FP32, ~`10.9–11.0` TFLOPS MLX FP16/BF16 NN) AND `agx_stats` under load shows `utilisation_status: valid`, `utilisation_samples > 0`, `pstate_status: valid` (**OMS-50**)
- Unplug AC and confirm `bash tools/battery-power-profile-check.sh --require-platform-profile` exits `0` (`active=balanced`, `schedutil` on all 3 CPU policies) and `lab test --unattended --dry-run` `power.idle-draw <= 15 W` (**OMS-61**)
- Optional deep-sleep check: run two back-to-back lid sleeps and inspect `bash tools/wake-edac-pcie-check.sh --require-wake` and `bash tools/dcp-afk-check.sh --device 402e00000.dcp --require-system`

Note: checks testing unmerged upstream CLI patches (`display.notch-strip`, `benchmark.h264-encode`, `packages.repositories`, `gpu.mlx`, `input.auto-keyboard-light`, `lab test --gpu-benchmark`) and `3.2` DT patches (`OMS-69` GPU thermal `sustainable-power`, `OMS-70` `apple,touch-states`) stay red until those upstream PRs / `3.2` land (or until trialed locally per their `JOURNEY.md` recipes).

### Step 4: Full rollback (if needed)

```bash
# Dry-run rollback preview
bash ~/build/oms57/undo-oms57-fixes.sh --dry-run

# Restore all /var/backups/oms57/*.pre-oms57 files, user battery state, and linux-aurora 7.3.0.aurora1-2.3
bash ~/build/oms57/undo-oms57-fixes.sh
systemctl reboot
```

### Step 5: Open the 18 stacked PRs on `allanclempe/omarchy-m4`

Once `gh` is authenticated as `allanclempe` (not an EMU account):

```bash
# Validate all 18 manifest entries, body files, contiguous base->head chain, and origin branches
bash ~/build/oms57/open-g20-prs.sh --dry-run

# Switch gh account if needed, then create/reuse all 18 PRs and link with `gh stack link --base main ...`
gh auth switch --user allanclempe
bash ~/build/oms57/open-g20-prs.sh
```
