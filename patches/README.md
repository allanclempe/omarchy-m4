# Patches

Changes to other projects' repositories, kept here as plain `git diff` output so this repo stays the source. Each applies to one upstream commit. Where a patch has been sent upstream, its row says so.

| Patch | Upstream | Base commit | What it does |
| --- | --- | --- | --- |
| `j616c-installer.patch` | omacom/omarchy-mac-installer | `e0aa53fdf4fcf8eb5cbd68bbeb3a255a37bc5028` (main, 2026-11-22, "Merge pull request #246") | J616c developer admission, the J616c's 27.2 (26B123) stub firmware only, and camera tuning collection on every Mac. The J616c boots through upstream's Mach-O Stage 1 path (#238) like every M4 Mac; the `raw-ctxr` mode is gone, since kmutil 27.2 wraps a raw Stage 1 as Mach-O (OMS-30, JOURNEY 9.59, 9.65). The Recovery app is upstream's, unchanged. `test/all` and `image-builder/test/all` pass on Linux; the engine archive is rebuilt on macOS |
| `omarchy-mac-boot-aurora.patch` | omacom/omarchy-mac-pkgs | `28abebee14de05c35a2caa8dd257d056d15a641e` (main, 2026-11-09, "Merge pull request #110") | Teaches omarchy-mac-boot's `omarchy-apple-silicon-boot-check` to verify Aurora's Stage 2 (OMS-16, JOURNEY 9.24). Also applies to main `76d8b72`; sent upstream as [omacom/omarchy-mac-pkgs#150](https://github.com/omacom/omarchy-mac-pkgs/pull/150) (9.36) |
| `linux-t6041-26b123-ave.patch` | aurora-silicon/linux | `c3fbd2361475` (main, 2026-11-29, "Merge pull request #3258") | Admits the M4 Max's macOS 27.2 (26B123) encoder firmware: TEXT 0x154000 CRC 05baded1, DATA 0x130000, in a T6041 `next_build` variant that boots as device 25 with handshake type 25 and uses the 26B123 command layout; plus a KUnit case. The commit is allanclempe/linux `07ab25e0` (branch `fix/t6041-ave-26b123`), built as `linux-aurora 7.3.0.aurora1-1.5`, the derivation's kernel. H.264 and HEVC encode on the J616c (OMS-48, JOURNEY 9.92). Sent upstream as [aurora-silicon/linux#3596](https://github.com/aurora-silicon/linux/pull/3596) |
| `linux-t6041-26b123-s2r-dcp.patch` | aurora-silicon/linux (applied in `linux-aurora` builds from allanclempe/linux) | `07ab25e06e00f16f56282d65181e21241d7da103` | T6041 deep sleep on DCP firmware 27: the v27 calls in the host-driven stop (`A550`, the internal panel's power-off and `D572`), and each DCP's own suspend and resume left alone while that stop has the display down (OMS-53, JOURNEY 9.93 to 9.96). Tested on the J616c with a 27.2 stub. Rebased onto aurora-silicon main `45d7f828` and sent as [aurora-silicon/linux#3687](https://github.com/aurora-silicon/linux/pull/3687) (JOURNEY 9.99) |
| `linux-t6041-sleep-sep-guard.patch` | aurora-silicon/linux | `07ab25e06e00f16f56282d65181e21241d7da103` | `t6041_sleep_enter()` refuses a deep sleep while the SEP runs and no driver has prepared its sleep request (no Touch ID, so no `apple-sep`), as `sleep.c` refuses on other SoCs, instead of committing into a watchdog reset; adds `apple_sleep_enclave_prepared()` (OMS-53, JOURNEY 9.96, 9.98). Not sent: [aurora-silicon/linux#3670](https://github.com/aurora-silicon/linux/pull/3670) does the same; our J616c rows are on it (JOURNEY 9.99) |
| `linux-t6041-pmp-sram-data.patch` | aurora-silicon/linux | `07ab25e06e00f16f56282d65181e21241d7da103` | The T6041 PMP keeps its firmware's data segment from the SRAM header's offset (`sram_backup_data`), which moved from `0x61000` (26.6.2) to `0x62000` (27.2), as the T8132 does; without it the PMP doesn't restart after a deep sleep (`-62`) (OMS-53, JOURNEY 9.98). Sent as [aurora-silicon/linux#3688](https://github.com/aurora-silicon/linux/pull/3688) (JOURNEY 9.99) |
| `linux-t6041-26b123-32core-ane.patch` | aurora-silicon/linux | `42169a04154695428ae092e981bf88c936c7fe2c` (main, 2026-11-30, "Merge pull request #3498") | Admits the 32-core J616C's macOS 27.2 (26B123) Neural Engine preload as its own H16 profile, so the ANE starts on this Mac's 27.2 stub, plus the KUnit check that ties the 26B123 DART rule to both 26B123 rules (OMS-47, JOURNEY 9.100). A `git format-patch` commit with Allan's `Signed-off-by`; apply it with `git am`. Sent as a draft, [aurora-silicon/linux#3690](https://github.com/aurora-silicon/linux/pull/3690) (allanclempe/linux `1e0e243a`) |
| `linux-t6041-dcp-afk-name-fallback.patch` | aurora-silicon/linux | `db6da7821954eb92abce57b2ade4e2e31f4d3af5` (main, 2026-12-02, "Merge pull request #3814") | Fixes `apple-dcp 402e00000.dcp: AFK[ep:20]: failed to extract init props: -2` on the T6041 internal DCP running macOS 27.2 (`26B123`) firmware (`DCP_FIRMWARE_V_27_0`). Carries open upstream PR [aurora-silicon/linux#3768](https://github.com/aurora-silicon/linux/pull/3768) (head `a57f97381dc5`, Diljit Singh) rebased onto `db6da7821954`, plus `.afk_name_fallback = true` on `apple_dcp_hw_t6041` in `drivers/gpu/drm/apple/dcp.c` (and the `afk.c` comment update): adds `hw.afk_name_fallback` to `struct apple_dcp_hw_data` (`dcp-internal.h`), lets `afk_recv_handle_init()` (`afk.c`) fall back to the announced service name on `-ENOENT` in firmware 27 when `hw.afk_name_fallback` is set, preserves non-`-ENOENT` parse errors (`-EINVAL`) in `parse_epic_service_init()` (`parser.c`), opts in `apple_dcp_hw_t6030` and `apple_dcp_hw_t6041`, and updates `tools/asahi/dcpext26-startup-tests.py` and `tools/testing/selftests/drivers/gpu/apple-dcp/{boot,edid}.py`. Apply with `git apply` or `git am`; passes `scripts/checkpatch.pl --strict --no-tree` with 0 errors/warnings/checks. Once `#3768` merges upstream, the `aurora-silicon/linux` follow-up PR needs only the 1-line `.afk_name_fallback = true` on `apple_dcp_hw_t6041` (and comment update); until `#3768` merges, carry this full patch. Compiled into `linux-aurora 7.3.0.aurora1-3.1` (`appledrm.ko` `.rodata` `apple_dcp_hw_t6041` byte offset 85 `afk_name_fallback = 1`, `afk_recv_handle_init` loading `dcp` offset `733`). Verify on a running Mac with `bash tools/dcp-afk-check.sh --device 402e00000.dcp --require-system` and host tests `bash tools/tests/dcp-afk-check-test.sh` (OMS-59, JOURNEY 9.104) |
| `linux-t6041-gpu-thermal-sustainable-power.patch` | aurora-silicon/linux | `db6da7821954eb92abce57b2ade4e2e31f4d3af5` (main, 2026-12-02, "Merge pull request #3814") | Adds `sustainable-power = <48000>;` to `gpu0-thermal`..`gpu3-thermal` in `arch/arm64/boot/dts/apple/t6041-j614c-j616c.dtsi` (matching `cpu-die-thermal`'s J614c-measured 48 W CPU budget in the same file, mirroring `t6040-gpu-thermal.dtsi` where all GPU zones share `cpu-die-thermal`'s `sustainable-power` because their `cooling-maps` shed CPU power while the GPU firmware self-limits from 101 °C). Fixes the four boot warnings (`thermal thermal_zone18..21: power_allocator: sustainable_power will be estimated`), initializes PID gains (`k_po=4468`, `k_pu=8936`, `k_i=893`) at bind instead of `0`/`0`/`1`, and avoids `estimate_sustainable_power()` collapsing the CPU budget to ~5.69 W (14-core) / ~6.77 W (16-core) once a GPU sensor crosses 90 °C. A `git format-patch` commit with Allan's `Signed-off-by`; apply with `git apply` or `git am`. Passes `scripts/checkpatch.pl --strict --no-tree` (0 errors, 0 warnings, 0 checks) and `cpp`+`dtc` on both `t6041-j616c.dtb` and `t6041-j614c.dtb` (only change in both DTBs is `sustainable-power = <0xbb80>` on `gpu0..3-thermal`). Not yet sent upstream; verify on a running Mac with `bash tools/early-drm-thermal-check.sh --allow-xr24-fbdev-warn --require-gpu-zones` and host tests `bash tools/tests/early-drm-thermal-check-test.sh` (OMS-69, JOURNEY 9.106) |
| `omarchy-lock-fingerprint-scanning.patch` | omacom/omarchy | `b20d7876f5ec6a45d18b9e4383dc4b6d9e8492ab` (quattro, 2026-11-19, "Keep colors in terminal windows an agent opens (#19507)") | The lock screen shows the fingerprint reader matching a finger: the icon pulses and the field says "Checking…" while fprintd reports a finger on the reader, the icon turns red for a finger it rejects, and a finger on the reader holds the idle blank (OMS-36, JOURNEY 9.48 to 9.50); sent upstream as [omacom/omarchy#19537](https://github.com/omacom/omarchy/pull/19537) |
| `omarchy-mac-boot-growfs-luks.patch` | omacom/omarchy-mac-pkgs | `05b30d24712bd075574d02b4772c684d75b2e461` (main, 2026-12-02, "Merge pull request #227 from IronsideXXVI/j604-hdr-defaults") | Stops `systemd-growfs-root.service` from logging `crypt_resize() of /dev/nvme0n1p6 failed: Operation not permitted` (`PRIORITY=3`, `EPERM`) on every boot of a LUKS2-encrypted Omarchy Mac: in `omarchy-mac-boot/files/usr/lib/omarchy/initcpio/omarchy-mac-encrypt`, grows btrfs (`btrfs filesystem resize max "$ROOT_MNT"`) right after `cryptsetup resize` expands `/dev/mapper/root` and removes `x-systemd.growfs` from `/` in `/etc/fstab` before `switch-root`; in `omarchy-mac-boot/lib/factory-reset.sh`, drops `x-systemd.growfs` from the cloned `@factory` root's `/etc/fstab` during encrypted `stage_reset_unlock()` while leaving unencrypted (`encrypt=0`) resets and installs intact; in `omarchy-mac-boot/bin/omarchy-mac-snapshot-check`, ignores `x-systemd.growfs` in `fstab_root()` so already-installed Macs that clean `/etc/fstab` can still restore earlier snapshots; updates `mac-manual/content/10-boot.md` and `omarchy-mac-boot/test/{mac-encrypt,mac-reset,snapshot-check}-test.sh`. Plain `git diff` against `05b30d24`; the three runtime files also apply cleanly to installed `omarchy-mac-boot 20261129-3`. Not yet sent upstream; verify on a running Mac with `bash tools/growfs-luks-check.sh --require-luks` and host tests `bash tools/tests/growfs-luks-check-test.sh` (OMS-68, JOURNEY 9.110) |
| `omarchy-mac-pkgs-stale-modprobe.patch` | omacom/omarchy-mac-pkgs | `a9934031fb0854be2f2081a9b18911760e3af7be` (main, 2026-12-06, "Wait only for the replayed input events before the passphrase prompt (#133)") | Eliminates stale Linux 7.3+ modprobe parameters (`appledrm: unknown parameter 'show_notch' ignored`, `apple_sep: unknown parameter 'xart_writes' ignored`, `apple_sep: unknown parameter 'provision_keybag' ignored`) without regressing Asahi 6.x or pre-`#2591` kernels: replaces static `omarchy-mac/vendor/modprobe.d/asahi-notch.conf` with `omarchy-mac/lib/notch-modprobe-sync` and pre-mkinitcpio pacman hooks (`85-omarchy-mac-notch-modprobe.hook`, `85-omarchy-mac-notch-modprobe-remove.hook`) that manage `/etc/modprobe.d/asahi-notch.conf` only when an installed `appledrm` module declares `show_notch` (and leave owner edits and symlinks alone); adds `omarchy-mac/lib/touchid-options` and `91-omarchy-mac-touchid-options.hook` called by `touchid-enable`, `enable-fingerprint`, and `omarchy-mac-setup-system` so `/etc/modprobe.d/omarchy-mac-touchid.conf` carries only parameters the installed `apple_sep` module declares (`xart_guard=1` on J616c on post-`aurora-silicon/linux#2591` kernels, no file on non-J616c, while retaining `xart_writes=1 provision_keybag=1` on older kernels); updates `omarchy-mac/README.md`, `mac-manual/content/11-on-disk.md`, `omarchy-mac/test/notch-modprobe-test.sh`, and `omarchy-mac/test/touchid-consent-test.sh`. Plain `git diff` against `a993403`; passes `.github/scripts/check-scope`, `.github/scripts/check-architecture-gates`, and full `omarchy-mac/test/all`. Not yet sent upstream; verify on a running Mac with `bash tools/modprobe-params-check.sh --require-notch-shown` and host tests `bash tools/tests/modprobe-params-check-test.sh` (OMS-62, JOURNEY 9.111) |
| `omarchy-mac-pkgs-touchid-rearm-pam.patch` | omacom/omarchy-mac-pkgs | `05b30d24712bd075574d02b4772c684d75b2e461` (main, 2026-12-02, "Merge pull request #227 from IronsideXXVI/j604-hdr-defaults") | Extends `omarchy-mac/lib/touchid-pam` from `sudo` and `polkit-1` (`auth include system-auth`) to cover local root login stacks `/etc/pam.d/greetd` (serving `omarchy-login` and `greetd-greeter`) and `/etc/pam.d/login` straight after their single trailing `auth include system-local-login`, so logging in with a password after a persistent Touch ID lockout reboot re-arms Touch ID immediately against Omarchy's root-only `aurora-touchid-rearm` helper without touching `system-auth` or exposing remote `sshd` logins; checks `omarchy-login` and `greetd-greeter` wrappers so a trailing auth factor withdraws `greetd`'s block, updates `omarchy-mac-touchid-pam.service`, `omarchy-mac/README.md`, and `mac-manual/content/04-security.md`, and extends `omarchy-mac/test/touchid-pam-test.sh` and `test/integration/touchid-pam-test.sh`. Plain `git diff` against `05b30d24`; passes `.github/scripts/check-scope`, `.github/scripts/check-architecture-gates`, `omarchy-mac/test/all`, and `test/integration/touchid-pam-test.sh`. Merged upstream as [omacom/omarchy-mac-pkgs#249](https://github.com/omacom/omarchy-mac-pkgs/pull/249); verify with `bash tools/touchid-rearm-check.sh --require-login-stacks` and `bash tools/tests/touchid-rearm-check-test.sh` (OMS-40, JOURNEY 9.49, 9.112) |
| `omarchy-m-test-kbd-backlight-name.patch` | omacom/omarchy-maclab | `d868832dff392154180678f827ac497d38e3ad7f` (main, v0.2.3, "Merge pull request #64 from omacom/fix/lend-stage-umask-noexec") | Fixes `omarchy-m-test` missing prefixed keyboard-backlight LEDs (`apple::kbd_backlight` on J616c/M4, `white:kbd_backlight` on M3 Pro/Max) in `input.keyboard-light-follows-room` and `input.auto-keyboard-light`: updates `cli/omarchy_m_test/display.py` with `keyboard_light_device()` (preferring exact `kbd_backlight` and falling back to `*kbd_backlight*` `leds`) and extends `_keyboard_auto()` in `cli/omarchy_m_test/scripts.py` (leaving vendored `vendor/omarchy-mac/apple-display-check.sh` untouched) so when `apple-display-check.sh` skips the ALS keyboard checks due to its hardcoded `/sys/class/leds/kbd_backlight` test on a Mac with a prefixed `*kbd_backlight*` LED, `omarchy-m-test` still checks `omarchy-brightness-keyboard-auto` (`--available` and `systemctl --user is-active`) or notes the missing tool while leaving MacBook Neo / desktop Macs skipped and adding zero host calls on M1/M2; adds 5 tests across `cli/tests/test_audio_display.py` and `cli/tests/test_core_checks.py`. Plain `git diff` against `d868832`; passes all `cli` unit tests and live read-only J616c verification. Not yet sent upstream (OMS-66, JOURNEY 9.113) |
| `omarchy-m-test-h264-encode-nv12.patch` | omacom/omarchy-maclab | `d868832dff392154180678f827ac497d38e3ad7f` (main, v0.2.3, "Merge pull request #64 from omacom/fix/lend-stage-umask-noexec") | Fixes `benchmark.h264-encode` failing with `ffmpeg` exit `234` (`Encoder requires nv12 pixel format.`, `Conversion failed!`) on `apple-ave` V4L2 M2M: adds `"-pix_fmt", "nv12"` to `ENCODE_ARGV` in `cli/omarchy_m_test/engines.py` (matching `benchmarks.py`'s `clip_argv` option placement and `drivers/media/platform/apple/ave/ave-v4l2.c`, whose OUTPUT queue accepts only `V4L2_PIX_FMT_NV12` for H.264, never `testsrc2`'s default `yuv420p`) and adds 3 regression tests in `cli/tests/test_engines.py` (`EncodeTest`) covering `ENCODE_ARGV` `-pix_fmt nv12`, realistic `apple-ave` score/schema validation, and exit `234` rejection. Plain `git diff` against `d868832` (the `engines.py` hunk also applies cleanly to installed `omarchy-m-test 0.2.0`); passes `cli/scripts/check_boundary.py`, 42/42 `test_engines`, 976/976 standalone `cli` unit tests, and live J616c `benchmark.h264-encode` (`PASS`, 150 frames in `0.70 s`, `213 fps`). Merged upstream as [omacom/omarchy-maclab#71](https://github.com/omacom/omarchy-maclab/pull/71); verify with `bash tools/ave-encode-check.sh` and `bash tools/tests/ave-encode-check-test.sh` (OMS-63, JOURNEY 9.114) |
| `omarchy-m-test-gpu-benchmark-ac.patch` | omacom/omarchy-maclab | `d868832dff392154180678f827ac497d38e3ad7f` (main, v0.2.3, "Merge pull request #64 from omacom/fix/lend-stage-umask-noexec") | Fixes `lab test --gpu-benchmark` failing with opaque exit `4` (`Benchmark result failed its privacy/schema boundary`) on battery and AC, adds fail-fast AC preflight with a clear plug-in message, and preserves desktop Macs: syncs `cli/omarchy_m_test/gpu_native/report.schema.json` `tool.name` with `schema/gpu-benchmark-v1.schema.json` (`"enum": ["omarchy-m-test", "lab"]`, fixing the stale `"const": "omarchy-m-test"` that rejected every `LAB_TEST=1` run and `--gpu-compare` document), adds `read_ac()` in `cli/omarchy_m_test/gpu_native/launcher.py` (ignoring `scope=Device` peripheral batteries, treating `Mains` as authoritative over idle USB-C ports, confirming desktop Macs `Mac mini`/`Mac Studio`/`iMac`/`Mac Pro` without a system battery as `ac="online"`, while failing closed on laptops and unknown models), refuses `ac in ("offline", "unknown")` before launching any benchmark workload in `cli/omarchy_m_test/gpu_benchmark.py` with exit `2` and an explicit AC power message, surfaces concrete schema paths (up to 5 lines) and per-case non-pass reasons, and adds 9 regression tests in `cli/tests/test_gpu_benchmark.py`. Plain `git diff` against `d868832` (runtime hunks also apply cleanly to installed `omarchy-m-test 0.2.0` and unpacked `lab test 0.2.3`); stacks cleanly in any order with OMS-62, OMS-66, and OMS-63 patches; passes `cli/scripts/check_boundary.py`, 29/29 `test_gpu_benchmark`, 982/982 standalone (996/996 stacked) `cli` unit tests. Not yet sent upstream; verify with `bash tools/gpu-bench-ac-check.sh` and `bash tools/tests/gpu-bench-ac-check-test.sh` (OMS-64, JOURNEY 9.115) |
| `omarchy-m-test-gpu-mlx-venv.patch` | omacom/omarchy-maclab | `d868832dff392154180678f827ac497d38e3ad7f` (main, v0.2.3, "Merge pull request #64 from omacom/fix/lend-stage-umask-noexec") | Fixes `gpu.mlx` skipping on Omarchy Macs where `omarchy-mlx` installs MLX in `/usr/lib/omarchy-mlx/venv/bin/python` rather than system `python3`: splits `_mlx_with()` out of `_mlx()` in `cli/omarchy_m_test/compute.py` so `gpu.mlx` keeps probing `python3 -I -c` first (zero extra host calls when `mlx` is installed globally, and never masking a broken/crashing/hung system `mlx` install), then falls back to `/usr/lib/omarchy-mlx/venv/bin/python -I -c` when `python3` is absent or lacks `mlx`; adds `"vulkan-aurora"`, `"omarchy-mlx"`, and `"omarchy-mlx-vulkan"` to `PACKAGES`; updates the skip wording; and adds 5 regression tests in `cli/tests/test_compute.py`. Plain `git diff` against `d868832` (runtime hunk also applies cleanly to installed `omarchy-m-test 0.2.0` and unpacked `lab test 0.2.3`); passes `cli/scripts/check_boundary.py`, 55/55 `test_compute`, 978/978 standalone `cli` unit tests, and live J616c `gpu.mlx` (`PASS`, `Device(gpu, 0)`, sum `2097152`). Merged upstream as [omacom/omarchy-maclab#73](https://github.com/omacom/omarchy-maclab/pull/73); verify with `bash tools/mlx-vulkan-check.sh` and `bash tools/tests/mlx-vulkan-check-test.sh` (OMS-71, JOURNEY 9.117) |
| `omarchy-mlx-vulkan-gpu-cores.patch` | joshuaswarren/omarchy-mlx | `db7a2c75f17011dfced2eef06f0cf24d62dc34c5` (main, 2026-12-02, "ane: declare driver_identity before DigestCacheKey uses it (#1591)") | Fixes `mx.device_info()["gpu_cores"]` over-reporting top-bin core counts (`40` instead of `32` on the binned 32-core M4 Max J616c, `38` instead of `30` on binned M2 Max, etc.): queries `VK_AMD_shader_core_properties2::activeComputeUnitCount` into `CapabilityReport::shader_core_count` during physical-device discovery (`overlay/mlx/backend/omarchy/device.h`, `device.cpp`) — which Aurora's Borealis driver already exposes from `agx_get_num_cores()` / kernel `core_masks` (`32` verified live on J616c) — and resolves `gpu_cores` in `overlay/mlx/backend/omarchy/device_info.cpp` via `resolve_gpu_cores()` (preferring the live Vulkan active compute-unit count while preserving `kChipIdTable` fallback when `shader_core_count == 0` or under `caps.simulated`, and keeping unknown chips omitted), plus unit tests in `overlay/tests/omarchy/test_device_info_real_values.cpp`. Plain `git diff` against `db7a2c75`; applies cleanly forward and reverse; `device.cpp` and `device_info.cpp` pass `g++ -std=c++20 -fsyntax-only` and live C++20 `libvulkan.so.1` verification (`activeComputeUnitCount=32 -> resolve_gpu_cores(32, 40)=32`). Merged upstream as [joshuaswarren/omarchy-mlx#1650](https://github.com/joshuaswarren/omarchy-mlx/pull/1650) (OMS-71, JOURNEY 9.117) |
| `omarchy-m-test-hardware-drivers-t6041.patch` | omacom/omarchy-maclab | `d868832dff392154180678f827ac497d38e3ad7f` (main, v0.2.3, "Merge pull request #64 from omacom/fix/lend-stage-umask-noexec") | Fixes `hardware.drivers` false failure on Linux 7.3+ T6041 (14 intentionally unbound nodes on the 36 GiB J616c reported as `unknown hardware`): adds `"apple,cluster-pwrgate"` (`early_initcall` in `apple-cluster-pwrgate.c`) and `"cache"` (root DT L2 cache descriptor nodes consumed by `cacheinfo.c`) to `UNBOUND_BY_DESIGN`, widens `UNBOUND_BY_DESIGN_PATTERN` to `apple,t[0-9]{4}-(cluster-cpufreq|cluster-pwrgate|display-power)` (`apple-dcp` phandle descriptors), and marks non-deferred unbound `apple,t8103-pmgr-pwrstate`/`apple,pmgr-pwrstate` nodes with DT property `apple,auto-managed` and without `apple,always-on` as `by_design` (matching `pmgr-pwrstate.c:1063-1071`, which returns `-ENODEV` for fused-off DRAM channels `dcs_24`..`dcs_31` on the binned 36 GiB J616c die) while keeping `apple,always-on`, deferred, and non-auto-managed PMGR domains failing. Zero extra host calls on M1/M2 golden recordings; stacks cleanly forward and reverse with all four earlier `omarchy-m-test` patches; passes `cli/scripts/check_boundary.py`, 974/974 standalone (1009/1009 stacked) `cli` unit tests, and live J616c `hardware.drivers` (`PASS`, `300 claimed, 19 by design, 0 unclaimed`). Not yet sent upstream (JOURNEY 9.120) |
| `linux-t6041-sleep-wake-auto-apcie.patch` | aurora-silicon/linux | `403bd959de3818734301c445d1b524a853caa348` (main, 2026-12-07, "Merge pull request #4998 from aurora-silicon/feat/t8122-j613-wowlan-deep") | Fixes the deterministic T6041 deep sleep #2 hang in `410000000.iommu` (`pcie_dart`) caused by hardware auto-PM clock-gating `ps_apcie_sys_gp` to `ACTUAL=4` (`TARGET=f`) after wake #1: adds `PS_BUSY`, `t6041_ps_clear_auto()` (returning poll status), and `t6041_apcie_wake_auto()` (recording wake timeouts in `apcie_wake_late`, warned in `t6041_sleep_end()`) in `drivers/soc/apple/t6041-sleep.c`, wakes active APCIe domains in parent-before-child order in `t6041_save()` after `s->ps_pre[]` and before `s->gp_saved`, and defensively wakes `apcie_gp` and `apcie_sys_gp` in `t6041_gp_pcie_clk()` (reporting wake failures via `late`); plus compiled host tests in `tools/asahi/t6041-sleep-apcie-auto-tests.{c,py}` registered in `tools/asahi/run-host-tests.py` (7/7 passing: control, `--ref 403bd959de38`, and 5 mutations). Equivalent driver change hardware-verified 7/7 deep sleeps in `linux-aurora 7.3.0.aurora1-4.5`; exact-head `e80cc2dc2c71` is host-tested only (J616c row pending). Plain `git diff` against `403bd959de38`; sent upstream as [aurora-silicon/linux#5004](https://github.com/aurora-silicon/linux/pull/5004) (`e80cc2dc2c71`); overlaps open PR 4741 (`d91a8dd583`, `void t6041_ps_clear_auto()`, see detail section below), so rebase whichever merges second (OMS-77, JOURNEY 9.118) |

## omarchy-mac-boot-aurora.patch

Where `/usr/bin/update-m1n1` is Aurora's (asahi-scripts with `bootchain.py`), the boot check asks `bootchain_arch.py` for its plan, the step `update-m1n1 --check` runs, and compares the image with the ESP: `m1n1/boot-ctxr.bin` on a Mach-O aura Stage 1. It passes an armed or running Stage 2 trial of exactly that image, reports a stale, fallen-back or orphaned one, and fails when `M1N1_UPDATE_DISABLED` is set. The stock asahi path is unchanged. It adds `omarchy-mac-boot/lib/aurora-stage2.sh` and `aurora-stage2.py`, tests in `test/apple-silicon-boot-check-test.sh`, and asahi-scripts 20261023-9's `update-m1n1`, `bootchain.py` and `bootchain_arch.py`, unchanged, as test fixtures. The package README and the Mac manual (`10-boot.md`) describe it.

It does not apply to `7e50e93`, the commit omarchy-mac-boot 20261104-1 (on the installed Mac) was built from: #110 later changed the ESP mount code the patch moves into functions.

Apply and test it the way the repository's CI does (`.github/workflows/tests.yml`), as a non-root user in an Arch container with `dtc` and `python`:

```
git clone https://github.com/omacom/omarchy-mac-pkgs && cd omarchy-mac-pkgs
git checkout 28abebee14de05c35a2caa8dd257d056d15a641e
git apply /path/to/aurora-m4/patches/omarchy-mac-boot-aurora.patch
docker run -d --init --name arch -v "$PWD/..:/work" -w /work/omarchy-mac-pkgs \
  archlinux:base-devel@sha256:8745817f349ed24373341ddb92776209eeec3f0364ea48f7f645ac5800d30a50 sleep infinity
docker exec arch pacman -Syu --noconfirm --needed git python dtc shellcheck libarchive bc jq
docker exec arch useradd --create-home --uid "$(id -u)" tester
docker exec -u tester -e HOME=/home/tester arch omarchy-mac-boot/test/all
```

`OMARCHY_TEST_RUNTIME=/work/runtime`, with a checkout of the runtime `test/integration/runtime` pins (omacom/omarchy `81fd2d23ca6e3462183a4dc8360de3113fa8d80c`), also runs the one test that otherwise skips.

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git diff 28abebee14de05c35a2caa8dd257d056d15a641e HEAD > patches/omarchy-mac-boot-aurora.patch`.

## omarchy-lock-fingerprint-scanning.patch

Omarchy 4 locks with omarchy-shell's Quickshell lock screen (`shell/plugins/lock`), and a fingerprint unlock runs through `pam_fprintd`, which says nothing between the finger landing and the verdict. On a match-on-chip reader (a Mac's Touch ID, matched by the Secure Enclave) that gap is long enough to read as "nothing happened". fprintd does publish the reader's finger status, as the `finger-present` property of its device over D-Bus, and Aurora's libfprint driver reports it the moment the enclave says "hold still".

The patch has the lock service watch fprintd while the session is locked with a reader enrolled and the displays on, through `gdbus monitor --system --dest net.reactivated.Fprint` (Quickshell has no D-Bus client; gdbus is GLib's, which Quickshell depends on, and flushes each line). A finger reported during the lock's own attempt, with the watch on, sets `fingerprintScanning`; the finger leaving, a rejection, the attempt settling, an unlock, a blank or a 5 s bound clears it. The lock view then shows the existing "Checking…" text in the field and pulses the fingerprint icon's opacity, off under `omarchy toggle animations` (the icon's brighter colour stands alone there). So the feedback lasts as long as the driver reports the finger: whether that reaches the verdict, or ends when the capture does, is the driver's timing, which the Mac trial in JOURNEY 9.48 measures. A finger the reader rejects turns the icon red for a moment and dips it once (JOURNEY 9.49), where before only the final lockout showed. The lock learns of it from pam_fprintd's error message in its own PAM conversation, sent for a no-match and for the reader's asks to scan again, not from the monitor, which hears every program using the reader (JOURNEY 9.51); each rejection dips again, even while the last one's red is still up. A finger on the reader, or a rejection's moment, holds the lock's 5 s idle blank as a password check does, and a fresh run-up starts when it ends (JOURNEY 9.50); a touch on an already dark panel still doesn't wake it, since blanking stops the watch. The area's three existing tests grow: `lock-fingerprint-retry-test.sh` checks the line parser in node, `lock-fingerprint-service-test.sh` runs a second fixture on the service and its monitor process, with `gdbus` and `fprintd-list` stubbed so it stays off the test machine's system bus, and `lock-fingerprint-indicator-test.sh`'s fixture checks the view and the pulse.

Apply and test it under a Hyprland session with `quickshell`, `node` and `jq` (the fixture needs a compositor; the suite skips it otherwise):

```
git clone https://github.com/omacom/omarchy && cd omarchy
git checkout b20d7876f5ec6a45d18b9e4383dc4b6d9e8492ab
git apply /path/to/aurora-m4/patches/omarchy-lock-fingerprint-scanning.patch
bash test/shell.d/lock-fingerprint-service-test.sh
bash test/shell.d/lock-fingerprint-indicator-test.sh
bash test/shell.d/lock-fingerprint-retry-test.sh
```

To try it on an installed Omarchy without rebuilding, apply the patch's `shell/plugins/lock` part over the installed tree, `$OMARCHY_PATH` (`/usr/share/omarchy` from the `omarchy-dev` package, as on the Mac; `~/.local/share/omarchy` for a `omarchy dev link` checkout; `git apply` works outside a repository), and run `omarchy-restart-shell` from an unlocked session; JOURNEY 9.48 has the block for the Mac, with the check that the installed files are upstream's, the backup and the way back. The next package upgrade or `omarchy update` puts upstream's files back.

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git diff b20d7876f5ec6a45d18b9e4383dc4b6d9e8492ab HEAD > patches/omarchy-lock-fingerprint-scanning.patch`.
## omarchy-mac-boot-growfs-luks.patch

The Omarchy Mac image builder (`omacom/omarchy-mac-installer`, `image-builder/bin/build-mac-image`, `write_fstab()`) ships `x-systemd.growfs` on `/` in `/etc/fstab` (and `image-builder/bin/mac-image-check` pins that exact row) so the compact `root.img` btrfs filesystem expands to fill the user's GPT partition on first boot. On an unencrypted (`encrypt=0`) install, `systemd-growfs-root.service` grows plaintext btrfs cleanly. On an encrypted (`encrypt=1`, default) install, `omarchy-mac-encrypt` expands the LUKS2 volume via `cryptsetup resize` with the throwaway key in the initramfs, but previously left btrfs expansion and `x-systemd.growfs` in `/etc/fstab` for `systemd-growfs-root.service` on every boot.

In `systemd` 262.2 (`src/growfs/growfs.c`, `resize_crypt_luks_device()`), `systemd-growfs` resolves the dm-crypt slave (`/dev/nvme0n1p6`), calls `crypt_init()` and `crypt_load()`, and calls `crypt_resize(cd, main_devpath, 0)` without unlocking a keyslot (`cd->key_in_keyring == 0`). In `libcryptsetup` 2.8.9 (`lib/setup.c`, `crypt_resize()`), an active keyring-backed LUKS2 mapping (`CRYPT_ACTIVATE_KEYRING_KEY`) hits `if ((dmdq.flags & CRYPT_ACTIVATE_KEYRING_KEY) && !crypt_key_in_keyring(cd)) return -EPERM;` **before** the `if (new_size == dmdq.size)` no-op check, so `systemd-growfs` logs `PRIORITY=3` (`LOG_ERR`) `crypt_resize() of /dev/nvme0n1p6 failed: Operation not permitted` on every single boot even when `/dev/mapper/root` is already at 100% of the partition minus the 16 MiB LUKS2 header (observed on 22 of 22 retained boots on the J616c).

The patch fixes the entire encrypted lifecycle in `omacom/omarchy-mac-pkgs` (`omarchy-mac-boot`) while keeping the unencrypted image contract (`build-mac-image` / `mac-image-check` / `encrypt=0`) intact:

- `omarchy-mac-boot/files/usr/lib/omarchy/initcpio/omarchy-mac-encrypt`: right after `omarchy_mac_encrypt_resize_luks` and `omarchy_mac_encrypt_mount_opened` in `omarchy_mac_encrypt_finish()`, grows btrfs to fill the resized LUKS2 mapping (`btrfs filesystem resize max "$ROOT_MNT"`) and removes `x-systemd.growfs` from `/` in `$ROOT_MNT/etc/fstab` (using only initramfs-bundled binaries `btrfs`, `awk`, `chmod`, `sync`, `mv`, `rm`; preserving column spacing, comments, non-root mounts, and falling back to `defaults` if `x-systemd.growfs` was the sole option). Zero `crypt_resize()` `EPERM` errors from boot 1 onward, and the chroot UKI/initramfs rebuild runs with full partition free space.
- `omarchy-mac-boot/lib/factory-reset.sh`: strips `x-systemd.growfs` from `/` in the cloned `@factory` root's `/etc/fstab` inside `stage_reset_unlock()` (encrypted resets only, since `@factory` was snapshotted before first-boot encryption while the btrfs extent is already full size); unencrypted resets leave `x-systemd.growfs` untouched.
- `omarchy-mac-boot/bin/omarchy-mac-snapshot-check`: normalizes `x-systemd.growfs` out of `$4` in `fstab_root()` so already-installed encrypted Macs that remove `x-systemd.growfs` from `/etc/fstab` can still restore snapshots taken beforehand, while still refusing any real device, fstype, `subvol=`, or option mismatch.
- Updates `mac-manual/content/10-boot.md` and `omarchy-mac-boot/test/{mac-encrypt,mac-reset,snapshot-check}-test.sh`.

Apply and test against `omacom/omarchy-mac-pkgs` (`main`):

```
git clone https://github.com/omacom/omarchy-mac-pkgs && cd omarchy-mac-pkgs
git checkout 05b30d24712bd075574d02b4772c684d75b2e461
git apply /path/to/omarchy-m4/patches/omarchy-mac-boot-growfs-luks.patch
bash .github/scripts/check-scope
bash .github/scripts/check-architecture-gates
bash omarchy-mac-boot/test/mac-encrypt-test.sh
bash omarchy-mac-boot/test/mac-reset-test.sh
bash omarchy-mac-boot/test/snapshot-check-test.sh
```

Not part of `tools/derive-j616c-image`: the derived image is an unencrypted compact `root.img` (`mac-image-check` pins `x-systemd.growfs` in `/etc/fstab` and `encrypt=0` installs need it on first boot), while `omarchy-mac-encrypt`, `factory-reset.sh`, and `omarchy-mac-snapshot-check` are owned by `omarchy-mac-boot` (`omacom/omarchy-mac-pkgs`), so the fix reaches fresh installs through upstream `omacom/omarchy-mac-pkgs`.

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff 05b30d24712bd075574d02b4772c684d75b2e461 HEAD > patches/omarchy-mac-boot-growfs-luks.patch`.

## omarchy-mac-pkgs-stale-modprobe.patch

On Linux 7.3+ Aurora kernels (`aurora-silicon/linux` `main`, including J616c `7.3.0.aurora1-2.3` and staged `3.1`, plus `omacom/linux-aurora` `carry/aurora-7.3.0-4` for `apple_sep`), two groups of modprobe parameters previously written by `omarchy-mac` no longer exist:

1. `appledrm` (`drivers/gpu/drm/apple/dcp.c`, `dcp-notch.h`) removed `module_param(show_notch, ...)` and replaced it with runtime notch geometry initialized from `aura`'s `/chosen/asahi,show-notch=1` (`dcp_boot_show_notch()`) and controlled at runtime through the `"notch"` DRM connector property (`hidden=0`, `shown=1`) and `/sys/class/drm/card*-eDP-*/notch` (`shown` / `hidden`). Shipping a static `/usr/lib/modprobe.d/asahi-notch.conf` (`options appledrm show_notch=1`) causes `appledrm: unknown parameter 'show_notch' ignored` on every boot (baked into the initramfs by `mkinitcpio`'s `modconf` hook), while simply deleting it would regress Asahi 6.x and older `linux-aurora` kernels (`7.1.x` and `7.3.0.aurora4-1` with older m1n1) that still declare `show_notch`.
2. `apple_sep` (`drivers/soc/apple/sep.rs`, since `aurora-silicon/linux#2591` and already in `omacom/linux-aurora` `7.3.0.aurora4-1`) removed `xart_writes` and `provision_keybag` (SEP writes are always on outside initrd `keystore_only`), leaving `xart_guard` as a valid parameter. Unconditionally writing `options apple_sep xart_writes=1 provision_keybag=1` in `touchid-enable` and `enable-fingerprint` causes `apple_sep: unknown parameter 'xart_writes' ignored` and `apple_sep: unknown parameter 'provision_keybag' ignored` on every boot.

The patch makes `omarchy-mac` inspect the installed kernel's declared parameters instead of emitting stale options, with zero regression on older 6.x / pre-`#2591` Macs:

- Removes static `omarchy-mac/vendor/modprobe.d/asahi-notch.conf` and adds `omarchy-mac/lib/notch-modprobe-sync` plus pacman hooks `85-omarchy-mac-notch-modprobe.hook` (sorting ahead of `90-mkinitcpio-*`) and `85-omarchy-mac-notch-modprobe-remove.hook`, plus a call from `omarchy-mac-setup-system`. When an installed `appledrm` module declares `show_notch`, it writes a package-managed `/etc/modprobe.d/asahi-notch.conf`; when no installed `appledrm` declares `show_notch`, it writes nothing and removes any earlier package-managed file before `mkinitcpio` rebuilds the initramfs. Administrator edits and `/dev/null` symlinks are never touched.
- Adds `omarchy-mac/lib/touchid-options` (`--print`, `--write`, `--sync`) and `91-omarchy-mac-touchid-options.hook`, called by `touchid-enable`, `enable-fingerprint`, and `omarchy-mac-setup-system`. Inspects `modinfo -F parm apple_sep` (falling back to `/sys/module/apple_sep/parameters`), emits `xart_writes=1` / `provision_keybag=1` only when declared, emits `xart_guard=1` on `apple,j616c` when declared, writes no file on post-`#2591` non-J616c Macs, and reconciles earlier package-generated `/etc/modprobe.d/omarchy-mac-touchid.conf` files without touching owner edits or symlinks.
- Updates `omarchy-mac/README.md`, `mac-manual/content/11-on-disk.md`, `omarchy-mac/test/notch-modprobe-test.sh`, and `omarchy-mac/test/touchid-consent-test.sh`.

Apply and test against `omacom/omarchy-mac-pkgs` (`main`):

```
git clone https://github.com/omacom/omarchy-mac-pkgs && cd omarchy-mac-pkgs
git checkout a9934031fb0854be2f2081a9b18911760e3af7be
git apply /path/to/omarchy-m4/patches/omarchy-mac-pkgs-stale-modprobe.patch
bash .github/scripts/check-scope
bash .github/scripts/check-architecture-gates
bash omarchy-mac/test/all
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff a9934031fb0854be2f2081a9b18911760e3af7be HEAD > patches/omarchy-mac-pkgs-stale-modprobe.patch`.

## omarchy-mac-pkgs-touchid-rearm-pam.patch

Since `omarchy-mac 0.2.12-1` (PR #168), `omarchy-mac/lib/touchid-pam` wires `-auth optional pam_aurora_touchid.so` after `auth include system-auth` in `/etc/pam.d/sudo` and `/etc/pam.d/polkit-1`, which run as UID `0` and satisfy Omarchy's root-only `aurora-touchid-rearm` helper. However, local login stacks — `/etc/pam.d/greetd` (included by `omarchy-login` for graphical login) and `/etc/pam.d/login` (VT console login) — also run as UID `0` and were left unwired, so a password login after a persistent Touch ID lockout reboot leaves Touch ID locked until the user runs `sudo` or a polkit prompt.

The patch extends `omarchy-mac/lib/touchid-pam` to manage `greetd` and `login` straight after their single trailing `auth include system-local-login` (alongside `sudo` and `polkit-1` after `auth include system-auth`), keeping `system-auth` and `sshd` (`system-remote-login`) untouched so remote SSH passwords never re-arm local Touch ID, `sudo`/`polkit-1` never invoke the module twice, and per-service trailing 2FA factors are never bypassed. For `greetd`, it also verifies that any present `omarchy-login` or `greetd-greeter` wrapper is a regular non-symlink file whose single trailing `auth` line is `auth include greetd` (withdrawing `greetd`'s block if a trailing factor is added). Verified with real `libpam 1.7.3` that `include` (unlike `substack`) propagates `system-auth`'s `pam_faillock.so authfail [default=die]` across `omarchy-login -> greetd -> system-local-login -> system-login -> system-auth`, so wrong passwords abort with `0` connections to the re-arm helper. Updates `omarchy-mac-touchid-pam.service`, `omarchy-mac/README.md`, `mac-manual/content/04-security.md`, `omarchy-mac/test/touchid-pam-test.sh`, and `test/integration/touchid-pam-test.sh`.

Apply and test against `omacom/omarchy-mac-pkgs` (`main`):

```
git clone https://github.com/omacom/omarchy-mac-pkgs && cd omarchy-mac-pkgs
git checkout 05b30d24712bd075574d02b4772c684d75b2e461
git apply /path/to/omarchy-m4/patches/omarchy-mac-pkgs-touchid-rearm-pam.patch
bash .github/scripts/check-scope
bash .github/scripts/check-architecture-gates
bash omarchy-mac/test/all
OMARCHY_TEST_RUNTIME=/path/to/omarchy bash test/integration/touchid-pam-test.sh
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff 05b30d24712bd075574d02b4772c684d75b2e461 HEAD > patches/omarchy-mac-pkgs-touchid-rearm-pam.patch`.

## omarchy-m-test-kbd-backlight-name.patch

On M3 Pro/Max (`white:kbd_backlight`) and M4 Max J616c (`apple::kbd_backlight`), the keyboard backlight LED name is prefixed rather than bare `kbd_backlight`. Two places in `omarchy-m-test` hardcoded bare `kbd_backlight`:

1. `cli/omarchy_m_test/display.py`: `KEYBOARD = "kbd_backlight"` checked `if KEYBOARD not in known:` and skipped `input.keyboard-light-follows-room` with `"no keyboard light (brightnessctl lists no kbd_backlight)"` even though `brightnessctl --list --machine-readable` listed `apple::kbd_backlight,leds,0,0%,255`.
2. `cli/omarchy_m_test/scripts.py` wrapping unmodified vendored `vendor/omarchy-mac/apple-display-check.sh`: line 88 of the vendored script checks `if [[ ! -e /sys/class/leds/kbd_backlight ]]`, mistaking J616c and M3 Pro/Max for a MacBook Neo without a keyboard backlight and omitting both `ALS and keyboard LED are available` and `the ALS keyboard loop runs`, so `input.auto-keyboard-light` returned `skip` (`apple-display-check reported nothing for 'the ALS keyboard loop runs'`) both before and after installing `omarchy-brightness-keyboard-auto`.

The patch fixes both without modifying vendored `vendor/omarchy-mac/apple-display-check.sh`:

- Adds `keyboard_light_device()` in `cli/omarchy_m_test/display.py` (preferring exact `kbd_backlight` `leds`, else sorted `*kbd_backlight*` `leds`) and passes the matched device name to `keyboard_light_now()`.
- Extends `_keyboard_auto()` in `cli/omarchy_m_test/scripts.py`: when `apple-display-check.sh` ran through the ALS lux line but omitted the keyboard checks, checks `/sys/class/leds` for any `*kbd_backlight*` LED. On Macs without one (MacBook Neo / desktop Macs), leaves the skip untouched; on Macs with a prefixed `*kbd_backlight*` LED, reports `KEYBOARD_AUTO_MISSING` when the tool is absent or runs `omarchy-brightness-keyboard-auto --available` and `systemctl --user is-active --quiet omarchy-brightness-keyboard-auto.service` when installed. Zero extra host calls on M1/M2 where `apple-display-check.sh` already emitted both lines.
- Adds 5 regression tests across `cli/tests/test_audio_display.py` and `cli/tests/test_core_checks.py`.

Apply and test against `omacom/omarchy-maclab` (`main`):

```
git clone https://github.com/omacom/omarchy-maclab && cd omarchy-maclab
git checkout d868832dff392154180678f827ac497d38e3ad7f
git apply /path/to/omarchy-m4/patches/omarchy-m-test-kbd-backlight-name.patch
cd cli && python3 -m unittest discover -s tests
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff d868832dff392154180678f827ac497d38e3ad7f HEAD > patches/omarchy-m-test-kbd-backlight-name.patch`.

## omarchy-m-test-h264-encode-nv12.patch

In `omacom/omarchy-maclab` (`cli/omarchy_m_test/engines.py`), `benchmark.h264-encode` runs `ffmpeg -nostdin -hide_banner -benchmark -f lavfi -i testsrc2=size=1920x1080:rate=30 -t 5 -c:v h264_v4l2m2m -f null -` without `-pix_fmt nv12`. `testsrc2` generates `yuv420p` frames, while the kernel's `apple-ave` V4L2 M2M stateful encoder (`drivers/media/platform/apple/ave/ave-v4l2.c`) accepts only single-buffer multiplanar `V4L2_PIX_FMT_NV12` for H.264 (`V4L2_PIX_FMT_P010` is accepted only for HEVC Main 10; neither `V4L2_PIX_FMT_YUV420` nor 2-buffer `V4L2_PIX_FMT_NV12M` is supported). During `VIDIOC_S_FMT`, `ave_fill_raw()` coerces the requested `yuv420p` format back to `NV12`, and FFmpeg's `v4l2_m2m_enc` wrapper rejects the mismatch (`requesting formats: output=NV12/yuv420p capture=H264/none`, `Encoder requires nv12 pixel format.`) with `AVERROR(EINVAL)` (shell exit `234`, `Conversion failed!`).

The patch adds `"-pix_fmt", "nv12"` to `ENCODE_ARGV` in `cli/omarchy_m_test/engines.py` (keeping `SUITE = 1`, which is shared with `benchmark.ane` and had no prior passing `apple-ave` runs) and adds three regression tests to `cli/tests/test_engines.py` (`EncodeTest`): asserting `-pix_fmt nv12` follows `-i` alongside `-c:v h264_v4l2m2m`, schema-validating a realistic `apple-ave` `nv12` run, and asserting exit `234` failure handling. All other `ffmpeg` callers in `omacom/omarchy-maclab` (`benchmarks.py`, `video.py`/`testcard/video-card.sh`, `camera.py`) either software-encode test clips with explicit `yuv420p` for VA-API decode or read `nv12` frames from `apple-isp`; `engines.py` is the only `v4l2m2m` encoder invocation. Stacks cleanly in any order with `patches/omarchy-m-test-display-notch-strip.patch` and `patches/omarchy-m-test-kbd-backlight-name.patch`.

Apply and test against `omacom/omarchy-maclab` (`main`):

```
git clone https://github.com/omacom/omarchy-maclab && cd omarchy-maclab
git checkout d868832dff392154180678f827ac497d38e3ad7f
git apply /path/to/omarchy-m4/patches/omarchy-m-test-h264-encode-nv12.patch
python3 cli/scripts/check_boundary.py
cd cli && python3 -m unittest discover -s tests -t .
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff d868832dff392154180678f827ac497d38e3ad7f HEAD > patches/omarchy-m-test-h264-encode-nv12.patch`.

## omarchy-m-test-gpu-benchmark-ac.patch

In `omacom/omarchy-maclab` (`d868832`, v0.2.3), running `lab test --gpu-benchmark` on battery exited `4` with the opaque error `"Benchmark result failed its privacy/schema boundary; nothing was signed, written or uploaded."`. Inspecting `cli/omarchy_m_test/gpu_benchmark.py`, `cli/omarchy_m_test/gpu_native/launcher.py`, and `cli/omarchy_m_test/gpu_native/report.schema.json` revealed three stacked bugs:

1. **Bundled GPU schema drift rejecting every `lab test --gpu-benchmark` (and `--gpu-compare`) run:** `lab test` sets `LAB_TEST=1`, so `TOOL_NAME = "lab"` and `gpu_benchmark.execute()` writes `"tool": {"name": "lab", ...}`. While `schema/gpu-benchmark-v1.schema.json` was updated to `"enum": ["omarchy-m-test", "lab"]`, the bundled copy `cli/omarchy_m_test/gpu_native/report.schema.json` read by `bundled.gpu_document_schema()` remained stuck at `"const": "omarchy-m-test"`. As a result, `gpu_schema.errors()` failed with `$.tool.name: must be 'omarchy-m-test'` on every `lab test --gpu-benchmark` run — turning a battery `guard-inconclusive` (`ac-not-confirmed`) stop into an opaque exit `4`, throwing away an entire multi-minute 65-run AC benchmark at the end with exit `4`, and rejecting `lab`-produced documents in `--gpu-compare`.
2. **No fail-fast AC preflight and opaque error/stop reporting:** `gpu_benchmark.cli()` never inspected `snapshot(host)` before launching the first control run, printed only `<workload>: guard-inconclusive` without `case['reason']` on stop, and hid concrete `gpu_schema.errors()` paths behind the generic privacy/schema boundary line.
3. **Desktop Mac AC misclassification in `launcher.py`:** `launcher.py:snapshot()` only globbed `/sys/class/power_supply/*/online`, returning `"unknown"` on a Mac mini / Mac Studio / iMac with no `online` files or `"offline"` when idle `tps6598x` USB-C port supplies reported `online=0`, causing `guard()` (`h['ac'] != 'online'`) and `cooled()` to refuse desktop Macs with `ac-not-confirmed`.

The patch fixes all three without touching the C/GLSL sources hashed by `gpu-benchmark-build.json`:

- Syncs `cli/omarchy_m_test/gpu_native/report.schema.json` `tool.name` to `"enum": ["omarchy-m-test", "lab"]`, making it byte-identical to `schema/gpu-benchmark-v1.schema.json`.
- Adds `read_ac()` in `cli/omarchy_m_test/gpu_native/launcher.py`: ignores `scope=Device` peripheral batteries (e.g. wireless mice/keyboards), treats `type=Mains` (`macsmc-ac`) as authoritative when present, falls back to external `online=1` for USB-PD-only systems, confirms desktop Macs (`Apple Mac mini`, `Apple Mac Studio`, `Apple iMac`, `Apple Mac Pro`) with no system battery (`present != 0`) as `ac="online"`, and fails closed (`offline`/`unknown`) on laptops (including early bring-up MacBooks lacking a battery driver) and desktop UPS systems.
- Adds pre-benchmark AC preflight in `cli/omarchy_m_test/gpu_benchmark.py` (`cli()` runs `identify(host)` and `snapshot(host)` after argument validation and the risk prompt, preserving zero host calls on decline): refuses `ac == "offline"` and `ac == "unknown"` with exit `2` and an explicit `"Plug in AC power and run again. Nothing ran."` message before launching any workload or `pacman` query; passes `machine` and `start` into `execute()` to avoid duplicate calls; prints up to 5 concrete `gpu_schema.errors()` paths (no raw values) if schema validation ever fails; and appends `(<reason>)` to non-passing case summary lines.
- Adds 9 regression tests in `cli/tests/test_gpu_benchmark.py` covering schema parity, `LAB_TEST=1` AC run + `--gpu-compare` + battery refusal, `--dry-run` on battery and AC, `unknown` AC preflight, mid-run stop reason printing, concrete schema-path reporting, and laptop/desktop `read_ac()` edge cases. Stacks cleanly in any order with `patches/omarchy-m-test-display-notch-strip.patch`, `patches/omarchy-m-test-kbd-backlight-name.patch`, and `patches/omarchy-m-test-h264-encode-nv12.patch`.

Apply and test against `omacom/omarchy-maclab` (`main`):

```
git clone https://github.com/omacom/omarchy-maclab && cd omarchy-maclab
git checkout d868832dff392154180678f827ac497d38e3ad7f
git apply /path/to/omarchy-m4/patches/omarchy-m-test-gpu-benchmark-ac.patch
python3 cli/scripts/check_boundary.py
cd cli && python3 -m unittest discover -s tests -t .
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff d868832dff392154180678f827ac497d38e3ad7f HEAD > patches/omarchy-m-test-gpu-benchmark-ac.patch`.

## omarchy-m-test-gpu-mlx-venv.patch

In `omacom/omarchy-maclab` (`d868832`, v0.2.3 — matching both unpacked `lab test 0.2.3` and standalone `omarchy-m-test 0.2.0`), `cli/omarchy_m_test/compute.py:_mlx()` only invokes `["python3", "-I", "-c", MLX_SCRIPT]`. On Omarchy Macs, the official `omarchy-mlx` package installs `mlx` inside its isolated virtual environment at `/usr/lib/omarchy-mlx/venv/bin/python` (wrapped by `/usr/bin/mlx-omarchy`) rather than in system Python site-packages, so `gpu.mlx` always skips with `MLX isn't installed for python3 (import mlx.core failed): the MLX op was not run`. In addition, `compute.py:PACKAGES` omitted the Arch package names `vulkan-aurora`, `omarchy-mlx`, and `omarchy-mlx-vulkan`.

The patch fixes both cleanly:

- Splits `_mlx_with(host, python)` out of `_mlx(host)` in `cli/omarchy_m_test/compute.py`, keeping `"python3"` first (zero extra host calls when `mlx` is installed globally, and never masking a broken/crashing/timed-out system `mlx` install) and falling back to `OMARCHY_MLX_PYTHON = "/usr/lib/omarchy-mlx/venv/bin/python"` under `-I` isolation when `python3` is absent (`126`/`127`) or cannot import `mlx` (`missing`).
- Adds `"vulkan-aurora"`, `"omarchy-mlx"`, and `"omarchy-mlx-vulkan"` to `PACKAGES` so `gpu.mlx` evidence records the installed Vulkan and MLX package versions.
- Adds 5 regression tests in `cli/tests/test_compute.py` covering `omarchy-mlx` venv fallback when `python3` lacks `mlx` or is absent, zero extra calls when `python3` has `mlx`, non-masking of broken system `mlx`, failing (not skipping) on broken/crashing/hung venv `mlx`, and `missing` reporting when `python3` is absent and the venv lacks `mlx`.
- Stacks cleanly forward (`62 -> 66 -> 63 -> 64 -> 67 -> 71`) and reverse with all five earlier `omarchy-m-test` patches.

Apply and test against `omacom/omarchy-maclab` (`main`):

```
git clone https://github.com/omacom/omarchy-maclab && cd omarchy-maclab
git checkout d868832dff392154180678f827ac497d38e3ad7f
git apply /path/to/omarchy-m4/patches/omarchy-m-test-gpu-mlx-venv.patch
python3 cli/scripts/check_boundary.py
cd cli && python3 -m unittest discover -s tests -t .
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff d868832dff392154180678f827ac497d38e3ad7f HEAD > patches/omarchy-m-test-gpu-mlx-venv.patch`.

## omarchy-mlx-vulkan-gpu-cores.patch

In `joshuaswarren/omarchy-mlx` (`main` `db7a2c75`, and installed `omarchy-mlx 0.7.40-4` / `7ec53476`), `overlay/mlx/backend/omarchy/device_info.cpp` derives `mx.device_info()["gpu_cores"]` solely from a static chip-id table (`kChipIdTable`) keyed on `/proc/device-tree/compatible`, hardcoding `{"apple,t6041", "Apple M4 Max", 40}` (the unbinned top die). On the binned 32-core M4 Max J616c (`apple,j616c`, `apple,core-mask = 0x000000f6fdbf6fdb`, popcount 32), `mx.device_info()` therefore reports `gpu_cores: 40` instead of `32`.

Aurora's Borealis Vulkan driver (`aurora-silicon/mesa`, `src/asahi/vulkan/hk_physical_device.c:180–185, 1839`) already advertises `VK_AMD_shader_core_properties2` with `activeComputeUnitCount = agx_get_num_cores(dev)` — the exact popcount of the kernel's fused `core_masks` (`32` verified live on J616c).

The patch wires that live Vulkan query into `omarchy-mlx`:

- `overlay/mlx/backend/omarchy/device.h`: adds `uint32_t shader_core_count{0};` to `CapabilityReport` and pure helper `resolve_gpu_cores(uint32_t driver_shader_cores, size_t table_gpu_cores)`.
- `overlay/mlx/backend/omarchy/device.cpp`: checks `VK_AMD_SHADER_CORE_PROPERTIES_2_EXTENSION_NAME` in the already-enumerated device extension list during `collect_capabilities()` and chains `VkPhysicalDeviceShaderCoreProperties2AMD` into `vkGetPhysicalDeviceProperties2` to populate `caps.shader_core_count`.
- `overlay/mlx/backend/omarchy/device_info.cpp`: populates `info["gpu_cores"]` via `omarchy::resolve_gpu_cores(caps.simulated ? 0u : caps.shader_core_count, chip->gpu_cores)` so binned dies report their real active core count while preserving `kChipIdTable` fallback when the extension is absent or under `MLX_OMARCHY_CAPS_SIM`, and keeping both `marketing_name` and `gpu_cores` absent on unknown chips.
- `overlay/tests/omarchy/test_device_info_real_values.cpp`: adds unit tests for `resolve_gpu_cores()` and a live cross-check tying `info["gpu_cores"]` to `capability_report(0).shader_core_count`.

Apply against `joshuaswarren/omarchy-mlx` (`main`):

```
git clone https://github.com/joshuaswarren/omarchy-mlx && cd omarchy-mlx
git checkout db7a2c75f17011dfced2eef06f0cf24d62dc34c5
git apply /path/to/omarchy-m4/patches/omarchy-mlx-vulkan-gpu-cores.patch
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff db7a2c75f17011dfced2eef06f0cf24d62dc34c5 HEAD > patches/omarchy-mlx-vulkan-gpu-cores.patch`.

## omarchy-m-test-hardware-drivers-t6041.patch

On the J616c (`apple,t6041`, 36 GiB binned die) running Linux 7.3 (`linux-aurora 7.3.0.aurora1-2.3` and `3.1`), `omarchy-m-test`'s `hardware.drivers` check fails with 14 "unclaimed: unknown hardware" nodes, all of which are intentionally unbound by design in Linux 7.3:

- `apple,t6041-cluster-pwrgate` (1 node, `/power-gate@50282c000`, compatible `apple,cluster-pwrgate`): handled by `early_initcall(apple_cluster_pwrgate_init)` in `drivers/soc/apple/apple-cluster-pwrgate.c` (`CONFIG_APPLE_CLUSTER_PWRGATE=y`, never claimed by a platform driver because the registers are shared with sleep code).
- `apple,t6041-display-power` (2 nodes, `/display-power@502800000` and `/display-power@5048a9c14`): register/power-chain descriptors consumed via `of_parse_phandle(..., "apple,display-power", 0)` in `drivers/gpu/drm/apple/dcp.c` for host-driven T6041 suspend-to-RAM; no platform driver binds to them.
- `cache` (3 nodes, `/l2-cache-cluster0`..`/l2-cache-cluster2`): standard ARM64 Devicetree L2 cache descriptor nodes placed at DT root (outside `/cpus`) and consumed by `drivers/base/cacheinfo.c`.
- `apple,t6041-pmgr-pwrstate` (8 nodes, `dcs_24`..`dcs_31`, all carrying `apple,auto-managed` without `apple,always-on`): fused-off DRAM channels on the 36 GiB / 384-bit binned J616c die, where `apple_pmgr_ps_probe()` (`drivers/pmdomain/apple/pmgr-pwrstate.c:1063-1071`) logs `auto-managed domain %s is off at boot, skipping` and returns `-ENODEV` by design.

The patch updates `cli/omarchy_m_test/inventory.py` and `cli/tests/test_inventory.py`:

- Adds `"apple,cluster-pwrgate"` and `"cache"` to `UNBOUND_BY_DESIGN` and widens `UNBOUND_BY_DESIGN_PATTERN` to `apple,t[0-9]{4}-(cluster-cpufreq|cluster-pwrgate|display-power)`.
- Adds `by_design: bool = False` on `Node` and `_is_auto_managed_off(host, path)` using `host.regular_files(f"{DT_BASE}{path}")` only for non-deferred, `okay`, `unbound` `apple,t8103-pmgr-pwrstate`/`apple,pmgr-pwrstate` nodes, marking them `by_design` solely when `"apple,auto-managed"` is present and `"apple,always-on"` is absent (keeping `apple,always-on`, deferred, and non-auto-managed PMGR failures reported as unclaimed, and making zero extra host calls on M1/M2 golden recordings).
- Adds unit tests in `cli/tests/test_inventory.py` covering all four node types and the negative PMGR cases (`apple,always-on`, deferred, and non-auto-managed).
- Stacks cleanly forward and reverse with all four earlier `omarchy-m-test` patches (`OMS-66`, `OMS-63`, `OMS-64`, `OMS-71`).

Apply and test against `omacom/omarchy-maclab` (`main`):

```
git clone https://github.com/omacom/omarchy-maclab && cd omarchy-maclab
git checkout d868832dff392154180678f827ac497d38e3ad7f
git apply /path/to/omarchy-m4/patches/omarchy-m-test-hardware-drivers-t6041.patch
python3 cli/scripts/check_boundary.py
cd cli && python3 -m unittest discover -s tests -t .
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff d868832dff392154180678f827ac497d38e3ad7f HEAD > patches/omarchy-m-test-hardware-drivers-t6041.patch`.

## linux-t6041-sleep-wake-auto-apcie.patch

On the 32-core M4 Max J616c (`apple,j616c`, T6041, macOS 27.2 `26B123` stub, `aura 1.0.0b18`), deep sleep #1 succeeds, but deep sleep #2 deterministically hangs inside `apple_dart_resume_noirq()` on `410000000.iommu` (`pcie_dart`, GP PCIe port 0 DART). At cold boot, iBoot leaves `ps_apcie_phy_sw` at `0x0f0002ff` (`PS_AUTO_ENABLE = 0`), pinning its parent `ps_apcie_sys_gp` (`0x1f0000ff`, `PS_AUTO_ENABLE = 1`) at `PS_ACTUAL = 0xf` through sleep #1. Wake #1's `t6041_apcie_raise()` enables `PS_AUTO_ENABLE` on `ps_apcie_phy_sw` (`0x1f0002ff`) and `apple_pmgr_ps_resume_noirq()` re-enables `PS_AUTO_ENABLE` on `ps_apcie_sys_gp` (`0x1f0003ff`), allowing hardware auto-PM to clock-gate `ps_apcie_sys_gp` to `PS_ACTUAL = 4` (`0x4f` low byte, `TARGET = 0xf`) before sleep #2's `t6041_save()`. Because `t6041_save()` checked `FIELD_GET(PS_ACTUAL, ps_apcie_sys_gp) == 0xf` without clearing auto-PM on active APCIe domains first, `s->gp_saved` remained false (`s->gp_up = 0`), skipping `t6041_gp_ports_stop()`, `AXI2AF_APCIE` disarm, and wake #2's `t6041_gp_pcie_clk()`, so `410000000.iommu` hit an unclocked port on its first MMIO read in `apple_dart_state_retained()`.

The patch fixes this in `drivers/soc/apple/t6041-sleep.c` and adds a compiled host regression test:

- Adds `PS_BUSY` (`BIT(11)`), `t6041_ps_clear_auto()` (returning poll status), and `t6041_apcie_wake_auto()`, waking active (`TARGET == 0xf`, `PS_AUTO_ENABLE`) APCIe domains in parent-before-child order in `t6041_save()` after snapshotting `s->ps_pre[]` and before checking `s->gp_saved`, stopping GP ports, and disarming `AXI2AF_APCIE`, recording any wake timeout in `s->apcie_wake_late` (warned in `t6041_sleep_end()`).
- Defensively wakes `apcie_gp` and `apcie_sys_gp` in `t6041_gp_pcie_clk()` when `s->gp_saved && s->gp_up` and `TARGET == 0xf`, reporting wake failures via `late`.
- Adds `tools/asahi/t6041-sleep-apcie-auto-tests.{c,py}` and registers it in `tools/asahi/run-host-tests.py` (7/7 passing: control, `--ref 403bd959de3818734301c445d1b524a853caa348`, and 5 mutations `no-save-wake`, `no-clk-wake`, `no-clear-poll`, `wrong-order`, `wake-gp-order`).

Sent upstream as [aurora-silicon/linux#5004](https://github.com/aurora-silicon/linux/pull/5004) (`e80cc2dc2c71`). Hardware-verified as an equivalent driver change in `linux-aurora 7.3.0.aurora1-4.5` (`5a5a613b6553` + `#4907` + `#4741`'s AMCC/DCS `t6041_ps_clear_auto`/`PS_AUTO_STATE` hunks, sha256 `d9189590c749909c9e51b79618d5423385f5b8d29590655cb3d79d9d0e3ebbc7`: 7/7 consecutive deep sleeps on J616c); exact-head `e80cc2dc2c71` (standalone on `403bd959de38` with `apcie_wake_late`/`gp_late` reporting) is host-tested only so far, and its J616c hardware row is pending (JOURNEY 9.118). Note that open PR [aurora-silicon/linux#4741](https://github.com/aurora-silicon/linux/pull/4741) (`d91a8dd583`) overlaps the save-side APCIe wake and defines `t6041_ps_clear_auto()` as `void` (vs `#5004`'s `int`), so whichever PR lands second will need a rebase. Apply and test against `aurora-silicon/linux` (`main`):

```
git clone https://github.com/aurora-silicon/linux && cd linux
git checkout 403bd959de3818734301c445d1b524a853caa348
git apply /path/to/omarchy-m4/patches/linux-t6041-sleep-wake-auto-apcie.patch
python3 -I tools/asahi/run-host-tests.py --only t6041-sleep-apcie-auto
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff 403bd959de3818734301c445d1b524a853caa348 HEAD > patches/linux-t6041-sleep-wake-auto-apcie.patch`.

## linux-t6041-opaque-x-restart.patch

On macOS 27.2 (`26B123`) firmware, T6041 internal panels (`apple,t6041-dcp` on J614c and J616c) send the A352 opaque-X property (`0x4f`) once at boot (`apple-dcp 402e00000.dcp: opaque X property 0x4f set`), restoring `XR24`/`XB24` on the primary plane (`aurora-silicon/linux#4715`). On DPMS off/on, s2idle, or sleep wake, T6041 stops the internal DCP through `dcp_t6041_stop_dev()` and restarts it through `dcp_t6041_start_internal_hw()`, powering DISP0 off and warm-restarting RTKit. Unlike `dcp_s2r_warm_restart()` and `dcp_s2r_light_running()`, neither `dcp_t6041_start_internal_hw()` nor `dcp_t6041_stop_dev()`'s power-on unwind called `iomfb_opaque_x_restarted(dcp)`, leaving `dcp->iomfb.opaque_x_state` stuck at `IOMFB_OPAQUE_X_READY` so `0x4f` was never re-sent for the rest of the boot.

The patch fixes this in `drivers/gpu/drm/apple/dcp.c` and adds a KUnit regression test in `drivers/gpu/drm/apple/dcp_t6041_wake_test.c`:

- Calls `iomfb_opaque_x_restarted(dcp)` alongside `iomfb_v27_idle_cache_reset(dcp)` in `dcp_t6041_start_internal_hw()` (covering warm DPMS/s2idle/sleep restarts and cold hibernation restore before presentation is unpaused).
- Calls `iomfb_opaque_x_restarted(dcp)` in `dcp_t6041_stop_dev()`'s `err_unwind` when `!external && powered_off`, before `iomfb_pause_presentation(dcp, false)` and `dcp_t6041_display_poweron(dcp)`.
- Adds `dcp_t6041_start_internal_hw_resets_opaque_x` to `apple-dcp-t6041-wake` verifying `READY -> WAITING` on a firmware 27.2 panel while leaving non-panel and non-v27 pipes untouched.

Sent upstream as [aurora-silicon/linux#5580](https://github.com/aurora-silicon/linux/pull/5580) (`0d48d02a9a86`). Verified at exact head `0d48d02a9a86` via KUnit `dcp-display` (`455 passed, 1 skipped, 0 failed`; `apple-dcp-t6041-wake` `6/6`) and live on J616c (`linux-aurora 7.3.0.aurora13oms95-1`, `7.3.0-13oms95-1-ARCH`, sha256 `3e082492299eb8cad821243fffb14318b610d2b85adf20ef4a95dd0fd52b4721`): `opaque X property 0x4f set` logged at boot (`0.890s`) and after 2/2 consecutive DPMS off/on cycles (`37.990s`, `52.275s`) with no `refused` and 0 failed units (JOURNEY 9.119). Apply and test against `aurora-silicon/linux` (`main`):

```
git clone https://github.com/aurora-silicon/linux && cd linux
git checkout 9339a405c7e7e1f495aad7a4927be324c026b8fd
git am /path/to/omarchy-m4/patches/linux-t6041-opaque-x-restart.patch
./tools/testing/kunit/kunit.py run --arch=arm64 --make_options LLVM=1 \
  --kunitconfig=drivers/gpu/drm/apple/tests/display.kunitconfig \
  --build_dir=.kunit-dcp-display
```

To change it, apply it to a branch at `9339a405c7e7e1f495aad7a4927be324c026b8fd`, commit there, and regenerate it with `git format-patch -1 --stdout > patches/linux-t6041-opaque-x-restart.patch`.
