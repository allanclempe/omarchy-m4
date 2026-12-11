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
| `omarchy-lock-fingerprint-scanning.patch` | omacom/omarchy | `b20d7876f5ec6a45d18b9e4383dc4b6d9e8492ab` (quattro, 2026-11-19, "Keep colors in terminal windows an agent opens (#19507)") | The lock screen shows the fingerprint reader matching a finger: the icon pulses and the field says "Checking…" while fprintd reports a finger on the reader, the icon turns red for a finger it rejects, and a finger on the reader holds the idle blank (OMS-36, JOURNEY 9.48 to 9.50); sent upstream as [omacom/omarchy#19537](https://github.com/omacom/omarchy/pull/19537) |
| `omarchy-mac-boot-growfs-luks.patch` | omacom/omarchy-mac-pkgs | `05b30d24712bd075574d02b4772c684d75b2e461` (main, 2026-12-02, "Merge pull request #227 from IronsideXXVI/j604-hdr-defaults") | Stops `systemd-growfs-root.service` from logging `crypt_resize() of /dev/nvme0n1p6 failed: Operation not permitted` (`PRIORITY=3`, `EPERM`) on every boot of a LUKS2-encrypted Omarchy Mac: in `omarchy-mac-boot/files/usr/lib/omarchy/initcpio/omarchy-mac-encrypt`, grows btrfs (`btrfs filesystem resize max "$ROOT_MNT"`) right after `cryptsetup resize` expands `/dev/mapper/root` and removes `x-systemd.growfs` from `/` in `/etc/fstab` before `switch-root`; in `omarchy-mac-boot/lib/factory-reset.sh`, drops `x-systemd.growfs` from the cloned `@factory` root's `/etc/fstab` during encrypted `stage_reset_unlock()` while leaving unencrypted (`encrypt=0`) resets and installs intact; in `omarchy-mac-boot/bin/omarchy-mac-snapshot-check`, ignores `x-systemd.growfs` in `fstab_root()` so already-installed Macs that clean `/etc/fstab` can still restore earlier snapshots; updates `mac-manual/content/10-boot.md` and `omarchy-mac-boot/test/{mac-encrypt,mac-reset,snapshot-check}-test.sh`. Plain `git diff` against `05b30d24`; the three runtime files also apply cleanly to installed `omarchy-mac-boot 20261129-3`. Not yet sent upstream; verify on a running Mac with `bash tools/growfs-luks-check.sh --require-luks` and host tests `bash tools/tests/growfs-luks-check-test.sh` (OMS-68, JOURNEY 9.110) |
| `omarchy-mac-pkgs-touchid-rearm-pam.patch` | omacom/omarchy-mac-pkgs | `05b30d24712bd075574d02b4772c684d75b2e461` (main, 2026-12-02, "Merge pull request #227 from IronsideXXVI/j604-hdr-defaults") | Extends `omarchy-mac/lib/touchid-pam` from `sudo` and `polkit-1` (`auth include system-auth`) to cover local root login stacks `/etc/pam.d/greetd` (serving `omarchy-login` and `greetd-greeter`) and `/etc/pam.d/login` straight after their single trailing `auth include system-local-login`, so logging in with a password after a persistent Touch ID lockout reboot re-arms Touch ID immediately against Omarchy's root-only `aurora-touchid-rearm` helper without touching `system-auth` or exposing remote `sshd` logins; checks `omarchy-login` and `greetd-greeter` wrappers so a trailing auth factor withdraws `greetd`'s block, updates `omarchy-mac-touchid-pam.service`, `omarchy-mac/README.md`, and `mac-manual/content/04-security.md`, and extends `omarchy-mac/test/touchid-pam-test.sh` and `test/integration/touchid-pam-test.sh`. Plain `git diff` against `05b30d24`; passes `.github/scripts/check-scope`, `.github/scripts/check-architecture-gates`, `omarchy-mac/test/all`, and `test/integration/touchid-pam-test.sh`. Merged upstream as [omacom/omarchy-mac-pkgs#249](https://github.com/omacom/omarchy-mac-pkgs/pull/249); verify with `bash tools/touchid-rearm-check.sh --require-login-stacks` and `bash tools/tests/touchid-rearm-check-test.sh` (OMS-40, JOURNEY 9.49, 9.112) |
| `omarchy-m-test-h264-encode-nv12.patch` | omacom/omarchy-maclab | `d868832dff392154180678f827ac497d38e3ad7f` (main, v0.2.3, "Merge pull request #64 from omacom/fix/lend-stage-umask-noexec") | Fixes `benchmark.h264-encode` failing with `ffmpeg` exit `234` (`Encoder requires nv12 pixel format.`, `Conversion failed!`) on `apple-ave` V4L2 M2M: adds `"-pix_fmt", "nv12"` to `ENCODE_ARGV` in `cli/omarchy_m_test/engines.py` (matching `benchmarks.py`'s `clip_argv` option placement and `drivers/media/platform/apple/ave/ave-v4l2.c`, whose OUTPUT queue accepts only `V4L2_PIX_FMT_NV12` for H.264, never `testsrc2`'s default `yuv420p`) and adds 3 regression tests in `cli/tests/test_engines.py` (`EncodeTest`) covering `ENCODE_ARGV` `-pix_fmt nv12`, realistic `apple-ave` score/schema validation, and exit `234` rejection. Plain `git diff` against `d868832` (the `engines.py` hunk also applies cleanly to installed `omarchy-m-test 0.2.0`); passes `cli/scripts/check_boundary.py`, 42/42 `test_engines`, 976/976 standalone `cli` unit tests, and live J616c `benchmark.h264-encode` (`PASS`, 150 frames in `0.70 s`, `213 fps`). Merged upstream as [omacom/omarchy-maclab#71](https://github.com/omacom/omarchy-maclab/pull/71); verify with `bash tools/ave-encode-check.sh` and `bash tools/tests/ave-encode-check-test.sh` (OMS-63, JOURNEY 9.114) |
| `omarchy-m-test-gpu-mlx-venv.patch` | omacom/omarchy-maclab | `d868832dff392154180678f827ac497d38e3ad7f` (main, v0.2.3, "Merge pull request #64 from omacom/fix/lend-stage-umask-noexec") | Fixes `gpu.mlx` skipping on Omarchy Macs where `omarchy-mlx` installs MLX in `/usr/lib/omarchy-mlx/venv/bin/python` rather than system `python3`: splits `_mlx_with()` out of `_mlx()` in `cli/omarchy_m_test/compute.py` so `gpu.mlx` keeps probing `python3 -I -c` first (zero extra host calls when `mlx` is installed globally, and never masking a broken/crashing/hung system `mlx` install), then falls back to `/usr/lib/omarchy-mlx/venv/bin/python -I -c` when `python3` is absent or lacks `mlx`; adds `"vulkan-aurora"`, `"omarchy-mlx"`, and `"omarchy-mlx-vulkan"` to `PACKAGES`; updates the skip wording; and adds 5 regression tests in `cli/tests/test_compute.py`. Plain `git diff` against `d868832` (runtime hunk also applies cleanly to installed `omarchy-m-test 0.2.0` and unpacked `lab test 0.2.3`); passes `cli/scripts/check_boundary.py`, 55/55 `test_compute`, 978/978 standalone `cli` unit tests, and live J616c `gpu.mlx` (`PASS`, `Device(gpu, 0)`, sum `2097152`). Merged upstream as [omacom/omarchy-maclab#73](https://github.com/omacom/omarchy-maclab/pull/73); verify with `bash tools/mlx-vulkan-check.sh` and `bash tools/tests/mlx-vulkan-check-test.sh` (OMS-71, JOURNEY 9.117) |
| `omarchy-mlx-vulkan-gpu-cores.patch` | joshuaswarren/omarchy-mlx | `db7a2c75f17011dfced2eef06f0cf24d62dc34c5` (main, 2026-12-02, "ane: declare driver_identity before DigestCacheKey uses it (#1591)") | Fixes `mx.device_info()["gpu_cores"]` over-reporting top-bin core counts (`40` instead of `32` on the binned 32-core M4 Max J616c, `38` instead of `30` on binned M2 Max, etc.): queries `VK_AMD_shader_core_properties2::activeComputeUnitCount` into `CapabilityReport::shader_core_count` during physical-device discovery (`overlay/mlx/backend/omarchy/device.h`, `device.cpp`) — which Aurora's Borealis driver already exposes from `agx_get_num_cores()` / kernel `core_masks` (`32` verified live on J616c) — and resolves `gpu_cores` in `overlay/mlx/backend/omarchy/device_info.cpp` via `resolve_gpu_cores()` (preferring the live Vulkan active compute-unit count while preserving `kChipIdTable` fallback when `shader_core_count == 0` or under `caps.simulated`, and keeping unknown chips omitted), plus unit tests in `overlay/tests/omarchy/test_device_info_real_values.cpp`. Plain `git diff` against `db7a2c75`; applies cleanly forward and reverse; `device.cpp` and `device_info.cpp` pass `g++ -std=c++20 -fsyntax-only` and live C++20 `libvulkan.so.1` verification (`activeComputeUnitCount=32 -> resolve_gpu_cores(32, 40)=32`). Merged upstream as [joshuaswarren/omarchy-mlx#1650](https://github.com/joshuaswarren/omarchy-mlx/pull/1650) (OMS-71, JOURNEY 9.117) |
| `linux-t6041-sleep-wake-auto-apcie.patch` | aurora-silicon/linux | `403bd959de3818734301c445d1b524a853caa348` (main, 2026-12-07, "Merge pull request #4998 from aurora-silicon/feat/t8122-j613-wowlan-deep") | Fixes the deterministic T6041 deep sleep #2 hang in `410000000.iommu` (`pcie_dart`) caused by hardware auto-PM clock-gating `ps_apcie_sys_gp` to `ACTUAL=4` (`TARGET=f`) after wake #1: adds `PS_BUSY`, `t6041_ps_clear_auto()` (returning poll status), and `t6041_apcie_wake_auto()` (recording wake timeouts in `apcie_wake_late`, warned in `t6041_sleep_end()`) in `drivers/soc/apple/t6041-sleep.c`, wakes active APCIe domains in parent-before-child order in `t6041_save()` after `s->ps_pre[]` and before `s->gp_saved`, and defensively wakes `apcie_gp` and `apcie_sys_gp` in `t6041_gp_pcie_clk()` (reporting wake failures via `late`); plus compiled host tests in `tools/asahi/t6041-sleep-apcie-auto-tests.{c,py}` registered in `tools/asahi/run-host-tests.py` (7/7 passing: control, `--ref 403bd959de38`, and 5 mutations). Equivalent driver change hardware-verified 7/7 deep sleeps in `linux-aurora 7.3.0.aurora1-4.5`; exact-head `e80cc2dc2c71` is host-tested only (J616c row pending). Plain `git diff` against `403bd959de38`; sent upstream as [aurora-silicon/linux#5004](https://github.com/aurora-silicon/linux/pull/5004) (`e80cc2dc2c71`); overlaps open PR 4741 (`d91a8dd583`, `void t6041_ps_clear_auto()`, see detail section below), so rebase whichever merges second (OMS-77, JOURNEY 9.118) |
| `omarchy-m5-hyprland-0.57.2-6.patch` | betizzel/omarchy-m5 | `65165e1075c856b89a97b761979b459b1263f75a` (main, 2026-12-06, "update-check: mount the image's /run 0755 like a booted system; keep the hook trace step running past errors") | Rebases `installer/recipes/hyprland-m5` onto `omacom/omarchy-pkgs` `hyprland 0.57.2-17` (`f77e2af5`, adding `hypr-monitor-added-zoom.patch`, `hypr-startup-hold.patch`, `hypr-startup-cursor.patch`, and `modeless-monitor-blur-refresh.patch`) while keeping all three M5 DCP patches (`0001` direct-scanout latch with stock `CMonitor` offsets, `0002` alpha-only scanout, `0003` degenerate EDID primaries guard), and bumps `pkgrel` to `6` for `hyprgraphics 0.8.0-1` (`libhyprgraphics.so=7-64`) and `omarchy-hyprland-titlebars 0.7.4-6` (unblocking [betizzel/omarchy-m5#43](https://github.com/betizzel/omarchy-m5/issues/43)). Built natively on `m5pro14` and live-verified with `greetd` greeter, `dev` desktop (`eDP-1 3024x1964@120`), `hyprbars` (`omarchy-hyprland-titlebars 0.7.4-6`), and zero `hypr*` `IgnorePkg` holds; sent as [betizzel/omarchy-m5#44](https://github.com/betizzel/omarchy-m5/pull/44) (with `0003` also sent directly to official [omacom/omarchy-pkgs#5327](https://github.com/omacom/omarchy-pkgs/pull/5327), crediting `@chrisohearn` and `@betizzel`) (OMS-79, JOURNEY-M5 M5.9, M5.14) |
| `omarchy-m5-greetd-display-env.patch` | betizzel/omarchy-m5 | `65165e1075c856b89a97b761979b459b1263f75a` (main, 2026-12-06, "update-check: mount the image's /run 0755 like a booted system; keep the hook trace step running past errors") | Packages `60-aurora-m5-display.sh` (`etc/profile.d/60-aurora-m5-display.sh`, added to `backup=()`) in `installer/recipes/omarchy-aurora-firmware` (`pkgrel=6`) so `greetd`'s Hyprland login screen (`source_profile = true` by default) exports `/usr/lib/omarchy-aurora/aurora-m5-display-env` dynamically without touching `/etc/greetd/config.toml` and while preserving the `simpledrm` fallback; verified forward/reverse `git apply --check`, `shellcheck -s sh`, and `sh -n` (the earlier `for` loop was live-verified on `m5pro14` in M5.8; the hardened `while IFS= read -r` loop is statically checked); sent as [betizzel/omarchy-m5#45](https://github.com/betizzel/omarchy-m5/pull/45) and upstreamed directly into official [omacom/omarchy-mac-pkgs#301](https://github.com/omacom/omarchy-mac-pkgs/pull/301) (crediting `@rolotrealanis98` and `@betizzel`) (OMS-80, JOURNEY-M5 M5.8, M5.10, M5.14) |
| `omarchy-mac-pkgs-m5-wait-for-display.patch` | omacom/omarchy-mac-pkgs | `a9934031fb0854be2f2081a9b18911760e3af7be` (main, 2026-12-06, "Wait only for the replayed input events before the passphrase prompt (#133)") | Extends `omarchy-mac/lib/wait-for-display` to wait for `/dev/dri/by-path/platform-display-subsystem-card` when `/proc/device-tree/display-subsystem` exists at the device-tree root (M5 / T6050 / J714s), alongside the existing `/proc/device-tree/soc/display-subsystem` → `platform-soc:display-subsystem-card` path, and adds regression tests in `omarchy-mac/test/display-test.sh`. Passes `.github/scripts/check-scope`, `.github/scripts/check-architecture-gates`, `omarchy-mac/test/display-test.sh`, and `omarchy-mac/test/native-display-test.sh`; sent upstream as [omacom/omarchy-mac-pkgs#300](https://github.com/omacom/omarchy-mac-pkgs/pull/300) (OMS-80, JOURNEY-M5 M5.8, M5.10, M5.14) |
| `mesa-hk-quiet-cached-bind-probe.patch` | aurora-silicon/mesa | `78d870ebcc3ee29bec87f5a45ef0ad8602f3e0ab` (`vulkan-aurora 20261208` build line off `aurora-wip`, 2026-12-08, "asahi: gate legacy G15 ZLS compression to single-sample single-layer depth") | Guards `hk_cached_binds_supported()` against `dev->is_virtio` (where `agx_virtio_bo_bind` enqueues asynchronously) and suppresses expected `EOPNOTSUPP`/`EINVAL` `DRM_IOCTL_ASAHI_VM_BIND failed` stderr spam on native DRM during the `DRM_ASAHI_BIND_READ \| DRM_ASAHI_BIND_CACHED` (`flags=0x22`) probe from open PR [aurora-silicon/mesa#1631](https://github.com/aurora-silicon/mesa/pull/1631) (PR head `ea47e1a49cef`, build commit `a903b1e094`) on kernels without `DRM_ASAHI_BIND_CACHED` (`v272-28`/`v272-29` predating `aurora-silicon/linux@75ba30cbbf`) or non-G17-PublishedRoots / non-G18 Macs / adopted VMs, while keeping real bind errors logged; verified forward/reverse `git apply --check`; posted as review suggestion on [aurora-silicon/mesa#1631](https://github.com/aurora-silicon/mesa/pull/1631#issuecomment-7568372373) (OMS-81, JOURNEY-M5 M5.11, M5.14) |
| `omarchy-m-test-m5-gpu-opengl-ane.patch` | omacom/omarchy-maclab | `37c284576dc7073cbe9ec007105cc86269ca9a6a` (main, 2026-12-05, "detect: parse aurora multiline Core masks for GPU core count (#88)") | Fixes two M5 Pro (`J714s`, `T6050`) false negatives in `lab test`: teaches `gpu.opengl` (`cli/omarchy_m_test/hardware.py`) to accept anchored Zink wrapping an Apple Vulkan renderer (`^zink (?:Vulkan \d+\.\d+)?\(Apple `) while still rejecting Zink-over-`llvmpipe` and `llvmpipe`/`softpipe`, and teaches `ane.enabled` (`cli/omarchy_m_test/compute.py`) to match M5's `neural-processor` DT node and `508000000.neural-processor` platform device (`apple,t6050-ane`), plus end-to-end M5 `FakeMac` ANE and Zink-over-`llvmpipe` regression tests in `cli/tests/test_core_checks.py` and `cli/tests/test_compute.py`. Passes `cli/scripts/check_boundary.py` (`56` files), `109/109` in `test_core_checks.py` + `test_compute.py`, and the full standalone `cli` suite (`987` tests run, `0` failures, `5` skipped); verified forward/reverse `git apply --check`; `gpu.opengl` hunk sent upstream as [omacom/omarchy-maclab#97](https://github.com/omacom/omarchy-maclab/pull/97) (ANE `neural-processor` already covered by open [omacom/omarchy-maclab#96](https://github.com/omacom/omarchy-maclab/pull/96)) (OMS-82, JOURNEY-M5 M5.12, M5.14) |
| `omarchy-m-test-gpu-benchmark-borealis.patch` | omacom/omarchy-maclab | `37c284576dc7073cbe9ec007105cc86269ca9a6a` (main, 2026-12-05, "detect: parse aurora multiline Core masks for GPU core count (#88)") | Fixes `omarchy-m-test --gpu-benchmark` (`gpu-benchmark-vulkan`) failing on every Aurora Borealis Mac (`driverID=35`, `VK_DRIVER_ID_AURORA_BOREALIS`, including M5 Pro `J714s` and M4 Max `J616c`) where `benchmark.c`, `launcher.py`, and `gpu_benchmark.py` hardcoded `driver_id == 26` (`VK_DRIVER_ID_MESA_HONEYKRISP`) even though `hardware.py` and `launcher.py:84` already support Borealis. Accepts both `26` and `35` in `benchmark.c` (`native_identity()`, incl. `self_test`), `launcher.py` (`NATIVE_DRIVER_IDS`), and `gpu_benchmark.py` (`NATIVE_DRIVER_IDS`), with behavioral regression tests (incl. `launcher.run()` for `26`/`35`/non-native IDs) in `cli/tests/test_gpu_benchmark.py`. Verified: `985/985` `cli` unit tests (`0` fail, `5` skipped), `check_boundary.py` (`56` files), `-Wall -Wextra -Werror` build + `--host-self-test`, aarch64 `lab_package` build (`b1210-113832-7df7`), and live `m5pro14` end-to-end `gpu_benchmark.execute()` (`repetitions=5`, `status="pass"`, `schema_errors=[]`, `driver_id=35`, `j1210-120424-6b59`); forward/reverse `git apply --check`. Sent upstream as [omacom/omarchy-maclab#98](https://github.com/omacom/omarchy-maclab/pull/98) (OMS-86, JOURNEY-M5 M5.15) |
| `mesa-g17s-cdm-pure-ssbo-weak.patch` | aurora-silicon/mesa | `24ab9e0c9f2cf9a72b53d0695edf9d0f21e0f28e` (`aurora-wip`, 2026-12-10, "nir/tests: put the num_lsb_zero loop phi first in its block (#2310)") | Enables `AGX_CAP_CDM_PURE_SSBO_WEAK` on `G17S` (M5 Pro, 2-cluster `T6050`) in `src/asahi/lib/agx_chip_caps.h`, `src/asahi/lib/tests/test-chip-caps.c`, `src/asahi/vulkan/hk_barrier.c`, and extends `test_m5_indirect_refit_visibility()` in `src/asahi/vulkan/tests/test-hk-cdm-barrier-stream.c` for `G17S` (2 clusters) alongside `G17C` (4 clusters), so pure compute-stream SSBO dependencies retain the weak `0x60000160` CDM ordering record while deferring strong visibility flushes to image, texel-buffer, indirect, transfer, meta, VA-alias, and stream-end consumers. Verified at exact forward-merged head `720ae3b4530`: `meson test --suite asahi` `289/291` OK (`0` fail, `2` skipped, including `asahi-agx-chip-caps`, `asahi-agx-cdm-barrier-word`, and `hk_cdm_barrier_stream`); live `m5pro14` (`7.3.0-lab1a6388e5-0be4`, `j1210-184500-bdb6`, `j1210-185152-92b9`, `git-720ae3b453` sha256 `d0cc4c83...` vs base `git-24ab9e0c9f` sha256 `ff09ef26...`) cache-off qualification `13/13 PASS` (`0` mismatches, `0` GPU faults; `BRL_PERFTEST=nobarrier` negative control `3,968` mismatches on `16KiB_x1024`), exact same-binary A/B saving `-1.1%` to `-12.7%` (`-120` to `-183 ns/barrier`) on SSBO/atomic chains and `-8.9%` median `submit_wait` on 5-pair `gpu-benchmark-vulkan --workload compute`, and cache-off `vulkan-cts-1.4.6.2` A/B across `7,962` `dEQP-VK.synchronization2.*` compute/smoke/basic cases (`7,956` Pass / `6` NotSupported) and `17,300` `dEQP-VK.memory_model.*` cases (`4,020` Pass / `13,280` NotSupported) with `0` diffs vs base `24ab9e0c9f` and `0` GPU faults; forward/reverse `git apply --check`. Sent upstream as [aurora-silicon/mesa#2285](https://github.com/aurora-silicon/mesa/pull/2285) (OMS-86, JOURNEY-M5 M5.15, M5.16) |
| `omarchy-m-test-sleep-external-power.patch` | omacom/omarchy-maclab | `37c284576dc7073cbe9ec007105cc86269ca9a6a` (main, 2026-12-05, "detect: parse aurora multiline Core masks for GPU core count (#88)") | Fixes `sleep.lid-suspend` falsely failing on Omarchy 4.6.1+ Macs tested on AC power (`omarchy-settings 4.6.1-1` ships `/etc/systemd/logind.conf.d/30-lid-external-power.conf` setting `HandleLidSwitchExternalPower=ignore` from `omacom/omarchy#20325`) and fixes timed-out lid watches misreporting the last monitor-change timestamp (`5.6 s`) instead of the full watch duration (`20.0 s`): queries `HandleLidSwitchExternalPower` and `OnExternalPower` in `cli/omarchy_m_test/sleep.py`, prompts/waits up to `UNPLUG_POWER_SECONDS` (`60 s`) for `OnExternalPower=false` before watching the lid when `HandleLidSwitchExternalPower` is `ignore`/`lock` (skipping cleanly if still plugged in), skips in `judge_suspend()` when still on external power with `ignore`/`lock`, records `Lid.ended` in `parse_lid()`, and adds regression tests in `cli/tests/test_sleep.py` and `cli/tests/live_mac.py`. Passes `cli/scripts/check_boundary.py` (`56` files), `38/38` `test_sleep.py`, full standalone `cli` suite (`989` tests run, `0` failures, `5` skipped), forward/reverse `git apply --check`, and stacks cleanly with `omarchy-m-test-m5-gpu-opengl-ane.patch` and `omarchy-m-test-gpu-benchmark-borealis.patch`. Sent upstream as [omacom/omarchy-maclab#99](https://github.com/omacom/omarchy-maclab/pull/99); companion audit `bash tools/lid-suspend-check.sh` and offline tests `bash tools/tests/lid-suspend-check-test.sh` (OMS-87, JOURNEY-M5 M5.17, M5.25) |
| `linux-t6050-j714s-camera-ane-mlvnr.patch` | aurora-silicon/linux | `dc9524c6c1950c1244573fa56fb9143d5f20f89d` (main, 2026-12-10, "Merge pull request #5561 from aurora-silicon/mac-j616s/dcp-clock-log") | 2-commit series matching `J813` (`t8142-j813-isp.dtsi`, `#4466`): (1) documents optional `apple,mlvnr-sensor-config` in `Documentation/devicetree/bindings/media/apple,t6050-isp.yaml`; (2) wires `apple,ane = <&ane0>;` and `apple,mlvnr-sensor-config = <8 7>;` on `J714s` `&isp0` in `arch/arm64/boot/dts/apple/t6050-j714s.dts` (keeping binned `config 8` `1520×1440` presets as the default so installs without `apple/ispane-j714s.afpp` do not regress dim-room noise; once the ANE peer endpoint is up with `ispane-j714s.afpp`, `isp_resolve_mlvnr_preset()` switches `config 8` to full-resolution `config 7` `3040×2880` with 2×-scaled crops `1012×570 → 2024×1140` for `1920×1080` and enables ANE MLVNR + H17 face detection). Passes `scripts/checkpatch.pl --strict --git dc9524c6c195..HEAD` (`0` errors, `0` warnings, `0` checks across both commits), `make ARCH=arm64 LLVM=1 W=1 apple/t6050-j714s.dtb` (`0` warnings on `&isp0`), `git am`, and forward/reverse `git apply --check`. **Hardware status:** one-shot `lab_run` (`j1211-075540-f842`, build `b1211-074327-d711`, `7.3.0-lab80b07262-a317`) live-verified `main`'s per-module NVM LSC (`19x17 (8-bit)`, cutting `bot-left` `R/G` deviation from `0.227` to `0.098`), while `boot-ctxr.bin` kept the installed `v272-28` DTB — so the `apple,ane` + `apple,mlvnr-sensor-config = <8 7>` + `ispane-j714s.afpp` + face-detection AE path is compile/offline-verified only and awaits live qualification on `m5pro14` once Allan approves a Stage 2 DTB update (`boot-ctxr.bin`). Kept local awaiting go-ahead before opening upstream PR; companion audit `bash tools/j714s-camera-check.sh` and offline tests `bash tools/tests/j714s-camera-check-test.sh` (OMS-88, JOURNEY-M5 M5.18) |
| `omarchy-m5-j714s-camera-ispane.patch` | betizzel/omarchy-m5 | `4b4c479d916919cec2907d3c701e4839b276d285` (main, 2026-12-10, "update-check: grow the image's root filesystem by 8 GB before upgrading") | Extends `installer/recipes/omarchy-aurora-firmware/aurora-j714s-camera-setfile` (and `.service` + `PKGBUILD` `pkgrel=7`) to also collect `/System/Library/Isp/afpp/j714s/ispane.afpp` (verified `12,951,616` bytes on `m5pro14`'s `/dev/nvme0n1p2` macOS System volume via read-only `apfs_ro`) to `/usr/lib/firmware/updates/apple/ispane-j714s.afpp` (capped at `64 MiB`, written atomically `0644`) and `2226_01XX` (`0x22260101`, `0x7040` B padded) alongside `2224_01XX` and `2226_02XX` from `/usr/sbin/appleh16camerad`, writes `/var/lib/omarchy-aurora/j714s-camera-setfile-ispane.stamp` on completion (`ispane=collected` or `ispane=absent`) and triggers `ConditionPathExists=|!...` on missing `isp_2226_02XX.dat` or missing stamp so already-installed J714s Macs run the collector once without looping on older macOS volumes lacking `ispane.afpp`, and adds `test-camera-setfile.py` (`6/6` passing) wired into `test.sh` alongside `test-boot-guard.sh` (`PKGBUILD sha256sums match`). Passes `bash installer/recipes/omarchy-aurora-firmware/test.sh` and forward/reverse `git apply --check`. Kept local only (`betizzel/omarchy-m5` is not an official Omarchy channel; not sent upstream) (OMS-88, JOURNEY-M5 M5.18, M5.25) |
| `omarchy-m-test-sensors-soc-bus.patch` | omacom/omarchy-maclab | `37c284576dc7073cbe9ec007105cc86269ca9a6a` (main, 2026-12-05, "detect: parse aurora multiline Core masks for GPU core count (#88)") | Fixes `hwread.py:_sensors()` to locate `aop@*` under addressed `soc@*` buses (`/soc@200000000/aop@290c00000` on T6050 M5 Pro/Max and `/soc@200000000/aop@2a8c00000` on T6032 M3 Ultra) in addition to `/soc` and root, flags quaternion-only orientation-fusion IIO devices (`in_rot_quaternion_{raw,input}`) from directory entries without reading `in_rot_quaternion_raw` (avoiding `aop_devmotion`'s 500 ms `ENODATA` wait / fast-path DMA open), and explains in `sensors.motion` failure evidence that `aop-sensors-devmotion6` exposes orientation quaternion only rather than accelerometer or gyroscope channels (preserving `fail` until real `aop-sensors-accel`/`aop-sensors-gyro` from `aurora-silicon/linux#4441` are present, and keeping desktop `skip` intact); adds 6 unit tests in `cli/tests/test_sensors.py`. Passes `cli/scripts/check_boundary.py` (`56` files), `36/36` `test_sensors.py`, standalone `cli` suite (`990` tests run, `0` failures, `5` skipped), forward/reverse `git apply --check`, and stacks cleanly with `omarchy-m-test-m5-gpu-opengl-ane.patch`, `omarchy-m-test-gpu-benchmark-borealis.patch`, and `omarchy-m-test-sleep-external-power.patch` (`999` tests run, `0` failures, `5` skipped). Sent upstream as [omacom/omarchy-maclab#100](https://github.com/omacom/omarchy-maclab/pull/100); companion audit `bash tools/j714s-motion-check.sh` and offline tests `bash tools/tests/j714s-motion-check-test.sh` (OMS-89, JOURNEY-M5 M5.19, M5.25) |
| `omarchy-mac-pkgs-kbd-backlight-auto.patch` | omacom/omarchy-mac-pkgs | `a9934031fb0854be2f2081a9b18911760e3af7be` (main, 2026-12-06, "Wait only for the replayed input events before the passphrase prompt (#133)") | Tracks active open upstream PR [omacom/omarchy-mac-pkgs#142](https://github.com/omacom/omarchy-mac-pkgs/pull/142) (`dd743af81260`, Dylan Ironside, carrying on Gabe Ohlson / Scott Jones / Marcelo Alcantara) — `omarchy-brightness-keyboard-auto`, its `graphical-session.target.wants` user unit, off toggle (`~/.local/state/omarchy/toggles/keyboard-light-auto-off`), manual updates (`06-keyboard.md`, `12-hardware.md`), `ORIGINS.md`, and tests — plus fixes for all four before-merge findings from the `2026-12-10` review on `#142` and base-10 lux parsing: (1) reads the blank stash file before reading LED brightness in `tick()` so a mid-tick `omarchy-brightness-keyboard restore` is never misread as a manual off; (2) holds a first-boot `128` level (`90-omarchy-mac-kbd-backlight.rules`) in `adopt_start_level()` without overwriting the `25 %` default dark end when no state file exists yet; (3) sets `wrote=1` in `apply_percent()` only when `brightnessctl` succeeds, writes `$STATE_FILE` atomically via `mktemp`+`mv`, and forces base-10 (`10#`) + leading-dot (`.5`) parsing in `lux_to_percent()`/`read_lux()`; (4) updates lock-only wording (confirmed live on `omarchy 4.6.1-1` and pinned `f03edf86` that idle never calls `omarchy-brightness-keyboard off`), stages the package in `brightness-keyboard-auto-test.sh` (checking `systemd-analyze --root=... cat-config` on the user unit and `systemd-analyze --root=... verify` under stubbed system targets, matching `gpu-check-test.sh`), and adds `test/integration/brightness-keyboard-auto-test.sh` against the pinned runtime. Verified: `.github/scripts/check-scope`, `.github/scripts/check-architecture-gates`, `19/19` `brightness-keyboard-auto-test.sh`, `3/3` `test/integration/brightness-keyboard-auto-test.sh` against `omacom/omarchy@f03edf86`, full `omarchy-mac/test/all` (`193` ok, `0` fail), forward/reverse `git apply --check`, clean stacking with `omarchy-mac-pkgs-m5-wait-for-display.patch`, and live read-only `--available`/`--map-lux` on `m5pro14`. **Do not open a competing upstream PR** (`#142` is the upstream owner); shared lock-only confirmation, M5 Pro readiness, and review-fix verification on [omacom/omarchy-mac-pkgs#142](https://github.com/omacom/omarchy-mac-pkgs/pull/142#issuecomment-7607777768); companion audit `bash tools/als-kbd-backlight-check.sh` and offline tests `bash tools/tests/als-kbd-backlight-check-test.sh` (OMS-90, JOURNEY-M5 M5.20, M5.25) |
| `omarchy-m-test-hardware-drivers-t6050.patch` | omacom/omarchy-maclab | `37c284576dc7073cbe9ec007105cc86269ca9a6a` (main, 2026-12-05, "detect: parse aurora multiline Core masks for GPU core count (#88)") | Self-contained against `main`, carrying and extending Allan's open [omacom/omarchy-maclab#74](https://github.com/omacom/omarchy-maclab/pull/74) (`apple,cluster-pwrgate`, `cache`, `apple,t[0-9]{4}-(cluster-cpufreq\|cluster-pwrgate\|display-power)`, and `deferrals_read`-gated fused-off `apple,auto-managed` PMGR domains, also tightening `#74`'s PMGR deferral guard from `not deferred` to `path not in deferred_at` so empty-reason deferral lines stay unclaimed) in `cli/omarchy_m_test/inventory.py` for Linux 7.3+ T6050 M5 Pro (`J714s`) nodes: adds `"apple,atc-handoff"` to `UNBOUND_BY_DESIGN` (bootloader USB-C debug-port handoff descriptor under `/firmware/atc0-handoff`, never activated by Linux), tracks `driver_of` from the existing `DEVICES` uevent read (zero extra host calls), and marks non-deferred `pci106b,1902` (Apple N1 Centauri Alpha Wi-Fi, PCI function 1) as `by_design=True` if and only if its sibling function 0 (`.../DDDD:BB:SS.0`) is bound to `apple_centauri_t6050` (which explicitly requires `function[1]->dev.driver == NULL` while directly owning its BAR0, DMA/IOMMU, PM domain, and 16 MSIs; keeps `pci106b,1902` unclaimed on non-T6050 `apple_centauri` Macs, when fn0 is unbound, or when deferred), plus regression tests in `cli/tests/test_inventory.py` (including empty-reason PMGR and `pci106b,1902` deferrals). Verified: `cli/scripts/check_boundary.py` (`56` files), `29/29` `test_inventory.py`, standalone `cli` suite (`986` tests run, `0` failures, `5` skipped), 5-patch stack with all existing `omarchy-m-test-*.patch` files (`1,001` tests run, `0` failures, `5` skipped), clean stacking with open [omacom/omarchy-maclab#90](https://github.com/omacom/omarchy-maclab/pull/90) (`30/30` `test_inventory.py`), forward/reverse `git apply --check`, and live read-only `m5pro14` run clearing all `12/12` in-scope unclaimed nodes (`13 → 1` unclaimed, leaving only out-of-scope `apple,mesa-fingerprint`). Rebased onto `main` (`37c284576dc7`) and updated upstream in [omacom/omarchy-maclab#74](https://github.com/omacom/omarchy-maclab/pull/74) (`866dd05e`, with T6050 `apple,t6050-sep` `status = "disabled"` nuance also posted on [omacom/omarchy-maclab#90](https://github.com/omacom/omarchy-maclab/pull/90#issuecomment-7607776987)); companion audit `bash tools/j714s-drivers-check.sh` and offline tests `bash tools/tests/j714s-drivers-check-test.sh` (OMS-91, JOURNEY-M5 M5.21, M5.25) |
| `omarchy-m-test-notch-strip.patch` | omacom/omarchy-maclab | `37c284576dc7073cbe9ec007105cc86269ca9a6a` (main, 2026-12-05, "detect: parse aurora multiline Core masks for GPU core count (#88)") | Fixes `display.notch-strip` falsely failing on Linux 7.3+ `appledrm` kernels (including M5 Pro `J714s` two-card DCP `card2-eDP-1`) where `module_param(show_notch)` was removed, while closing four correctness gaps in open [omacom/omarchy-maclab#68](https://github.com/omacom/omarchy-maclab/pull/68) (`932dba99`): (1) checks live runtime `/sys/class/drm/card*-eDP-*/notch` (`shown`/`hidden`, `apple_drv.c:1714`, connected-first deterministic sort) before `/chosen`, so runtime policy changes (including `omacom/omarchy-mac-pkgs#283`'s `notch-policy-apply` and runtime `hidden` toggles) are accurately judged; (2) parses `/chosen/aurora,show-notch` then `/chosen/asahi,show-notch` as NUL-terminated ASCII strings matching `aurora-silicon/linux` `dcp_boot_show_notch()` / `aurora_chosen_read_string()` (fixing `#68`'s `any(b"0\x00") == True` false pass when Aura hides the notch with `"0\0"` and matching `dcp_handoff_test.c`); (3) adds PROLED XDR modes `3024x1986` and `3472x2266` from `omarchy-mac`'s `display-cutouts.json` to `NOTCH_PANEL_MODES` alongside `3024x1964`, `3456x2234`, `2560x1664`, `2880x1864`; (4) keeps vendored `apple-display-check.sh` untouched, skips non-notched boards (`has_notch is False`), leaves legacy `show_notch`-parameter kernels untouched, and adds 13 regression tests in `cli/tests/test_core_checks.py`. Verified: `cli/scripts/check_boundary.py` (`56` files), `997/997` standalone `cli` tests (`0` fail, `5` skipped), 6-patch stack with all `37c284576dc7`-based `omarchy-m-test-*.patch` files (`66/66` `test_core_checks.py`), forward/reverse `git apply --check`, and live read-only `m5pro14` run flipping `display.notch-strip` from `FAIL` to `PASS` via `/sys/class/drm/card2-eDP-1/notch is shown`. **Do not open a competing PR** against `#68`; shared the four hardware/kernel findings on [omacom/omarchy-maclab#68](https://github.com/omacom/omarchy-maclab/pull/68#issuecomment-7607777380); companion audit `bash tools/j714s-notch-check.sh` and offline tests `bash tools/tests/j714s-notch-check-test.sh` (OMS-92, JOURNEY-M5 M5.22, M5.25) |
| `omarchy-m-test-wifi-centauri.patch` | omacom/omarchy-maclab | `37c284576dc7073cbe9ec007105cc86269ca9a6a` (main, 2026-12-05, "detect: parse aurora multiline Core masks for GPU core count (#88)") | Adds safe Apple N1 Wi-Fi (`apple_centauri_t6050`) support to `network.wifi-first-join` (`cli/omarchy_m_test/changes.py`, `network.py`, `tests/test_network.py`) without risking stranding Wi-Fi/Bluetooth on older kernels or non-T6050 N1 Macs: (1) unloads `btcentauri_t6050` before `apple_centauri_t6050` (since `btcentauri_t6050` holds `apple_centauri_t6050` via `EXPORT_SYMBOL_GPL` sleep coordination symbols), restores `btcentauri_t6050` via LIFO restorer after the Wi-Fi rejoin watch (and on Ctrl-C, so Bluetooth never delays or masks the Wi-Fi first-join verdict) alongside a 15 s `WAIT_RECONNECT_SCRIPT` wait for both `wlan0` and NetworkManager/iwd readiness (past `10`/`20`), warns the user that Bluetooth briefly bounces with the shared N1 warm reset, and reports `link.driver` in evidence; (2) gates `apple_centauri_t6050` reload BEFORE prompting on live module state, no unexpected holders, root-port DT warm-reset properties (`apple,function-warm-reset` + `apple,warm-reset-writes`), and `aurora-silicon/linux#3955` support (`"N1 not in its ROM"` in the running kernel's `apple_centauri_t6050.ko{,.zst,.xz,.gz}`, distinguishing missing decompressors and corrupt archives from pre-`#3955` kernels), skipping safely on pre-`#3955` kernels (such as `m5pro14`'s installed `v272-28`, built `2026-12-01`, where unloading would strand Wi-Fi+BT until reboot); (3) skips non-T6050 `apple_centauri` (`T8142`/`T8152`, where `#4624` is still open and `centauri_rom_boot()` returns `-EBUSY` on `stage != 0`) with an accurate reason instead of `"no Wi-Fi interface driven by brcmfmac"`; leaves `brcmfmac` behavior and host calls unchanged. Verified: `cli/scripts/check_boundary.py` (`56` files), `32/32` `test_network.py` (including real plain/`.zst`/corrupt-`.zst`/`.gz`/missing module probe tests and `safety.refusal()` guard checks), `993/993` standalone `cli` tests (`0` fail, `5` skipped), 7-patch stack with all `37c284576dc7`-based `omarchy-m-test-*.patch` files (`222/222` targeted tests), forward/reverse `git apply --check`, live read-only `m5pro14` `v272-28` skip verification, and live `J714s` one-shot `lab_run` (`j1211-111302-fbcd` on `aurora-silicon/linux` `main` `7.3.0-lab80b07262-a317`) proving clean `btcentauri_t6050` + `apple_centauri_t6050` reload (`wlan0` back in `3.23 s`, associated on `5 GHz` `5180 MHz` with IPv4 on same NM connection in `4.03 s`, `btcentauri_t6050` bound with Bluetooth `Powered: yes`). Sent upstream as [omacom/omarchy-maclab#101](https://github.com/omacom/omarchy-maclab/pull/101); companion audit `bash tools/j714s-wifi-check.sh` and offline tests `bash tools/tests/j714s-wifi-check-test.sh` (OMS-93, JOURNEY-M5 M5.23, M5.25) |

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

## omarchy-m5-hyprland-0.57.2-6.patch

`hyprland-m5 0.57.2-5` (from `betizzel/omarchy-m5`, based on `omacom/omarchy-pkgs` `hyprland 0.57.2-7` (`167f408d`)) linked against `libhyprgraphics.so=6-64` and built against `hyprland 0.57.2-7` headers, blocking `hyprgraphics 0.8.0-1` (`libhyprgraphics.so=7-64`), `hyprtoolkit 0.8.0-1`, and `omarchy-hyprland-titlebars 0.7.4-6` (built against `0.57.2-17`) on `J714s` ([betizzel/omarchy-m5#43](https://github.com/betizzel/omarchy-m5/issues/43)).

The patch rebases `installer/recipes/hyprland-m5` onto `omacom/omarchy-pkgs` `hyprland 0.57.2-17` (`f77e2af5`) and bumps `pkgrel` to `6`:

- Adds the four upstream `0.57.2-17` patches (`hypr-monitor-added-zoom.patch`, `hypr-startup-hold.patch`, `hypr-startup-cursor.patch`, and `modeless-monitor-blur-refresh.patch`) to `installer/recipes/hyprland-m5/PKGBUILD` and their `sha256sums`, keeping upstream's comments intact.
- Preserves all three M5 DCP patches (`0001-direct-scanout-latch-failed-candidate.patch` with stock `CMonitor` member offsets so `hyprbars` ABI matches `0.57.2-17`, `0002-output-support-alpha-only-scanout.patch`, and `0003-output-treat-degenerate-edid-primaries-as-missing.patch`), applying `0001` and `0003` with `--fuzz=0` after the upstream patch set.

Apply and build on an aarch64 Arch / Omarchy M5 host:

```
git clone https://github.com/betizzel/omarchy-m5 && cd omarchy-m5
git checkout 65165e1075c856b89a97b761979b459b1263f75a
git apply /path/to/omarchy-m4/patches/omarchy-m5-hyprland-0.57.2-6.patch
cd installer/recipes/hyprland-m5
makepkg -s
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff 65165e1075c856b89a97b761979b459b1263f75a HEAD > patches/omarchy-m5-hyprland-0.57.2-6.patch`.

## omarchy-m5-greetd-display-env.patch

`omarchy-aurora-firmware` (`betizzel/omarchy-m5`) ships `/usr/lib/omarchy-aurora/aurora-m5-display-env` as a systemd user-environment-generator and an SDDM drop-in (`60-aurora-m5-display.conf`), but `omarchy 4.6.0-2` migrated login from SDDM to `greetd`, whose `greeter` user does not run systemd user-environment-generators. Because `/etc/greetd/config.toml` runs with `source_profile = true`, installing `60-aurora-m5-display.sh` into `/etc/profile.d/60-aurora-m5-display.sh` (`backup=()`) exports the two-card DCP environment dynamically for `greetd`'s Hyprland greeter and login shells (matching the systemd user-environment-generator's scope), survives `omarchy-system-login` rewrites of `/etc/greetd/config.toml`, and keeps the `simpledrm` fallback when DCP is absent.

Apply and verify against `betizzel/omarchy-m5` (`main`):

```
git clone https://github.com/betizzel/omarchy-m5 && cd omarchy-m5
git checkout 65165e1075c856b89a97b761979b459b1263f75a
git apply /path/to/omarchy-m4/patches/omarchy-m5-greetd-display-env.patch
shellcheck -s sh installer/recipes/omarchy-aurora-firmware/60-aurora-m5-display.sh
cd installer/recipes/omarchy-aurora-firmware && makepkg --verifysource
```

To change it, apply it to a branch at the base commit, update the `sha256sums` entry in `PKGBUILD`, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff 65165e1075c856b89a97b761979b459b1263f75a HEAD > patches/omarchy-m5-greetd-display-env.patch`.

## omarchy-mac-pkgs-m5-wait-for-display.patch

On M1–M4 Macs, the display subsystem lives at `/proc/device-tree/soc/display-subsystem` and udev creates `/dev/dri/by-path/platform-soc:display-subsystem-card`. On M5 (`T6050` / `J714s`), `display-subsystem` sits at the device-tree root (`/proc/device-tree/display-subsystem`) and its by-path symlink is `/dev/dri/by-path/platform-display-subsystem-card`, so `omarchy-mac/lib/wait-for-display` previously returned immediately before DCP came up. The patch adds an `elif [[ -e $proc/device-tree/display-subsystem ]]` branch to `omarchy-mac/lib/wait-for-display` waiting up to 10 s for `platform-display-subsystem-card` without changing M1–M4 behavior, and adds regression tests to `omarchy-mac/test/display-test.sh`.

Apply and test against `omacom/omarchy-mac-pkgs` (`main`):

```
git clone https://github.com/omacom/omarchy-mac-pkgs && cd omarchy-mac-pkgs
git checkout a9934031fb0854be2f2081a9b18911760e3af7be
git apply /path/to/omarchy-m4/patches/omarchy-mac-pkgs-m5-wait-for-display.patch
bash .github/scripts/check-scope
bash .github/scripts/check-architecture-gates
bash omarchy-mac/test/display-test.sh
bash omarchy-mac/test/native-display-test.sh
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff a9934031fb0854be2f2081a9b18911760e3af7be HEAD > patches/omarchy-mac-pkgs-m5-wait-for-display.patch`.

## mesa-hk-quiet-cached-bind-probe.patch

`vulkan-aurora 1:26.3.0_devel.20261208.236031.78d870ebcc3-1` carries a port (`a903b1e094`) of open PR [aurora-silicon/mesa#1631](https://github.com/aurora-silicon/mesa/pull/1631) (PR head `ea47e1a49cef`, not yet on `aurora-wip`). At physical-device init, `hk_cached_binds_supported()` probes `DRM_ASAHI_BIND_READ | DRM_ASAHI_BIND_CACHED` (`flags=0x22`) via `agx_bo_bind()`, which calls `agx_drm_bo_bind()` and unconditionally logs `DRM_IOCTL_ASAHI_VM_BIND failed: Invalid argument` (or `Operation not supported`) to `stderr` whenever the kernel rejects cached binds, and under virtio (`dev->is_virtio`) enqueues `ASAHI_CCMD_VM_BIND` asynchronously without checking the host answer.

The patch returns `false` early when `dev->is_virtio`, adds `bool quiet_vm_bind_errors` to `struct agx_device`, and sets it around the single native DRM probe call so expected `EOPNOTSUPP`/`EINVAL` rejections stay silent while all real `VM_BIND` errors remain logged. Intended as a review suggestion on `#1631` (applies to `ea47e1a49cef` with a `-23` line offset in `hk_physical_device.c`) or a follow-up PR once `#1631` merges.

Apply and verify against `aurora-silicon/mesa`:

```
git clone https://github.com/aurora-silicon/mesa && cd mesa
git fetch origin 78d870ebcc3ee29bec87f5a45ef0ad8602f3e0ab
git checkout 78d870ebcc3ee29bec87f5a45ef0ad8602f3e0ab
git apply --check /path/to/omarchy-m4/patches/mesa-hk-quiet-cached-bind-probe.patch
git apply /path/to/omarchy-m4/patches/mesa-hk-quiet-cached-bind-probe.patch
git apply --reverse --check /path/to/omarchy-m4/patches/mesa-hk-quiet-cached-bind-probe.patch
```

To change it, apply it to a branch at `78d870ebcc3ee29bec87f5a45ef0ad8602f3e0ab`, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff 78d870ebcc3ee29bec87f5a45ef0ad8602f3e0ab HEAD > patches/mesa-hk-quiet-cached-bind-probe.patch`.

## omarchy-m-test-m5-gpu-opengl-ane.patch

On the M5 Pro (`J714s`, `T6050`), `lab test` (`omacom/omarchy-maclab`) reported two false negatives:

- `gpu.opengl` (`cli/omarchy_m_test/hardware.py`) only matched `r.startswith("Apple")`, failing on M5's Zink-over-Borealis renderer string (`zink Vulkan 1.4(Apple M5 Pro (G17S B1) (AURORA_BOREALIS))`). The patch matches anchored `re.match(r"^zink (?:Vulkan \d+\.\d+)?\(Apple ", r)` while continuing to reject Zink over software Vulkan (`llvmpipe`) and plain `llvmpipe`/`softpipe`.
- `ane.enabled` (`cli/omarchy_m_test/compute.py`) only matched `*ane*` in `ANE_NODE`, `ANE_DEVICE`, and `LOG_ANE`, missing M5's `/soc/neural-processor@508000000` DT node and `508000000.neural-processor` platform device (`apple,t6050-ane`). The patch adds `neural-processor` / `neural-processor@*` to all three matchers.
- Adds positive and negative (`zink Vulkan 1.4(llvmpipe ...)`) `gpu.opengl` tests to `cli/tests/test_core_checks.py` and an end-to-end M5 `FakeMac` `compute_snapshot()` → `ane_result()` test to `cli/tests/test_compute.py`.

Apply and test against `omacom/omarchy-maclab` (`main`):

```
git clone https://github.com/omacom/omarchy-maclab && cd omarchy-maclab
git checkout 37c284576dc7073cbe9ec007105cc86269ca9a6a
git apply /path/to/omarchy-m4/patches/omarchy-m-test-m5-gpu-opengl-ane.patch
python3 cli/scripts/check_boundary.py
cd cli && python3 -m unittest discover -s tests -t .
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff 37c284576dc7073cbe9ec007105cc86269ca9a6a HEAD > patches/omarchy-m-test-m5-gpu-opengl-ane.patch`.

## omarchy-m-test-gpu-benchmark-borealis.patch

`omarchy-m-test --gpu-benchmark` (`gpu-benchmark-vulkan`) failed immediately (`failure at 239: matches == 1`) on every Apple Silicon Mac shipping Aurora's Borealis Vulkan driver (`vulkan-aurora`, `driverID = 35` = `VK_DRIVER_ID_AURORA_BOREALIS`), including the M5 Pro (`J714s`) and M4 Max (`J616c`). Both `cli/omarchy_m_test/hardware.py` and `cli/omarchy_m_test/gpu_native/launcher.py` (`libvulkan_borealis.so`) already recognized Borealis, and the benchmark JSON schemas already accepted any integer `driver_id`, but three remaining checks hardcoded `26` (`VK_DRIVER_ID_MESA_HONEYKRISP`): `cli/omarchy_m_test/gpu_native/benchmark.c`, `launcher.py`, and `gpu_benchmark.py`.

The patch adds `BENCH_DRIVER_ID_AURORA_BOREALIS ((VkDriverId)35)` alongside `BENCH_DRIVER_ID_MESA_HONEYKRISP ((VkDriverId)26)` via `native_identity()` in `benchmark.c` (and updates `self_test()`), introduces `NATIVE_DRIVER_IDS = (26, 35)` in `launcher.py` and `gpu_benchmark.py`, and extends `cli/tests/test_gpu_benchmark.py` to test both Honeykrisp (`26`) and Borealis (`35`) (including behavioral `launcher.run()` checks) while rejecting non-native IDs (e.g. `13`).

Verified:
- `python3 cli/scripts/check_boundary.py` (`host boundary ok (56 files)`).
- `PYTHONPATH=cli python3 -m unittest discover -s cli/tests -v`: `985` tests OK (`0` fail, `5` skipped).
- Native aarch64 build on `mini` (`b1210-113832-7df7`, `-std=c11 -O2 -g -Wall -Wextra -Werror`, `--host-self-test` OK).
- Live `m5pro14` (`Apple M5 Pro (G17S B1)`, `driver_id=35`, `j1210-120424-6b59`): direct run of all 7 workloads (`0` mismatches) + `--negative-control` (`1` mismatch), and full `gpu_benchmark.execute(RealHost(), block=1, seed=0, repetitions=5)` returning `status="pass"`, `schema_errors=[]`, and `integer_document=True`.

Apply and test against `omacom/omarchy-maclab` (`main`):

```
git clone https://github.com/omacom/omarchy-maclab && cd omarchy-maclab
git checkout 37c284576dc7073cbe9ec007105cc86269ca9a6a
git apply /path/to/omarchy-m4/patches/omarchy-m-test-gpu-benchmark-borealis.patch
python3 cli/scripts/check_boundary.py
PYTHONPATH=cli python3 -m unittest discover -s cli/tests -v
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff 37c284576dc7073cbe9ec007105cc86269ca9a6a HEAD > patches/omarchy-m-test-gpu-benchmark-borealis.patch`.

## mesa-g17s-cdm-pure-ssbo-weak.patch

On `aurora-silicon/mesa` (`aurora-wip` `24ab9e0c9f2c`, forward-merged from `c5519c9e0690` / `c28826ced2bd`), `AGX_CAP_CDM_PURE_SSBO_WEAK` was enabled on `G15S`, `G16G`, `G17P`, and `G17G` (PR `#2259`, with `G17C` open in PR `#2245`), leaving `G17S` (M5 Pro, 2-cluster `T6050`) emitting a full strong CDM visibility flush (`0xfffff`) on every pure compute-stream SSBO barrier.

The patch sets `AGX_CAP_CDM_PURE_SSBO_WEAK` on `G17S` in `src/asahi/lib/agx_chip_caps.h`, updates `test_cdm_pure_ssbo_weak()` in `src/asahi/lib/tests/test-chip-caps.c` and the hardware-verified comment in `src/asahi/vulkan/hk_barrier.c`, and extends `test_m5_indirect_refit_visibility()` in `src/asahi/vulkan/tests/test-hk-cdm-barrier-stream.c` to cover `G17S` (`2` clusters, asserting deferred strong flush and in-place upgrade via `hk_agx3_prepare_cdm_dispatch_ex(..., needs_flush=true, false)`) alongside `G17C` (`4` clusters).

Verified at exact forward-merged PR #2285 head `720ae3b4530ccd2ed902b0d5914193933bcb0740` (base `24ab9e0c9f2cf9a72b53d0695edf9d0f21e0f28e`):
- Host `meson test --suite asahi`: `289/291` OK, `0` fail, `2` skipped (including `asahi-agx-chip-caps`, `asahi-agx-cdm-barrier-word`, and `hk_cdm_barrier_stream`).
- Live `m5pro14` (`Apple M5 Pro (G17S B1)`, `7.3.0-lab1a6388e5-0be4`, `j1210-184500-bdb6` & `j1210-185152-92b9`) with staged aarch64 `libvulkan_asahi.so` (`git-720ae3b453` sha256 `d0cc4c83389307fa...` vs base `git-24ab9e0c9f` sha256 `ff09ef265e15a809...`):
  - Cache-off (`MESA_SHADER_CACHE_DISABLE=true`) qualification: `13/13` PASS, `0` mismatches, `0` new kernel GPU faults across SSBO RAW ping-pong (`4 KiB`–`4 MiB`), WAW+WAR (`256 KiB`), cross-WG atomics (`256` bins × `32`), SSBO→UBO (`64` steps), SSBO→indirect dispatch (`32` steps), SSBO→`R32UI` storage+sampled image (`256×256`), aliased-VA `vkBindBufferMemory` (`256 KiB` × `64`), and SSBO→`vkCmdCopyBuffer` transfer (`4 MiB`).
  - Negative control (`BRL_PERFTEST=nobarrier`, cache-off): `3,968` mismatches on `16KiB_x1024`, confirming two-cluster hardware dependency.
  - Exact same-binary A/B (`BRL_PERFTEST=fullcdmbarrier` → `Default` with `AGX_CAP_CDM_PURE_SSBO_WEAK` ON, median of 15 runs, `0` mismatches): `4KiB_x1024` `1.156 → 1.014 ms` (`-12.3%`, `-139.5 ns/barrier`), `16KiB_x1024` `1.182 → 1.032 ms` (`-12.7%`), `64KiB_x512` `0.678 → 0.611 ms` (`-9.9%`), `256KiB_x512` `0.817 → 0.755 ms` (`-7.6%`), `1MiB_x256` `0.694 → 0.663 ms` (`-4.5%`), `4MiB_x128` `2.150 → 2.127 ms` (`-1.1%`), `atomics_x64` `0.077 → 0.068 ms` (`-11.7%`).
  - Interleaved 5-pair A/B on `gpu-benchmark-vulkan --workload compute`: `submit_wait` median `13.283 → 12.103 ms` (`-8.9%`, `4/5` pairs faster), `gpu_timestamp` median `6.918 → 6.877 ms`, `0` mismatches (`texture` 3-pair control flat: `40.86` vs `41.31 ms`).
  - Cache-off Vulkan CTS (`vulkan-cts-1.4.6.2`, `DEQP_TARGET=vulkan_headless`) exact A/B vs base `24ab9e0c9f`: `dEQP-VK.synchronization2.*` compute/smoke/basic (`7,962` cases, including all `48` `write_copy_buffer_read_ssbo_compute*` `copy→SSBO` cases) `7,956` Pass / `6` NotSupported / `0` Fail and `dEQP-VK.memory_model.*` (`17,300` cases) `4,020` Pass / `13,280` NotSupported / `0` Fail on both base and head (`0` diffs, `0` new Fail/Crash/Timeout, `0` GPU faults).

Apply and test against `aurora-silicon/mesa` (`aurora-wip`):

```
git clone https://github.com/aurora-silicon/mesa && cd mesa
git checkout 24ab9e0c9f2cf9a72b53d0695edf9d0f21e0f28e
git apply /path/to/omarchy-m4/patches/mesa-g17s-cdm-pure-ssbo-weak.patch
meson test -C build --suite asahi --print-errorlogs
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff 24ab9e0c9f2cf9a72b53d0695edf9d0f21e0f28e HEAD > patches/mesa-g17s-cdm-pure-ssbo-weak.patch`.

## omarchy-m-test-sleep-external-power.patch

Since `omarchy-settings 4.6.1-1` (`omacom/omarchy#20325`, *"Don't suspend a closed laptop on external power"*), Omarchy ships `/etc/systemd/logind.conf.d/30-lid-external-power.conf` setting `HandleLidSwitchExternalPower=ignore`. On any Omarchy 4.6.1+ Mac tested while plugged into AC power (`OnExternalPower=true`), `systemd-logind` intentionally keeps a closed lid awake (while `omarchy-system-lid-close` locks the session and `apple-dcp` blanks `eDP-1` ~5–6 s later). On `m5pro14` (`J714s`, `2026-12-10`–`2026-12-11`), `sleep.lid-suspend` failed while on AC power even though `macsmc-input` and `systemd-logind` suspended cleanly on battery (`power.sleep-drain`, `606.9 min` overnight in `s2idle`), and `sleep.wifi-after-resume` / `sleep.thunderbolt-after-resume` were skipped as a result.

In `omacom/omarchy-maclab` (`37c28457`, `v0.2.16`), `cli/omarchy_m_test/sleep.py` had two bugs:
1. `LOGIND_PROPERTIES` queried only `("Docked", "HandleLidSwitch", "HandleLidSwitchDocked")`, ignoring `HandleLidSwitchExternalPower` and `OnExternalPower`. `_suspend()` never asked the human to unplug the charger before closing the lid, and `judge_suspend()` only skipped on `HandleLidSwitch in ("ignore", "lock")`.
2. `parse_lid()` discarded the timestamp `t` on `timeout <t>` lines (`lid.end = word` without saving `t`). When `LID_WATCH_SCRIPT` timed out after `CLOSED_SECONDS` (`20 s`) while the lid remained closed (`lid.opened is None`), `judge_suspend()` fell back to `lid.monitors[-1][0]` (`eDP-1=off` at `+5.6 s`), misreporting `"in the 5.6 s it was closed"`.

The patch fixes both cleanly:
- Extends `LOGIND_PROPERTIES` with `HandleLidSwitchExternalPower` and `OnExternalPower`.
- When `_external_power_blocks_lid(logind)` holds (`Docked != "true"`, `OnExternalPower == "true"`, `HandleLidSwitchExternalPower in ("ignore", "lock")`, and `HandleLidSwitch not in ("ignore", "lock")`), shows `SUSPEND_UNPLUG_WARNING` / `SUSPEND_UNPLUG_QUESTION` upfront (instructing the tester to keep the lid open while unplugging the charger rather than closing immediately on `y`), waits up to `UNPLUG_POWER_SECONDS` (`60 s`) with `UNPLUG_POWER_SCRIPT` polling `logind`'s `OnExternalPower` via `TICK_FUNCTION`, updates `logind["OnExternalPower"] = "false"` once unplugged, runs `watch_lid` and `_after_resume`, and prints `You can plug the charger back in.` when done; if the charger stays plugged in (`timeout`, `skipped`, or `unknown`), skips `sleep.lid-suspend` cleanly without a wasted lid close.
- In `judge_suspend()`, also skips when `Docked != "true"`, `OnExternalPower == "true"`, and `HandleLidSwitchExternalPower in ("ignore", "lock")` (covering direct calls and checkpoint recovery while respecting `Docked` precedence), while still passing if the Mac did suspend.
- Adds `Lid.ended` in `parse_lid()` and uses it before falling back to `lid.monitors[-1][0]` in `judge_suspend()` and `judge_clamshell()`, so timed-out lid watches report the real watch duration (`20.0 s`).
- Extends `cli/tests/live_mac.py` and `cli/tests/test_sleep.py` (including real `bash --posix` execution of `UNPLUG_POWER_SCRIPT` and `safety.refusal()` assertions).

Apply and test against `omacom/omarchy-maclab` (`main`):

```
git clone https://github.com/omacom/omarchy-maclab && cd omarchy-maclab
git checkout 37c284576dc7073cbe9ec007105cc86269ca9a6a
git apply /path/to/omarchy-m4/patches/omarchy-m-test-sleep-external-power.patch
python3 cli/scripts/check_boundary.py
cd cli && python3 -m unittest discover -s tests -t .
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff 37c284576dc7073cbe9ec007105cc86269ca9a6a HEAD > patches/omarchy-m-test-sleep-external-power.patch`.

## linux-t6050-j714s-camera-ane-mlvnr.patch

Live diagnostics on `m5pro14` (`J714s`, `T6050`, `linux-aurora 7.3.0.aurora17.v272-28`, `mpv 0.42.0-3`, `omarchy-m-test 0.2.16`) established that `mpv` and Wayland rendering are **not** the cause of the `camera.image` failure: running `camera.py`'s exact command (`mpv --no-config --profile=low-latency --untimed av://v4l2:/dev/video0`, using `vo=gpu-next` on `waylandvk`) renders `1920x1080 NV12` at `30.00 fps` with `0` frame drops, `0` delayed frames, and `grim` capture matching raw `/dev/video0` NV12→RGB with `MAE = 2.19` and `0.000` green/magenta corruption.

Instead, the J714s `/dev/video0` ISP output itself has three image-quality gaps on `v272-28` (one live-verified fixed on `main`, two awaiting live Stage 2 DTB qualification):
1. **Missing per-module NVM colour shading on `v272-28` (live-verified fixed on `main` via `#3929` + `#3930`):** live `lab_run` `j1211-075540-f842` (`7.3.0-lab80b07262-a317`) verified `apple-isp 580000000.isp: ch 0: per-module LSC 19x17 (8-bit)` on `m5pro14`, cutting `bot-left` corner `R/G` deviation from `0.227` (`R/G=0.773, B/G=1.098`) to `0.098` (`R/G=0.902, B/G=1.001`).
2. **`config 8` upscaled 570p→1080p blur (still present on `aurora-silicon/linux` `main`):** `t6050-j714s.dts` overrides `sensor-presets` with 2×2-binned `config 8` (`1520×1440`, `crop = <254 434 1012 570>`, upscaled 1.90× to `1920×1080`), left over from `#2233` (before ANE MLVNR existed). A live 1D DFT spatial-frequency measurement on `m5pro14` confirmed literally `0.000` energy above 53% of Nyquist (`b5=0.001/0.000`, `b6=0.000`, `b7=0.000`, `mean|dx2|/mean|dx1| = 1.84`).
3. **Missing `apple,ane = <&ane0>;` and `apple,mlvnr-sensor-config = <8 7>;` (still present on `aurora-silicon/linux` `main`):** `#4631` wired the T6050 ISP↔ANE peer doorbell (`0x581668000`/`0x10` in `apple_isp_hw_t6050`, `+0x1660000`/`1` and `peer_spill_dsid = 0xe` in `ane_fw_platform.c`) and H17 face-detection AE, but only added `apple,ane = <&ane0>;` to `t6050-k116s.dts`. `m5pro14`'s live DT confirms `ane0`'s `apple,dapf-ranges` already exposes `0x581668000..0x581668003`.

Matching `J813` (`t8142-j813-isp.dtsi`, `aurora-silicon/linux#4466`), this 2-commit series keeps binned `config 8` (`1520×1440`) presets as the safe default (avoiding dim-room noise regression on installs without `apple/ispane-j714s.afpp`), documents `apple,mlvnr-sensor-config` in `Documentation/devicetree/bindings/media/apple,t6050-isp.yaml`, and sets `apple,ane = <&ane0>;` + `apple,mlvnr-sensor-config = <8 7>;` on `J714s` `&isp0` so `apple-isp` switches `config 8` to full-resolution `config 7` (`3040×2880`, scaling `1012×570 → 2024×1140` for `1920×1080`) with ANE MLVNR and H17 face detection only when the ANE peer endpoint comes up with `ispane-j714s.afpp`. Live hardware qualification of this DTB change on `m5pro14` (both with and without `ispane-j714s.afpp`) has not been run yet because `lab_run` boots the installed Stage 2 DTB (`boot-ctxr.bin`).

Apply and check against `aurora-silicon/linux` (`main`):

```
git clone https://github.com/aurora-silicon/linux && cd linux
git checkout dc9524c6c1950c1244573fa56fb9143d5f20f89d
git am /path/to/omarchy-m4/patches/linux-t6050-j714s-camera-ane-mlvnr.patch
./scripts/checkpatch.pl --strict --git dc9524c6c1950c1244573fa56fb9143d5f20f89d..HEAD
make ARCH=arm64 LLVM=1 W=1 apple/t6050-j714s.dtb
```

To change it, apply it with `git am` on a branch at the base commit, update the commits there, and regenerate it with `git format-patch --stdout dc9524c6c1950c1244573fa56fb9143d5f20f89d..HEAD > patches/linux-t6050-j714s-camera-ane-mlvnr.patch`.

## omarchy-m5-j714s-camera-ispane.patch

Even with `apple,ane = <&ane0>;` in `t6050-j714s.dts`, `apple-isp`'s `isp-ane.c` requires `/usr/lib/firmware/updates/apple/ispane-j714s.afpp` (or `/usr/lib/firmware/apple/ispane-j714s.afpp`) to load the board's ANE MLVNR and face-detection networks before attaching the ISP↔ANE endpoint. On `m5pro14`, read-only `apfs_ro` inspection confirmed `/dev/nvme0n1p2` (`Macintosh HD`) carries `/System/Library/Isp/afpp/j714s/ispane.afpp` (`12,951,616` bytes, `sha256=d2d7e2a3f4e9b9db...`) as well as IMX958 setfile `2226_01XX` (`0x22260101`) alongside `2224_01XX` and `2226_02XX` inside `/usr/sbin/appleh16camerad`.

The patch updates `installer/recipes/omarchy-aurora-firmware/` in `betizzel/omarchy-m5`:
- `aurora-j714s-camera-setfile`: adds `0x22260101: ("2226_01XX", 0x7024)` (`0x7040` B padded) to `SETFILES`, adds `read_ispane()` / `collect_from_volume()` to read `/System/Library/Isp/afpp/j714s/ispane.afpp` (capped at `64 MiB`, matching `asahi_firmware/isp.py`) and write `/usr/lib/firmware/updates/apple/ispane-j714s.afpp` atomically (`0644`), and records completion (`ispane=collected` or `ispane=absent`) in `/var/lib/omarchy-aurora/j714s-camera-setfile-ispane.stamp` so older macOS volumes lacking `ispane.afpp` warn once without re-running on every boot.
- `aurora-j714s-camera-setfile.service`: triggers when either `/usr/lib/firmware/updates/apple/isp_2226_02XX.dat` or `/var/lib/omarchy-aurora/j714s-camera-setfile-ispane.stamp` is absent (ANDed with `apfs_ro.py`), so already-installed J714s systems run the collector once to pick up `ispane-j714s.afpp`.
- `PKGBUILD`: bumps `pkgrel` (`6 -> 7`) and updates the two `sha256sums`.
- `test-camera-setfile.py` & `test.sh`: adds 6 offline unit tests covering all three IMX958 setfiles, truncation/conflict rejection, `ispane-j714s.afpp` collection & permissions + `ispane=collected` stamp, missing `ispane.afpp` fallback + `ispane=absent` stamp, no stamp on setfile failure, and systemd unit trigger conditions.

Apply and test against `betizzel/omarchy-m5` (`main`):

```
git clone https://github.com/betizzel/omarchy-m5 && cd omarchy-m5
git checkout 4b4c479d916919cec2907d3c701e4839b276d285
git apply /path/to/omarchy-m4/patches/omarchy-m5-j714s-camera-ispane.patch
bash installer/recipes/omarchy-aurora-firmware/test.sh
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff 4b4c479d916919cec2907d3c701e4839b276d285 HEAD > patches/omarchy-m5-j714s-camera-ispane.patch`.

## omarchy-m-test-sensors-soc-bus.patch

Live diagnostics on `m5pro14` (`J714s`, `T6050`, `linux-aurora 7.3.0.aurora17.v272-28`, `omarchy-m-test 0.2.16`) established why `sensors.motion` failed with `no accelerometer among this Mac's 4 IIO devices; its always-on processor (AOP) is in the device tree`:

- **`aop-sensors-devmotion6` (`iio:device3`, `aop_devmotion.ko`) is NOT an accelerometer or gyroscope:** it exposes only the AOP fusion engine's attitude quaternion (`in_rot_quaternion_raw` as Q30 `[w, x, y, z]`, `in_rot_quaternion_scale = 1 >> 30` formatted as `0.000000000`, `sampling_frequency = 50`). It has no `in_accel_*` or `in_anglvel_*` channels, cannot measure gravity (`9.8 m/s² ±15%`) or angular stillness (`≤ 0.35 rad/s`), and returns `ENODATA` on `v272-28` while `accel`/`gyro` remain uncalibrated. `sensors.motion` must therefore continue to **fail** when only `aop-sensors-devmotion6` is present.
- **The real accelerometer and gyroscope (`accel.2.auto`, `gyro.3.auto`) are unbound on `v272-28` because `v272-28` (built `2026-12-01`) predates merged `aurora-silicon/linux#4441` (`80e614ffc62e`, `2026-12-05`):** `#4441` adds `aop_accel`/`aop_gyro` DT subnodes on `T6050`/`T8142` (`t6050-die0.dtsi` + `t6050-j714s.dts` `label = "accel-base"`) and registers `apple,t6050-aop-{accel,gyro}` (`ACCEL_T8142`/`GYRO_T8142`, 100 Hz + M5 companion properties `0x3d`/`0x16`/`0x5c`) in `aop_motion.rs`. Stage 2 (`m1n1-aurora 1.6.1.aurora25.v272-1`) already carries `aurora-silicon/aura#306` (`dt_find_aop()` + `dt_set_aop_motion_cal()`), and once the kernel + Stage 2 DTB carry `#4441`, `sensors.motion` passes unchanged on `aop-sensors-accel` and `aop-sensors-gyro`.

Two real improvements remain in `omacom/omarchy-maclab` (`cli/omarchy_m_test/hwread.py` and `sensors.py`):
1. `hwread.py:_sensors()` previously checked `aop_node` only under `DEVICE_TREE/soc` and `DEVICE_TREE`, missing addressed `soc@*` buses (`/soc@200000000/aop@290c00000` on `T6050` M5 Pro/Max — where `/soc/aop@291600000` is `aop2`, not the sensors AOP — and `/soc@200000000/aop@2a8c00000` on `T6032` M3 Ultra, which has no `/soc/aop@*` at all). `_dt_aop_node()` checks root and every `soc` / `soc@<hex>` bus (preserving direct `DEVICE_TREE/soc` lookup for minimal test fixtures).
2. `hwread.py:_iio_device()` records `"quaternion": True` purely from directory entries (`{"in_rot_quaternion_raw", "in_rot_quaternion_input"} & entries`) without reading `in_rot_quaternion_raw` (avoiding `aop_devmotion`'s 500 ms `ENODATA` wait / fast-path DMA open), and `sensors.py:_motion()` appends a clear second evidence line (`aop-sensors-devmotion6 exposes orientation quaternion only, not accelerometer or gyroscope channels`, also recognizing legacy recordings by name) whenever a laptop lacks an accelerometer and has a quaternion-only fusion device — while preserving `fail` on laptops and `skip` on desktops.

Apply and test against `omacom/omarchy-maclab` (`main`):

```
git clone https://github.com/omacom/omarchy-maclab && cd omarchy-maclab
git checkout 37c284576dc7073cbe9ec007105cc86269ca9a6a
git apply /path/to/omarchy-m4/patches/omarchy-m-test-sensors-soc-bus.patch
python3 cli/scripts/check_boundary.py
cd cli && python3 -m unittest discover -s tests -t .
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff 37c284576dc7073cbe9ec007105cc86269ca9a6a HEAD > patches/omarchy-m-test-sensors-soc-bus.patch`.

## omarchy-mac-pkgs-kbd-backlight-auto.patch

On `m5pro14` (`J714s`, `T6050`), both the ambient light sensor (`aop-sensors-als`, `/sys/bus/iio/devices/iio:device1/in_illuminance_input`) and the keyboard backlight LED (`/sys/class/leds/kbd_backlight`, bare legacy name, `max_brightness=255`) work out of the box, and every runtime prerequisite (`omarchy-hw-apple-silicon`, `omarchy-hw-laptop-closed`, `omarchy-hyprland-session-locked`, `systemd --user` `WAYLAND_DISPLAY`/`HYPRLAND_INSTANCE_SIGNATURE`, active `logind` seat via `brightnessctl`, and `omarchy-brightness-keyboard` `flock` lock) passes live. Yet `input.auto-keyboard-light` and `input.keyboard-light-follows-room` fail because `omarchy-mac 0.2.13-4` does not yet ship `omarchy-brightness-keyboard-auto`, and the candidate image's `omarchy-brightness-auto` / `wluma` (`omacom/omarchy-mac-pkgs#144`) intentionally disables `kbd_backlight` (`[[keyboard]] enabled = false`) so `wluma` does not mislearn lock-screen blanking as a manual off.

The official upstream PR for automatic Apple Silicon keyboard backlighting is [omacom/omarchy-mac-pkgs#142](https://github.com/omacom/omarchy-mac-pkgs/pull/142) (`dd743af81260`, Dylan Ironside, carrying on Gabe Ohlson, Scott Jones, and Marcelo Alcantara). This local patch carries `#142` against `a9934031fb0854be2f2081a9b18911760e3af7be` plus fixes for all four before-merge findings from the `2026-12-10` review on `#142`:
- **Lock-only wording confirmed:** verified on both live `omarchy 4.6.1-1` (`m5pro14`) and pinned `omacom/omarchy@f03edf86` that `shell/plugins/services/idle/Service.qml` never blanks the keyboard while unlocked — only `shell/plugins/lock/Service.qml` calls `omarchy-brightness-keyboard off` (paired with `omarchy-system-wake` → `restore`). Updated `ORIGINS.md` and script comments accordingly (and trimmed the header comment to three lines per `omarchy-mac-pkgs/AGENTS.md`).
- **Mid-tick `restore` race closed:** `tick()` now checks the blank stash file (`$XDG_RUNTIME_DIR/omarchy-brightness-keyboard-$device`) *before* reading `$kbd_path/brightness` and passes `blank_present` to `left_off()`, preventing a `restore` landing between the two reads from being misread as a manual off or pausing auto.
- **First-boot `128` (`90-omarchy-mac-kbd-backlight.rules`) handled cleanly:** `adopt_start_level()` holds a lit start level without calling `remember_hand_level()` while `$STATE_FILE` does not yet exist, preserving the documented `25 %` default dark end on first boot while still learning pre-start hand levels once a state file exists.
- **Failed write, atomic state & base-10 lux parsing:** `apply_percent()` sets `wrote=1` only when `brightnessctl` exits `0`, `save_state()` writes atomically via `mktemp` + `mv -f`, and `lux_to_percent()`/`read_lux()` force base-10 (`10#`) arithmetic and normalize leading-dot sub-1 readings (`.5` → `0`) so values like `08` or `010` never trigger Bash octal errors or misparse.
- **Unit & runtime integration tests:** `omarchy-mac/test/brightness-keyboard-auto-test.sh` stages via `./install`, checks the wants symlink target, runs `systemd-analyze --root=... cat-config` on the staged user unit and `systemd-analyze --root=... verify` as a system unit with stubbed targets (matching `gpu-check-test.sh`, since `systemd-analyze` forbids `--user` with `--root`), and covers first-boot `128`, mid-tick `restore`, failed `brightnessctl` writes, and base-10/leading-dot lux parsing (`19/19` ok); new `test/integration/brightness-keyboard-auto-test.sh` pins single-owner, `Ctrl`+brightness bindings, real runtime `omarchy-brightness-keyboard` `off`/`restore` stash & `.lock` files, and `omarchy-hyprland-session-locked` exit codes (`3/3` ok against `omacom/omarchy@f03edf86`).

Do **not** open a competing PR on `omacom/omarchy-mac-pkgs` (`#142` is the active upstream PR); share the review fixes on `#142` with Allan's go-ahead and drop this patch once `#142` merges into `omarchy-mac`. Not added to `tools/derive-j714s-image` because `/usr/bin/omarchy-brightness-keyboard-auto` and its user unit will be owned by the `omarchy-mac` package, so placing unmanaged copies in `/usr/` would cause pacman file conflicts on upgrade.

Apply and test against `omacom/omarchy-mac-pkgs` (`main`):

```
git clone https://github.com/omacom/omarchy-mac-pkgs && cd omarchy-mac-pkgs
git checkout a9934031fb0854be2f2081a9b18911760e3af7be
git apply /path/to/omarchy-m4/patches/omarchy-mac-pkgs-kbd-backlight-auto.patch
bash .github/scripts/check-scope
bash .github/scripts/check-architecture-gates
bash omarchy-mac/test/brightness-keyboard-auto-test.sh
bash omarchy-mac/test/all
OMARCHY_TEST_RUNTIME=/path/to/omarchy bash test/integration/brightness-keyboard-auto-test.sh
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff a9934031fb0854be2f2081a9b18911760e3af7be HEAD > patches/omarchy-mac-pkgs-kbd-backlight-auto.patch`.

## omarchy-m-test-hardware-drivers-t6050.patch

Live forensic auditing on `m5pro14` (`J714s`, `T6050`, `linux-aurora 7.3.0.aurora17.v272-28`, `0` devices in `/sys/kernel/debug/devices_deferred`) and against `aurora-silicon/linux` `main` resolved every one of the 13 unclaimed DT nodes reported by `hardware.drivers` (`lab 0.2.16`):

- **`apple,atc-handoff` (`1` node, `/firmware/atc0-handoff`, `platform:firmware:atc0-handoff`):** Bootloader USB-C debug-port handoff descriptor (`Documentation/devicetree/bindings/firmware/apple,atc-handoff.yaml`, `arch/arm64/boot/dts/apple/t6050-j714s-left-back.dtsi`) referencing `&atc0_phy` and 27 `disabled` `ATC0` devices. Strictly consumed by Aura; Linux never binds or activates it. Added to `UNBOUND_BY_DESIGN`.
- **`apple,t6050-cluster-pwrgate` (`1` node, `/soc@200000000/power-gate@28062c000`):** Handled by `early_initcall(apple_cluster_pwrgate_init)` (`CONFIG_APPLE_CLUSTER_PWRGATE=y`, verified live in `/proc/kallsyms`); never claims a platform device (`drivers/soc/apple/apple-cluster-pwrgate.c`). Covered by open [omacom/omarchy-maclab#74](https://github.com/omacom/omarchy-maclab/pull/74), carried here so the patch applies self-contained against `main` (`37c284576dc7`); this patch also tightens `#74`'s PMGR deferral guard from `not deferred` to `path not in deferred_at` (with an empty-reason PMGR deferral unit test) so empty-reason `devices_deferred` entries stay unclaimed. Because it targets `main` rather than `#74`'s branch head (`18606d2`), widening `#74` means rebasing `#74` onto `main` and replacing its diff (or extracting only the T6050 delta as a follow-up PR once `#74` merges).
- **`cache` (`9` nodes, `/l2-cache-mcluster0..1`, `/l2-cache-pcore0..5`, `/l3-cache-pcluster`):** Standard ARM64 Devicetree L2/L3 cache hierarchy descriptors at DT root consumed via `next-level-cache` phandles by `drivers/base/cacheinfo.c` (verified live under `/sys/devices/system/cpu/cpu*/cache/index*`). Covered by open `#74`, carried here against `main`.
- **`pci106b,1902` (`1` node, `/pcie@1cb0000000/pci@0,0/wifi@0,1`, PCI `0000:01:00.1`):** Apple N1 Centauri Alpha (Wi-Fi) PCI function 1. On `T6050`, `apple_centauri_t6050` binds function 0 (`0000:01:00.0`, `pci106b,1900`) and in `enumerate_functions()` (`drivers/net/wireless/apple/centauri/t6050/centauri_ipc.c`) **requires** `ipc->function[1]->dev.driver == NULL` (returning `-EBUSY` if bound) while directly owning function 1's BAR0, IOMMU/DMA, PM domain, and 16 MSIs (verified live in `/proc/interrupts` servicing `centauri_t6050` IRQs backing `wlan0`), while `apple_centauri` returns `-ENODEV` behind `apple,t6050-pcie`. On non-T6050 N1 Macs (`T8142`/`T8152`), `apple_centauri` binds `0x1902` directly, so `pci106b,1902` must **not** be placed unconditionally in `UNBOUND_BY_DESIGN`: `_nodes()` parses `driver_of` from the existing `DEVICES` read (zero extra host calls) and sets `by_design=True` only when every sysfs device for the node is PCI function 1 (`.../DDDD:BB:SS.1`) whose sibling function 0 (`.../DDDD:BB:SS.0`) is bound to `apple_centauri_t6050` and the node is not deferred (`path not in deferred_at`, matching empty-reason deferral lines cleanly without conflicting with `#90`).
- **`apple,mesa-fingerprint` (`1` node, `/soc/spi@505108000/fingerprint@0`, `spi0.0`):** Out of scope (Touch ID opt-in tracked by open [omacom/omarchy-maclab#90](https://github.com/omacom/omarchy-maclab/pull/90)). Note for `#90`: unlike M1–M4, `t6050-sep.dtsi` keeps `/soc@200000000/sep@502600000` (`apple,t6050-sep`, `apple,sep`) at `status = "disabled"` until `apple_sep` enables it, so `#90`'s `node.status == "okay"` gate will also need to accept a `disabled` `apple,sep` node on `T6050`.

Apply and test against `omacom/omarchy-maclab` (`main`):

```
git clone https://github.com/omacom/omarchy-maclab && cd omarchy-maclab
git checkout 37c284576dc7073cbe9ec007105cc86269ca9a6a
git apply /path/to/omarchy-m4/patches/omarchy-m-test-hardware-drivers-t6050.patch
python3 cli/scripts/check_boundary.py
cd cli && python3 -m unittest discover -s tests -t .
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff 37c284576dc7073cbe9ec007105cc86269ca9a6a HEAD > patches/omarchy-m-test-hardware-drivers-t6050.patch`.

## omarchy-m-test-notch-strip.patch

On `m5pro14` (`J714s`, `T6050`, `linux-aurora 7.3.0.aurora17.v272-28`, `m1n1-aurora 1.6.1.aurora25.v272-1`, `omarchy-mac 0.2.13-4`), the notch strip is already shown and working end-to-end: Aura sets `/proc/device-tree/chosen/asahi,show-notch` to NUL-terminated ASCII `"1\0"` (`31 00`), `apple-dcp` logs `Detected display with notch of 74 pixel (shown)`, `/sys/class/drm/card2-eDP-1/notch` reads `shown` with preferred mode `3024x1964`, Hyprland drives `eDP-1 3024x1964@120` with `reserved: [0, 32, 0, 0]` matching `/usr/share/omarchy-platform/display-cutouts.json` (`top: 64`), and `display.notch-bar` passes visually. `display.notch-strip` failed solely because vendored `apple-display-check.sh` runs `grep -qx Y /sys/module/appledrm/parameters/show_notch`, which no longer exists on Linux 7.3+ `appledrm` (while static `/usr/lib/modprobe.d/asahi-notch.conf` emits the harmless `appledrm: unknown parameter 'show_notch' ignored` boot log, retired upstream by [omacom/omarchy-mac-pkgs#283](https://github.com/omacom/omarchy-mac-pkgs/pull/283), superseding `#248`).

Open upstream PR [omacom/omarchy-maclab#68](https://github.com/omacom/omarchy-maclab/pull/68) (`932dba99`, *"fix(cli): judge display.notch-strip without appledrm's show_notch parameter"*, untested on hardware) happens to pass on `m5pro14` today only by coincidence (`any(b"1\x00") == True`), and has four real defects compared against `aurora-silicon/linux` (`drivers/gpu/drm/apple/dcp.c:9064`, `dcp_handoff_test.c:84-141`, `apple_drv.c:1714-1748`, `include/linux/soc/apple/chosen.h`) and `omacom/omarchy-mac-pkgs#283`:

1. **Ignores live runtime `/sys/class/drm/card*-eDP-*/notch` (`shown` / `hidden`):** `#68` never reads the connector's `notch` sysfs attribute (`dcp->notch_policy`), so it falsely passes when a user switches `card2-eDP-1/notch` to `hidden` while `/chosen` is `"1\0"`, and misses runtime `shown` applied by `omarchy-mac-pkgs#283`'s `notch-policy-apply` udev rule when `/chosen` was absent or `"0\0"`.
2. **Misparses `/chosen`'s real ASCII string format and ignores `aurora,show-notch`:** Aura writes NUL-terminated ASCII `"1\0"` or `"0\0"` to `aurora,show-notch` / `asahi,show-notch`, and `dcp_boot_show_notch()` (`aurora_chosen_read_string()`) prefers `aurora,show-notch` over `asahi,show-notch` and accepts only `"1\0"`. `#68`'s `return not value or any(value)` evaluates `any(b"0\x00") == True` (because `ord('0') == 0x30`), falsely passing when Aura explicitly hid the notch with `"0\0"`, evaluates `not b"" == True` on empty properties, and ignores `aurora,show-notch`.
3. **Omits PROLED XDR panel modes:** `#68`'s `NOTCH_PANEL_MODES` lists only 4 resolutions (`3024x1964`, `3456x2234`, `2560x1664`, `2880x1864`), omitting `3024x1986` and `3472x2266` from `omarchy-mac`'s `display-cutouts.json`.
4. **Unsorted DRM scan:** `_edp_connectors()` sorts `-eDP-` connectors deterministically and prefers `status == "connected"` when multiple `-eDP-` entries exist (handling M5 Pro `card2-eDP-1` and M5 Max `eDP-2`).

Do **not** open a competing PR against `#68`; share these findings on `#68` with Allan's go-ahead (or open a follow-up once `#68` merges).

Apply and test against `omacom/omarchy-maclab` (`main`):

```
git clone https://github.com/omacom/omarchy-maclab && cd omarchy-maclab
git checkout 37c284576dc7073cbe9ec007105cc86269ca9a6a
git apply /path/to/omarchy-m4/patches/omarchy-m-test-notch-strip.patch
python3 cli/scripts/check_boundary.py
cd cli && python3 -m unittest discover -s tests -t .
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff 37c284576dc7073cbe9ec007105cc86269ca9a6a HEAD > patches/omarchy-m-test-notch-strip.patch`.

## omarchy-m-test-wifi-centauri.patch

In `omacom/omarchy-maclab` (`37c284576dc7`), `network.wifi-first-join` (`cli/omarchy_m_test/changes.py`, `network.py`) hardcodes `WIFI_DRIVER = "brcmfmac"`, so every M5 Mac running Apple N1 Wi-Fi (`apple_centauri_t6050` on `T6050` M5 Pro/Max, or `apple_centauri` on `T8142`/`T8152`) skips with `no Wi-Fi interface driven by brcmfmac (the Mac's Broadcom Wi-Fi)`.

Auditing `aurora-silicon/linux` (`drivers/net/wireless/apple/centauri/t6050/centauri_pci.c`, `drivers/net/wireless/apple/centauri/centauri_pci.c`, `drivers/bluetooth/btcentauri_t6050.c`) and `m5pro14` (`7.3.0-17.v272-28-ARCH` vs `main`) exposed three kernel constraints that naive driver-list expansion would break:

1. **Module holder dependency (`btcentauri_t6050` holds `apple_centauri_t6050`):** `btcentauri_t6050` (PCI fn 2, `106b:1903`) imports `EXPORT_SYMBOL_GPL` sleep-coordination symbols from `apple_centauri_t6050` (`refcnt=1`, `holders/btcentauri_t6050`). `modprobe -r apple_centauri_t6050` alone fails with `Module apple_centauri_t6050 is in use by: btcentauri_t6050`; unloading must remove `btcentauri_t6050` first and reload `apple_centauri_t6050` then `btcentauri_t6050` (and warn the user that Bluetooth drops briefly with the shared N1 warm reset).
2. **Pre-`#3955` and non-warm-reset kernels strand Wi-Fi and Bluetooth until reboot:** `centauri_t6050_remove()` leaves the N1 firmware running past its ROM (`stage != 0`). Before [aurora-silicon/linux#3955](https://github.com/aurora-silicon/linux/pull/3955) (merged `2026-12-02`, adding `"N1 not in its ROM (stage %#x); warm reset"` + fault-recovery warm reset), reloading `apple_centauri_t6050` returns `-EBUSY` and leaves both Wi-Fi and Bluetooth dead until reboot — which applies to `m5pro14`'s installed `v272-28` kernel (built `2026-12-01`). Even with `#3955`, warm reset requires root-port DT properties `apple,function-warm-reset` and `apple,warm-reset-writes` (`centauri_t6050_warm_reset_described()`). The patch checks module liveness, absence of unexpected holders, both DT properties on `/sys/class/net/<iface>/device/../of_node`, and `#3955` in the running kernel's `apple_centauri_t6050.ko{,.zst,.xz,.gz}` before prompting or touching `modprobe`.
3. **Non-T6050 `apple_centauri` (`T8142`/`T8152`) cannot reload yet:** `aurora-silicon/linux#4624` (auto-boot on probe) is still open and `centauri_rom_boot()` returns `-EBUSY` when `stage` is not `0`/`1`/`4`. The patch skips `apple_centauri` explicitly with an accurate reason rather than stranding Wi-Fi or saying Broadcom is absent.

Live `J714s` verification (`lab_run` `j1211-111302-fbcd` on `aurora-silicon/linux` `main` `7.3.0-lab80b07262-a317`) confirmed `modprobe -r btcentauri_t6050 apple_centauri_t6050 && sleep 1 && modprobe apple_centauri_t6050 && modprobe btcentauri_t6050` recycles PCIe port 0 with warm reset in `298 ms`, recreates `wlan0` in `3.23 s`, associates on `5 GHz` (`5180 MHz`) with a routable IPv4 address on the same NetworkManager connection in `4.03 s` (`joins: 1`), and re-binds `btcentauri_t6050` (`0000:01:00.2`) with Bluetooth `Powered: yes`.

Apply and test against `omacom/omarchy-maclab` (`main`):

```
git clone https://github.com/omacom/omarchy-maclab && cd omarchy-maclab
git checkout 37c284576dc7073cbe9ec007105cc86269ca9a6a
git apply /path/to/omarchy-m4/patches/omarchy-m-test-wifi-centauri.patch
python3 cli/scripts/check_boundary.py
cd cli && python3 -m unittest discover -s tests -t .
```

To change it, apply it to a branch at the base commit, commit there, and regenerate it with `git -c diff.mnemonicPrefix=false diff 37c284576dc7073cbe9ec007105cc86269ca9a6a HEAD > patches/omarchy-m-test-wifi-centauri.patch`.
