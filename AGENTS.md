# Omarchy on Apple Silicon: MacBook Pro 16" M4 Max (J616c) & 14" M5 Pro (J714s)

This repo belongs to Allan Clempe (GitHub `allanclempe`), a member of the Omarchy M team, which
brings Omarchy (Arch Linux ARM + Hyprland) to Apple silicon Macs. It tracks two machines and their
builds toward **official, stable Omarchy releases**:

- **MacBook Pro 16" M4 Max:** `Mac16,5`, board `J616c`, chip `T6041` (`JOURNEY.md`).
- **MacBook Pro 14" M5 Pro:** board `J714s`, chip `T6050` (`JOURNEY-M5.md`).

Every M4 and M5 Mac is still refused by the public installer (omacom/omarchy-mac-installer).

As of 2026-11-29 the J616c runs Omarchy on its macOS 27.2 (26B123) stub, installed from the OMS-30
build (app 2.3.22) with **zero hand steps** through install, first boot, a cold boot and the first
`omarchy update` (JOURNEY 9.68, 9.69): Recovery enrolls aura `v1.0.0b17`'s Mach-O Stage 1 itself,
Stage 2 from the same release, U-Boot, Limine, omacom's edge Linux 7.3 with the 32-core GPU image
admitted (`1.1`), Aurora's GPU driver, Hyprland on aquamarine's alpha-variant fallback, speakers,
encryption, and greetd's login screen after the update. The earlier acceptance install (OMS-24,
2026-11-16, JOURNEY 9.35) ran on the 26.6.2 stub and Aurora's stack; the week of 2026-11-16 was its
**soak test**.

## Done means a clean reinstall

The build is done when a fresh install from it boots to a working desktop with **zero hand steps**:
no typed commands, no extra packages, no edits, through install, first boot and the first
`omarchy update`. OMS-14 is that acceptance run. So every fix found on the Mac goes into the build
(`tools/derive-j616c-image` or `patches/j616c-installer.patch`) as part of the same task, and gets a
row below. A task whose fix lives only on the Mac isn't done.

| Hand fix on the installed Mac | In the build | Task |
| --- | --- | --- |
| Stage 2 from aura `94d8e6e4` (ANS restart) written to the ESP | derivation pins it via `M1N1=` (run 2026-11-16); the pin is unnecessary, b13.1 has the fix | OMS-25 |
| Unpadded Mach-O Stage 1 enrolled by hand in 1TR | installer patch: `macho-unpadded` mode (built and installed 2026-11-16); Stage 2 refuses it on a fresh install, see the raw row | OMS-11 |
| `pacman-key --populate aurora` before owner setup | derivation drop-in; owner setup needed no `pacman-key` on the acceptance install (JOURNEY 9.32) | OMS-14 |
| fstab mounts `/boot/efi` by PARTUUID | derivation installs `omarchy-esp-generator`, which mounts the device-tree ESP; works on the acceptance install (JOURNEY 9.35) | OMS-12 |
| Aurora's `mesa-aurora` and `vulkan-aurora` installed | derivation, pinned; on the acceptance install (JOURNEY 9.35) | OMS-14 |
| `speakersafetyd-aurora-profiles` and Aurora's `aurora-audio` installed | derivation; on the acceptance install (JOURNEY 9.32, 9.35) | OMS-1 |
| Arch's `alsa-utils` swapped for Aurora's `alsa-utils-aurora` (pacman asked when installing Aurora's audio) | derivation removes `alsa-utils` and installs `alsa-utils-aurora`, pinned; found by the first run of the audio step (2026-11-16) | OMS-14 |
| Update guards; Stage 2 trial disarmed | derivation: Stage 2 rebuilt from the pin, tried once by Aurora's trial, `owner-boot-chain` marker; in the build and enabled on the acceptance install; the trial path is still unexercised, as no boot-chain update has come (JOURNEY 9.33) | OMS-13 |
| WirePlumber state: raw mic route unmuted, hand-set default sink cleared | not needed if a fresh install starts unmuted; OMS-14 checks | OMS-9 |
| `linux-firmware-realtek` installed (USB Ethernet firmware) | derivation; on the acceptance install (JOURNEY 9.32) | OMS-7 |
| First attempt's partitions (disk0s7 to disk0s10) left on disk | removed before the reinstall | OMS-14 |
| An earlier install removed by hand with `diskutil` before reinstalling (the app refuses M4 installs) | no: the app's removal check must learn aura's boot object | OMS-23 |
| Raw Stage 1 enrolled by hand after `bputil -nc` (the build's `macho-unpadded` object is refused by Stage 2) | installer patch: `raw-ctxr` mode for J616c; the installer enrolled it on the acceptance install (JOURNEY 9.35) | OMS-24 |
| App version set above the installed app (the package otherwise keeps the old app) | `OMARCHY_APP_VERSION` passed by hand at build time; not in a script yet | OMS-14 |
| Omarchy's `libva-v4l2_request-avd` swapped for Aurora's `libva-v4l2-request-avd` (libva looks for `aurora_drv_video.so`; only Aurora's had it), 2026-11-19 | no longer needed: Omarchy's `1.3.r11.r169.gc653eaa-2` ships the alias, and the derivation pins it and checks the alias (JOURNEY 9.39, 9.57). On the 27.2 install, ffmpeg decodes H.264 through VA-API on the AVD, 90 of 90 frames, 0 errors (2026-11-29, JOURNEY 9.92) | OMS-4 |
| `linux-aurora 7.3.0.aurora1-1.5` installed by hand (`pacman -U`, after `1.3` and `1.4`): aurora-silicon/linux main `c3fbd236` plus `patches/linux-t6041-26b123-ave.patch` (allanclempe/linux `07ab25e0`, the upstream PR's head), so the video encoder admits its 27.2 firmware; without it `apple-ave` refuses "unexpected firmware segment sizes (TEXT 0x154000 DATA 0x130000)", 2026-11-29 | derivation installs it from `PKGS` in place of edge-based `1.1`, pinned and held, and checks the encoder's 27.2 build in `apple-ave.ko` beside the GPU, ANE and ISP checks; derivation not yet run (it needs macOS). Upstream: aurora-silicon/linux#3596 (JOURNEY 9.92) | OMS-48 |
| #210's `select-speaker-volume-unlock` and its speakersafetyd drop-in installed by hand in `/usr/lib/omarchy-mac/` and `/etc/systemd/system/speakersafetyd.service.d/`: aurora main's kernel (since linux#3479) needs root to select the speaker interface, or speakersafetyd panics on every start, 2026-11-29 | derivation installs `tools/image/select-speaker-volume-unlock` at `/usr/local/lib/omarchy-j616c/` with `tools/image/60-j616c-speaker-volume-unlock.conf`; test `tools/tests/select-speaker-volume-unlock-test.sh`. Drop both once an omarchy-mac release ships omacom/omarchy-mac-pkgs#210 (JOURNEY 9.72, 9.92) | OMS-48 |
| Camera setfile `isp_2224_01XX.dat` | installer patch: the engine collects it on every Mac; installed and loading on the acceptance install (JOURNEY 9.35) | OMS-22 |
| aura `v1.0.0b17`'s Stage 1 enrolled by hand from 1TR as a padded Mach-O object (`kmutil configure-boot --compress`, `go-oms30-macho.sh`), since kmutil 27.2 wraps the installer's `raw-ctxr` image as an unpadded Mach-O and Stage 2 refuses to start the OS, 2026-11-28 | installer patch: the J616c takes upstream's `macho` mode; derivation stages `v1.0.0b17`'s Mach-O Stage 1 as `esp/aurora/stage1.macho`; in the 2.3.22 acceptance install (JOURNEY 9.69) (JOURNEY 9.59, 9.65) | OMS-30 |
| `linux-aurora 7.3.0.aurora1-1.1` installed by hand (`pacman -U`, rescue shell): edge's kernel plus `patches/linux-t6041-26b123-32core.patch`, admitting the 32-core J616c's 26B123 GPU firmware image; edge's `-1` refuses it and the GPU never starts, 2026-11-28 | derivation installs it from the `PKGS` input, pinned, held in `IgnorePkg`, and checks the image entry in `aurora.ko`; in the 2.3.22 acceptance install (JOURNEY 9.69). Upstream: aurora-silicon/linux#3496, merged 2026-11-29. The derivation now ships `1.4` from aurora main, which carries it (JOURNEY 9.60, 9.65, 9.92) | OMS-30 |
| `kmscon --no-drm` in Omarchy's `omarchy_kmscon` (`install/provisioning/kmscon.sh`, backup `.oms30-bak`), so owner setup shows: on firmware 27 the T6041 primary plane offers only formats with alpha and kmscon's DRM backend asks for XRGB8888, 2026-11-28 | derivation adds `--no-drm` to the image's `kmscon.sh`; in the 2.3.22 acceptance install (JOURNEY 9.69). Upstream: an `appledrmfb` case next to omacom/omarchy#20512's, or a kernel fix (JOURNEY 9.60, 9.65) | OMS-30 |
| `aquamarine 0.16.0-1.4` built on the Mac and installed by hand: edge's `-1.2` plus omarchy-pkgs#2739's patch 0005 (allocate the alpha variant when the scanout plane lacks XRGB8888); without it Hyprland crash-loops on `format XR24 isn't supported by primary backend`. Replaced `-1.3` (#2739's own base), 2026-11-28 | derivation installs it from `PKGS`, pinned and held, and checks the fallback and `showsAdoptedPicture`; in the 2.3.22 acceptance install (JOURNEY 9.69). Upstream: #2739, or a kernel fix that offers XRGB8888 on T6041 firmware 27 (JOURNEY 9.61, 9.64, 9.65) | OMS-30 |
| `hyprland 0.57.2-9.2` built on the Mac and installed by hand (replacing `-9.1`, 9.66): edge's `-9` plus `patches/hyprland-alpha-variant-buffer-present.patch`, so `ensureBufferPresent` keeps the frame just rendered when aquamarine's fallback gives one of the monitor's own swapchain buffers in the alpha variant (without it, typed text flickers back and forth); with edge's `omarchy-hyprland-titlebars 0.4.0-6`, and `IgnorePkg = linux-aurora aquamarine hyprland hyprpm omarchy-hyprland-titlebars` so `omarchy update` keeps the patched packages, 2026-11-28 | derivation installs it from `PKGS`, pins edge's titlebars `0.4.0-6` and writes the `IgnorePkg` holds; in the 2.3.22 acceptance install (JOURNEY 9.69). Upstream: omacom/omarchy-pkgs#3854 (JOURNEY 9.62, 9.64, 9.65, 9.66) | OMS-30 |
| `/etc/omarchy-mac-boot/owner-boot-chain` created by hand, so `omarchy update` passes with the pinned Stage 2 (the boot check accepts only a package-owned `M1N1=`), 2026-11-28 | derivation ships it again (JOURNEY 9.62); in the 2.3.22 acceptance install (JOURNEY 9.69) | OMS-30 |
| `linux-aurora 7.3.0.aurora1-2.3` installed by hand (`pacman -U`): OMS-53's `2.2` plus `patches/linux-t6041-26b123-32core-ane.patch`, admitting the 32-core J616C's 27.2 (26B123) Neural Engine preload; without it the ANE refuses its firmware (`matches none of 6 firmware profiles`), 2026-11-30 | derivation installs `2.3` itself from the `PKGS` input, pinned and held, and checks the GPU image, the encoder's and ANE's 27.2 builds and the DCP sleep fix in its modules; not yet run (it needs the Mac in macOS) (JOURNEY 9.100). Upstream: aurora-silicon/linux#3690 | OMS-47 |
| #210's `select-speaker-volume-unlock` and its speakersafetyd drop-in installed by hand in `/usr/lib/omarchy-mac/` and `/etc/systemd/system/speakersafetyd.service.d/`: aurora main's kernel (since linux#3479) needs root to select the speaker interface, or speakersafetyd panics on every start, 2026-11-29 | derivation installs `tools/image/select-speaker-volume-unlock` at `/usr/local/lib/omarchy-j616c/` with `tools/image/60-j616c-speaker-volume-unlock.conf`; test `tools/tests/select-speaker-volume-unlock-test.sh`. Drop both once an omarchy-mac release ships omacom/omarchy-mac-pkgs#210 (JOURNEY 9.72, 9.92) | OMS-48 |
| Aurora's `aurora-touchid-rearm` installed and `-auth optional pam_aurora_touchid.so` added after the last auth line of `system-auth` and `omarchy-lock-password`, so the password re-arms Touch ID after a lockout, 2026-11-21 | `omarchy-mac 0.2.12-1` now depends on Omarchy's `aurora-touchid-rearm 20261128-1` (root-only `0600` socket, `root-callers-only.patch`, boot-wait unit omitted) and wires `sudo`/`polkit-1` via `lib/touchid-pam`. Lock-screen `omarchy-apply-lock` wiring was declined upstream in `omacom/omarchy#20367` because `aurora-touchid-rearm` intentionally remains root-only (`0600`); `patches/omarchy-mac-pkgs-touchid-rearm-pam.patch` (merged upstream as `omacom/omarchy-mac-pkgs#249`) extends `lib/touchid-pam` to the remaining local root login stacks (`greetd` serving `omarchy-login`, and console `login`) without exposing `sshd` via `system-auth`; check with `tools/touchid-rearm-check.sh` (JOURNEY 9.49, 9.112) | OMS-40 |
| containerd run under `userpages 4k` (drop-in `containerd.service.d/50-user4k.conf`), so x86 container libraries map on the 16 KiB kernel, 2026-11-25 | derivation installs `tools/image/containerd-user4k.conf`; in the 2.3.22 acceptance install, where the drop-in and the binfmt rule are in force; an x86 container not yet run there (JOURNEY 9.53) | OMS-41 |
| Patched static `qemu-x86_64` (47-bit layout, Linux AIO, real `trapno`) installed as `/usr/local/bin/qemu-x86_64-oms41`, named by an `/etc/binfmt.d/qemu-x86_64-static.conf` override, so SQL Server 2022 containers start, 2026-11-25; replaced the same day by `qemu-user-static` and `-binfmt` `1:11.1.3-1` built from omacom/omarchy-pkgs#3505, override removed (JOURNEY 9.55) | derivation installs the two packages, the pinned `QEMU_PKGS` input, and checks the package's own rule is the one in force; in the 2.3.22 acceptance install, where the drop-in and the binfmt rule are in force; an x86 container not yet run there (JOURNEY 9.55). Since 2026-11-26 the input is built from #3505 (source build, `1002`), #3602 (`1000`) and #3603 (`1001`) merged, after review; installed on the Mac the same day; `node:22` and SQL Server 2022 run through binfmt (JOURNEY 9.56). Drop the input once omarchy's repo publishes all three | OMS-41 |
| `linux-aurora 7.3.0.aurora1-4.5` (`d9189590c749909c9e51b79618d5423385f5b8d29590655cb3d79d9d0e3ebbc7`) built natively on the J616c and installed by hand (`pacman -U`, after `4.3`/`4.4` and diagnostic `4.41`–`4.43`): `aurora-silicon/linux` `main` `5a5a613b6553` + `#4907` + `#4741`'s AMCC/DCS `t6041_ps_clear_auto`/`PS_AUTO_STATE` hunks + `t6041_apcie_wake_auto()` / `t6041_gp_pcie_clk()` APCIe auto-PM wake, fixing the deterministic deep sleep #2 hang in `410000000.iommu` (`pcie_dart`), 2026-12-07 | not in `tools/derive-j616c-image` yet (still pins `7.3.0.aurora1-2.3`); standalone fix sent upstream as `aurora-silicon/linux#5004` (`e80cc2dc2c71`, mirrored in `patches/linux-t6041-sleep-wake-auto-apcie.patch`), pending an exact-head J616c hardware run and upstream merge into edge (JOURNEY 9.118) | OMS-77 |

## Where things are

- `JOURNEY.md` is the running log and the single source of truth for the M4 Max (`J616c`). Read
  section 9 onward before acting on the J616c boot chain. Add new findings as the next numbered
  section (`### 9.N Title (date)`). Record corrections there, never by rewriting history.
- `JOURNEY-M5.md` is the running log and single source of truth for the M5 Pro (`J714s`, `T6050`):
  hardware baseline, two-card DCP display setup, boot chain and `m5-boot-guard`, `omarchy update`
  blockers, and build ownership. Add new findings as `### M5.N Title (date)`.
- `tools/j714s-upgrade-check.sh` is a read-only upgrade readiness and safety audit for the M5 Pro
  (`J714s`): verifies `m5-boot-guard`, `update-boot-ctxr`, M5 boot package tags, `IgnorePkg`
  coverage, `hyprland-m5` SONAME/plugin ABI holds, `greetd` two-card DCP display readiness, and
  `pacman -Sup` dry-run resolution, `[omarchy-m5]` repo ordering, and `omarchy-aurora-firmware` file
  overlaps (`--print-fix` emits backup/edit/undo commands). Offline tests:
  `tools/tests/j714s-upgrade-check-test.sh` (50 cases).
- `tools/j714s-gpu-bench.sh` is a read-only Apple Silicon (M5 Pro `J714s` / M4 Max `J616c`) GPU
  performance audit and optional live Vulkan microbenchmark helper (sysfs telemetry, Borealis
  `driverID=35` and `DRM_ASAHI_BIND_CACHED` pure `DEVICE_LOCAL` detection, `omarchy-m-test`
  `gpu-benchmark` Borealis readiness, plus `--run-bench` / `--ab-weak-barrier` SSBO and atomic
  barrier chains and `--with-vkmark`). Offline tests: `tools/tests/j714s-gpu-bench-test.sh`.
- `tools/lid-suspend-check.sh` is a read-only lid-close suspend readiness and diagnostics audit for
  Apple Silicon Macs running Omarchy (`SW_LID` input device, `logind` effective lid policy including
  Omarchy 4.6.1+'s `HandleLidSwitchExternalPower=ignore` vs `OnExternalPower`, Hyprland Apple SMC
  lid bindings, `mem_sleep`, blocking inhibitors, installed `omarchy-m-test` `sleep.py` status, and
  boot journal suspend/resume history). Offline tests: `tools/tests/lid-suspend-check-test.sh`
  (67 checks).
- `tools/j714s-camera-check.sh` is a read-only camera quality and live preview readiness audit for
  M5 Pro (`J714s`, `T6050`) and IMX958 Apple Silicon Macs (`apple-isp` video node, DT `preset0` +
  `apple,mlvnr-sensor-config` + `apple,ane`, non-empty setfiles and `ispane-<board>.afpp` firmware,
  V4L2 formats/`face_detection` control, kernel NVM LSC/MLVNR log, `mpv`/`camera.py` `--no-config`,
  and opt-in `--probe-frames` FPS, temporal RMS, Laplacian sharpness, 1D DFT Nyquist power, and
  center/corner RGB ratios). Offline tests: `tools/tests/j714s-camera-check-test.sh` (65 checks).
- `tools/j714s-motion-check.sh` is a read-only AOP motion-sensor audit for M5 Pro (`J714s`, `T6050`)
  and Apple Silicon Macs (sensors AOP DT node skipping `-aop2`, `accel`/`gyro` DT subnodes from
  `aurora-silicon/linux#4441`, Stage 2 calibration handoff or Aura `#306` readiness in `m1n1.bin`,
  `aop_motion` OF compatibles, AOP platform subdevice bindings, IIO accelerometer gravity and
  gyroscope stillness, quaternion-only `aop-sensors-devmotion6` with opt-in `--probe-devmotion`,
  and installed `omarchy-m-test` `hwread.py`/`sensors.py` status). Offline tests:
  `tools/tests/j714s-motion-check-test.sh` (55 checks).
- `tools/als-kbd-backlight-check.sh` is a read-only ambient-light keyboard-backlight readiness audit
  for Apple Silicon Macs (`J714s` M5 Pro, `J616c` M4 Max, M1–M5): inspects IIO ALS lux/colour
  temperature and expected `#142` curve, bare vs prefixed `*kbd_backlight*` LED and `brightnessctl`,
  both `omarchy-brightness-keyboard-auto.service` (`omacom/omarchy-mac-pkgs#142`) and
  `aurora-kbd-light.service` (`omacom/omarchy-maclab#91`), `wluma` screen-only status, `systemd --user`
  session/lock/lid/`logind`/`flock` prerequisites, and installed `omarchy-m-test` compatibility
  (`--require-auto-active`). Offline tests: `tools/tests/als-kbd-backlight-check-test.sh` (70 checks).
- `tools/j714s-drivers-check.sh` is a read-only `hardware.drivers` and T6050 unclaimed Devicetree
  node audit for M5 Pro (`J714s`, `T6050`) and Apple Silicon Macs: checks board identity,
  `devices_deferred`, `apple,atc-handoff` phandle target statuses, `apple,*-cluster-pwrgate`
  (`CONFIG_APPLE_CLUSTER_PWRGATE` + `/proc/kallsyms`), root DT `cache` nodes vs live `cacheinfo`,
  Apple N1 `pci106b,1902` direct or sibling-`apple_centauri_t6050` ownership (with MSI IRQs and
  `wlan*` health checks), `apple,mesa-fingerprint` + `apple,sep` `disabled` status (`#90` overlap),
  full unexpected-unclaimed DT scan, and AST-verified `omarchy-m-test` `inventory.py` readiness
  (`--require-patched-inventory`). Offline tests: `tools/tests/j714s-drivers-check-test.sh` (74 checks).
- `tools/j714s-notch-check.sh` is a read-only `display.notch-strip` audit for M5 Pro (`J714s`,
  `T6050`) and Apple Silicon Macs: checks board identity and DCP `apple,notch-height`, legacy
  `appledrm` `show_notch` param vs Linux 7.3+ runtime interface, stale `modprobe.d` `show_notch`
  options across kmod's search path (`omacom/omarchy-mac-pkgs#283`),
  `/chosen/{aurora,asahi},show-notch` string handoff, live DRM `card*-eDP-*` `notch` sysfs
  (`shown`/`hidden`) and preferred mode across two-card DCP, `display-cutouts.json` + Hyprland
  `eDP-*` alignment, kernel boot log, and AST inspection of `omarchy-m-test` `scripts.py` +
  sibling `checks.py` (`--require-patched-test`). Offline tests:
  `tools/tests/j714s-notch-check-test.sh`.
- `tools/j714s-wifi-check.sh` is a read-only, privacy-safe `network.wifi-first-join` and Apple N1
  (`apple_centauri_t6050`) readiness audit for M5 Pro (`J714s`, `T6050`) and Apple Silicon Macs:
  checks board identity, Wi-Fi driver (`apple_centauri_t6050`, `apple_centauri`, `brcmfmac`),
  module `initstate` and holders (`btcentauri_t6050`), root-port DT warm-reset properties
  (`apple,function-warm-reset` + `apple,warm-reset-writes`), kernel `aurora-silicon/linux#3955`
  warm-reset-on-reload support in the running kernel's module binary (`.ko`/`.zst`/`.xz`/`.gz`),
  associated frequency band (`>= 5000 MHz`, never printing SSIDs/BSSIDs/MACs/IPs) + `iwd`
  `BandModifier6GHz=0.0` (`omacom/omarchy-mac-pkgs#101`), and AST inspection of `omarchy-m-test`
  `changes.py` + sibling `network.py` (`--require-reload-ready`, `--require-patched-test`). Offline
  tests: `tools/tests/j714s-wifi-check-test.sh`.
- `tools/j714s-usbc-dock-check.sh` is a read-only, privacy-safe USB-C and docking-station readiness
  audit for M5 Pro (`J714s`, `T6050`) and Apple Silicon Macs (`OMS-94`, `JOURNEY-M5 M5.24`): checks
  board identity and `mem_sleep` mode, separates power-only MagSafe 3 (`port0`) from USB-C ports,
  flags disabled Left-back `ATC0` / `/firmware/atc0-handoff` alongside `m1n1.bin` `aura#574` and
  route-writer readiness, summarizes attached partner PD VID/PID and alt modes (`ff01` DisplayPort
  vs `8087` Thunderbolt / `usb4`), checks `acio`/`thunderbolt-apple-nhi` on-demand domains, checks
  external `DP-*`/`HDMI-A-*` connectors (flagging unlit displays and DP-alt-without-HPD dark
  screens, plus Dell WD19 MST single-stream limits), probes `appledrm` (`.ko`/`.zst`/`.xz`/`.gz`)
  for `dcp_typec_probe_dropped` (`aurora-silicon/linux#4516` in `appledrm`), checks
  `rtl_nic/rtl8153b-2.fw` (`core/linux-firmware-realtek`) for `r8152` dock Ethernet, and runs a
  count-only ordered kernel boot-log signature scan (`--require-all-ports`, `--require-dock-fixes`,
  `--require-realtek-fw`, `--require-dock-display`). Offline tests:
  `tools/tests/j714s-usbc-dock-check-test.sh`.
- `tools/derive-j714s-image` and `docs/j714s-image-plan.md` are the M5 Pro (`J714s`) image overlay
  derivation and verification scripts (matching `tools/derive-j616c-image` and
  `docs/oms-30-image-plan.md`): installs `tools/image/60-aurora-m5-display.sh` and
  `tools/image/20-aurora-m5-wait-for-display.conf`, writes `/etc/pacman.d/omarchy-m5.conf` above
  `[omarchy]`, drops retired `[asahi-alarm]`, strips retired Release 11 holds while preserving
  minimal M5 `IgnorePkg` holds, and verifies all J714s boot/display invariants (`--check`;
  `--dry-run` prints planned actions only). Offline tests:
  `tools/tests/derive-j714s-image-test.sh` (42 cases).
- `j616c-boot-fix.html` is the team write-up: root causes, test log, asks per team.
- `tools/wifi-reload-timing.sh` times Wi-Fi's rejoin after a `brcmfmac` reload, plain and with the
  radio off first, and reports whether the unload race hit (JOURNEY 9.26). Run it at the Mac with sudo.
- `tools/touchid-probe.sh` checks Touch ID's state on the Mac without loading anything. With
  `--load` it attaches the Secure Enclave read-only (no xART writes, no keybag) and reports how far
  the driver got (JOURNEY 9.73). Run it at the Mac with sudo, and reboot after `--load`.
- `tools/j616c-camera-parity-check.sh` (offline tests in `tools/tests/j616c-camera-parity-check-test.sh`)
  is a read-only check of the J616c camera stack: `isp_2224_01XX.dat` and `ispane-j616c.afpp`
  firmware, `imx958-uw` sensor and `distortion_data` sysfs, ISP/AVE MCTF/scaler V4L2 nodes,
  `aurora-camera-denoise` AVE backend + `boards.conf` + WirePlumber raw-node hiding, browser
  `WebRtcPipeWireCamera` flags, and advertised modes/60 fps (OMS-100, JOURNEY 9.120).
- `tools/lab-storage-bench.sh` (offline tests in `tools/tests/lab-storage-bench-test.sh`) runs the
  Mac Lab's `bench-3` storage tests on whatever kernel `lab run --kernel` boots, three passes with a
  fresh fill each, plus a sequential read of the file after its random writes. Give it the Lab's
  pinned fio with `--payload fio.tar.gz=...` and `--script-timeout 20m` (OMS-108, JOURNEY 9.126).
  `tools/lab-storage-frag-bench.sh` measures what btrfs copy-on-write fragmentation costs, and
  `tools/lab-opencl-probe.sh` runs the Lab's pinned clpeak against Omarchy's `opencl-aurora` from
  a temporary root, installing nothing (OMS-108).
- `docs/sptm-virt-j616c-runbook.md` documents building `aura` (`SPTM_VIRT=1 AURACTL=1 LAB_PROXY=1`),
  booting macOS 27.2 (`26B123`) as a 16-core `FEAT_NV2` guest on the J616c for `auractl-dcc`
  hardware trace capture, and cleanly restoring Full Security + FileVault + Omarchy afterward
  (OMS-100, JOURNEY 9.122). Keep all guest images and raw traces strictly outside git.
- `tools/esp-overwrite-same-size.py` replaces a same-size file on an unmounted FAT ESP in place.
  macOS 26.7.3 on this Mac can't mount any FAT volume, so this is how Stage 2 got onto the ESP.
- `tools/derive-j616c-image` turns an edge image into the J616c image. On the OMS-30 branch it
  builds for a macOS 27.2 stub on omacom's edge stack (`[omarchy]` first, the exact builds pinned in
  `EDGE_PINS`), with Stage 1 and 2 from aura `v1.0.0b17`; `docs/oms-30-image-plan.md` says what goes
  in and why (JOURNEY 9.57). Its header has usage. The acceptance image (JOURNEY 9.34) came from the
  earlier version on Aurora's stack (`AURORA_PINS`, Stage 2 from aura `94d8e6e4`, Aurora's trial).
- `patches/j616c-installer.patch` is the installer work: J616c developer admission, the
  `raw-ctxr` Recovery boot mode for aura's raw Stage 1 (upstream's own `macho` mode serves other
  M4 Macs), the J616c's 27.2 (26B123) stub firmware and no other, and camera tuning collection on
  every Mac. Apply it to a checkout of omacom/omarchy-mac-installer at `e0aa53fd` (main,
  2026-11-22; JOURNEY 9.57). Commit installer changes back into this patch, so the repo stays the
  source.
- `tools/image/` holds files the derivation installs into the image, such as `omarchy-esp-generator`;
  `tools/tests/` has their tests (plain Bash, run on Linux).
- `LICENSE` is MIT for this repo's own work. The patches in `patches/` change other projects and
  stay under those projects' licenses (omacom's repos are MIT, as is asahi-scripts).
- `patches/omarchy-mac-boot-aurora.patch` teaches omarchy-mac-boot's boot check Aurora's Stage 2
  (OMS-16), against omacom/omarchy-mac-pkgs `28abebe`; sent upstream as omacom/omarchy-mac-pkgs#150. `patches/README.md` gives each patch's base
  and how to apply and test it.
- `patches/omarchy-lock-fingerprint-scanning.patch` makes omarchy-shell's lock screen show the
  fingerprint reader matching a finger (the icon pulses and the field says "Checking…" while the
  Secure Enclave matches), turns the icon red for a rejected finger, and holds the idle blank while
  a finger is on the reader (OMS-36, JOURNEY 9.48 to 9.51), against omacom/omarchy `b20d787`; sent upstream
  as omacom/omarchy#19537. Not part of the image: the shell comes from Omarchy itself, so it
  reaches the Mac through upstream.
- `docs/aurora-package-audit.md` sorts every `[aurora]` package for this Mac: already used, a candidate
  for a report gap (and which task), Omarchy's own, left out, not for this Mac, or opt-in, and lists the
  name collisions `[aurora]` causes by being first. It also covers the kernel dependency
  (Aurora's 7.3 kernel, until omacom's 7.3 carries the J616c).
- `tools/aura-usb/` sends a Stage 2 to aura over the USB-C cable and captures its console. Its
  README has setup, steps and the one thing this path can't test.
- `tools/qemu-user/` is the patched qemu-user that runs x86-64 containers (OMS-41, JOURNEY 9.53):
  `apply-oms41.py` changes a pristine qemu 11.1.3 tree (47-bit guest layout, Linux AIO passthrough,
  and the upstream `trapno` fix `586284af4c2c`), `build-qemu-x86_64` builds the static binary on an
  aarch64 host with Docker, `pferr.c` shows what a guest sees for a write to a `PROT_NONE` page, and
  `mmaptest.c` (a static x86-64 program) checks the guest layout cases from the PR's review (JOURNEY 9.56).
  Drop the backport block when moving to qemu 11.2.
  `aiotest.c` checks the AIO cases, and `aioharness.sh` hands it an address in QEMU's own memory.
  The image no longer uses its binary: the same three fixes now ship as patches in omacom/omarchy-pkgs
  `qemu-user-static` (QEMU 11.1.3): #3505 (source build, `1002`), #3602 (`1000`) and #3603 (`1001`),
  merged for the derivation's input (JOURNEY 9.55, 9.56).
- `tools/vm-timer-probe/` has the KVM guest-timer probes (OMS-42, JOURNEY 9.54): a module that checks
  `VM_TMR_FIQ_ENA_EL2` writes on every core (refuses to stay loaded) and a tracefs script for a
  hanging 2-vCPU guest. Both run at the Mac with sudo.
- `.agents/skills/sync-upstream-prs/` (linked from `.claude/skills/sync-upstream-prs`) is the
  repo skill for auditing Allan's Omarchy/Aurora upstream PRs, handling CI/review feedback,
  keeping PRs mergeable, syncing matching `patches/*.patch` files, and mirroring merged/closed
  upstream PRs in this repo; its offline tests are in `tools/tests/sync-upstream-prs-test.sh`
  (OMS-76).
- After a reinstall, Allan's own setup of the Mac (remote access, git, the development tools) comes
  from a script kept on dev-machine-01 at
  `~/.local/share/omarchy-mac-setup/`, outside git: it carries credentials, so it is never
  committed, and `.gitignore` refuses its file names (OMS-39). Its README has the steps.
- Build outputs (engine, payloads, signed catalog, app, package) are too large for the repo. They
  are rebuilt from the patch and the scripts above; JOURNEY section 8 records how.

## Machines

| Machine | Reach it | Role |
| --- | --- | --- |
| The M4 Max, macOS | `allanclempe@allans-macbook-pro` over SSH | Builds the engine, app and installer package (Xcode), and runs the Lima build VM `omarchy-builder` for the image |
| The M4 Max, Omarchy | `clempe@clempe-apple-macbookpro-1` over Tailscale SSH since the 2026-11-29 install (the name changes with each fresh install; find the online one in `tailscale status`) | The J616c system under test. No passwordless sudo; the ESP is root-only (`umask=0077`) |
| The M5 Pro, Omarchy | Omarchy Mac Lab MCP (`omarchy-mac-lab`, device `m5pro14`; `J714s`, `T6050`) | The J714s system under test (since 2026-12-08), enrolled in the Mac Lab so everything is managed via MCP (`lab_status`, `lab_lease`, `lab_exec` as root instead of SSH, `lab_run`/`lab_wait`/`lab_logs` for kernel builds and tests). Runs the M5 candidate image with `m5-boot-guard` and `96-omarchy-j714s-boot-ctxr.hook`; ESP is root-only (`umask=0077`) |
| dev-machine-01 | local | Linux host on the other end of the USB-C cable for `tools/aura-usb/` |

The Mac is in one OS at a time, so only one of its two rows answers at once.

## The installed Mac (acceptance install, 2026-11-29)

Installed from `build/oms30/Omarchy-J616c-Developer.pkg` (app 2.3.22, payload from edge channel
`omarchy-edge-4853c75f5f99`, before omarchy#20404) with no hand step (JOURNEY 9.68, 9.69), on the
macOS 27.2 (26B123) stub. Recovery enrolled aura `v1.0.0b17`'s Mach-O Stage 1 in upstream's `macho`
mode (padded, `kmutil --compress`). Stage 2 comes from the pinned `v1.0.0b17` build
(`/usr/local/lib/aura/m1n1-5a244b5bcbaf.bin`, `M1N1=` in `/etc/default/update-m1n1`, stock
update-m1n1), with `/etc/omarchy-mac-boot/owner-boot-chain`. `IgnorePkg = linux-aurora
linux-aurora-headers aquamarine hyprland hyprpm omarchy-hyprland-titlebars` keeps the patched
builds. The first `omarchy update` moved the login screen from SDDM to greetd (omarchy#20404).

Known-good values: ESP `nvme0n1p4`, PARTUUID `e137146e-a21b-4886-9c40-b3b147beb20a`; Boot
`nvme0n1p5`, PARTUUID `86be6da2-3349-4860-8f08-4a140735c657`; root LUKS `nvme0n1p6`, PARTUUID
`562477b6-8933-4dd3-8347-c491da74f024`; camera setfile `isp_2224_01XX.dat` sha256
`dce21e48ccd35f54…`. Every Omarchy ESP has FAT serial `4F4D-5801`.

## The installed M5 Pro (J714s, baseline 2026-12-08, updated 2026-12-09)

MacBook Pro 14" M5 Pro (`J714s`, `T6050`, 15-core CPU, `Apple M5 Pro (G17S B1)` Vulkan 1.4.363,
24 GB unified memory, 1 TB NVMe), installed from `betizzel/omarchy-m5` Release 11 (`omarchy-j714s-11`,
macOS 27.2 stub) and upgraded via the signed `[omarchy-m5]` repo (`JOURNEY-M5.md` M5.1–M5.6):

- **Mac Lab (`omarchy-mac-lab` MCP):** enrolled as `m5pro14` (`ready` on `7.3.0-17.v272-28-ARCH`).
  Manage everything through the `omarchy-mac-lab` MCP tools instead of SSH: check state with
  `lab_status`, acquire/hold a lease with `lab_lease`, run root shell commands with `lab_exec`
  (never pass secrets — exec command text is kept for 12 months), and build/test kernels with
  `lab_run` → `lab_wait` → `lab_job` / `lab_logs` (each run stages beside known-good, boots once,
  and reverts; if the device enters `needs_hands`, stop and tell Allan rather than retrying).
- **Boot chain:** padded Aura Mach-O Stage 1 → confined Stage 2 `/boot/efi/m1n1/boot-ctxr.bin`
  (`m1n1-aurora 1.6.1.aurora25.v272-1`, SLC on + GPU OPPs, maintained by
  `96-omarchy-j714s-boot-ctxr.hook` / `/usr/local/lib/omarchy-j714s/update-boot-ctxr`) →
  `uboot-aurora 2026.07.aurora6.j714s3-1` → Limine `12.11.3-1` → `linux-aurora 7.3.0.aurora17.v272-28`.
  `/usr/share/libalpm/hooks/00-omarchy-m5-boot-guard.hook` blocks replacing the 4 M5 boot packages
  (`linux-aurora`, `m1n1-aurora`, `uboot-aurora`, `omarchy-aurora-firmware`) with non-M5 builds.
- **Display, `greetd` & Hyprland:** two-card split (`platform-2300000000.gpu-card` +
  `platform-display-subsystem-card`) driven via `aurora-m5-display-env` (`AQ_DRM_DEVICES`,
  `AQ_NO_MODIFIERS=1`, `MESA_LOADER_DRIVER_OVERRIDE=zink`, `ASAHI_M5_BRINGUP=1`) and `hyprland-m5
  0.57.2-6` (rebased onto `omarchy/hyprland 0.57.2-17` against `libhyprgraphics.so=7-64`,
  `patches/omarchy-m5-hyprland-0.57.2-6.patch`, `omarchy-hyprland-titlebars 0.7.4-6` loaded). Runs
  `greetd 0.10.3-2.1` (`omarchy 4.6.0-2`, `omarchy-settings 4.6.0-3`) with
  `tools/image/60-aurora-m5-display.sh` (`/etc/profile.d/`) and
  `tools/image/20-aurora-m5-wait-for-display.conf` (`greetd.service.d/`) so both the `greeter`
  Hyprland login screen and autologin session use the two-card DCP display (`JOURNEY-M5.md`
  M5.8–M5.9).
- **Upgrade rules:** `[omarchy-m5]` (`/etc/pacman.d/omarchy-m5.conf`) must stay above `[omarchy]`
  in `/etc/pacman.conf` (maintained by `~/.config/omarchy/hooks/pre-refresh-pacman.d/omarchy-m5`;
  retired `[asahi-alarm]` has been dropped by `omarchy-mac-drop-asahi-alarm`). Run
  `bash tools/j714s-upgrade-check.sh` before `omarchy update`; all five `hypr*` holds have been
  dropped after installing `hyprland-m5 0.57.2-6` (`JOURNEY-M5.md` M5.9).
- **Status (`JOURNEY-M5.md` M5.6–M5.26):** `omarchy 4.6.1-1`, `omarchy-settings 4.6.1-1`,
  `omarchy-mac 0.2.13-4` (`aurora-touchid-rearm 20261128-1`), `omarchy-mac-boot 20261206-1`
  (OMS-68 `growfs` fix, `97-omarchy-mac-boot-ctxr.hook`), `hyprland-m5 0.57.2-6`, `hyprgraphics
  0.8.0-1`, and `omarchy-hyprland-titlebars 0.7.4-6` are installed and verified live; both
  `apple-avd` VA-API H.264 decode (`454 fps`) and `apple-ave` H.264 encode (`102–103 fps`) work
  live; **Touch ID (`apple_sep` `T6050/J714s`, `xart_guard=1`, `aurora-sep`, `libfprint-aurora`,
  `omarchy-apply-lock`) is enabled and verified end-to-end across enroll, lock-screen unlock,
  reboot Catacomb restore (`aurora-sep status` `23/23 PASS`), and post-reboot match (`OMS-96`,
  `M5.26`)**; sleep stays `s2idle` (`aurora-silicon/linux#3419`); `vulkan-aurora 20261208`'s
  non-fatal `DRM_IOCTL_ASAHI_VM_BIND` (`flags=0x22`) warning is the `DRM_ASAHI_BIND_CACHED` probe
  from its port of open PR `aurora-silicon/mesa#1631` against pre-`75ba30cbbf` `v272-28`
  (`patches/mesa-hk-quiet-cached-bind-probe.patch`).

## Working rules

- **This repo is public.** Anyone can read every file, every commit on every branch, and every
  PR's text, and a commit stays in the history after the file is changed. Keep out of all of
  them: Wi-Fi network names (write "a home mesh network"), addresses on the home network, where
  Allan lives, device serial numbers, credentials and tokens, other people's private details, and
  anything from the team's private Basecamp beyond what its authors made public. If something
  private gets committed, stop and tell Allan: taking it out means rewriting history (OMS-21).
- Anything that writes to the Mac's disk, ESP, boot policy or 1TR needs Allan's approval first,
  with a backup and an undo path stated.
- Copy identifiers (PARTUUIDs, hashes, serials) from command output, character for character.
  Reading them off a photo produced a wrong PARTUUID once (JOURNEY 9.14).
- Commands Allan types on the Mac go in one block, read-only checks before writes, with the
  expected output stated.
- Nothing goes upstream (omacom, aurora-silicon) without Allan's go-ahead. When it does, send
  each change to the project that owns it:

  | Change | Goes to |
  | --- | --- |
  | Kernel: drivers, device trees (`t6041-j616c.dts`, `t6050-j714s.dts`), kernel config | a PR on aurora-silicon/linux, never omacom/linux-aurora |
  | aura (Stage 1 and 2), Mesa, U-Boot, `[aurora]` packaging (alarm-aurora) | the aurora-silicon repo for it |
  | The installer: admission, boot modes, engine, ESP creation | omacom/omarchy-mac-installer |
  | Omarchy Mac packages, such as omarchy-mac-boot's boot check | omacom/omarchy-mac-pkgs |

  Before opening one, check that no open PR carries kernel work into an omacom repo; move any
  such PR to aurora-silicon/linux.
- Questions only the M team, Aurora or others can answer go in `docs/questions-for-the-team.md`,
  with enough context to ask them cold. Move a question to **Answered** when it's settled. That
  file sums up private team discussion, so it stays on this machine: `.gitignore` excludes it.
  Never commit it, and don't quote it in public files.
- **AI: follow each repository's own rules.** Before writing a commit, PR, issue or comment for
  any repository, read what that repository says about AI and follow it over any tool default:
  for example its `AGENTS.md`, `CONTRIBUTING.md`, PR template, or the guidelines it links. This one:
  no Claude Code or AI credit lines anywhere, not in files, code comments, commit messages (no
  `Co-Authored-By` trailer), PR descriptions or reviews. Write plain PR and issue comments with
  no callout banner, model name, or tool attribution; only when a repository or platform
  explicitly requires disclosing agent authorship, prefix the comment with `[Allan's agent]`.
  aurora-silicon: no AI attribution anywhere
  (aurora-silicon/agent-guidelines' pre-PR checklist and `policy/pr-structure.md`): human author and
  human `Signed-off-by` only, checked in CI. Its IP policy (`policy/ip-and-tainted-data.md`) also
  keeps Apple's material out of public text: no disassembly, no Apple symbol names beyond what is
  needed to interoperate. Justify a value from our own traces, the ADT and hardware runs.
  Its PRs target `main` from a `fix/` or `feat/` branch and follow its PR structure
  (`What`/`Tested`/`Risk`/`Not yet`); see aurora-silicon/agent-guidelines.

## Tasks

Track work in **Clocktopus**, project **OMarchy Silicon**, task keys `OMS-<n>`. Create tasks there
with Clocktopus's `create_task`, not in Linear: this project declares no tracker prefixes. Name
branches after the key (`oms-12-short-title`) and use it as the commit scope (`fix(oms-12): …`) so
work is attributed.

## Soak test week

Baseline: the post-install test report,
https://omarchy-m-testing.org/reports/KkjcZekcyQ9BDAs9oYr7HoTn (omarchy-m-test 0.1.15,
2026-11-14): 47 pass, 0 fail, 12 gaps, 14 skips. GPU passes on Aurora's driver (OpenGL 4.6,
"Apple M4 Max (G16C B1)", glmark2 1074, vkmark 2897). The report's gaps are where to look first:

- Speakers: `speakersafetyd.service` failed, so there's no speaker DSP sink and the amps stay locked.
- Touch ID and SEP unavailable; ambient light sensor not read; keyboard light follows no sensor.
- Video: no hardware decode (VA-API fails; mpv decodes in software).
- Wi-Fi first join on 5 GHz didn't associate within 45 s of a driver reload.
- Unclaimed device-tree nodes (`apple,mesa-fingerprint`, `apple,t6041-display-power`) and a missing
  `rtl_nic/rtl8153b-2.fw` for a USB Ethernet adapter.
- `gpu.driver` and `gpu.vulkan` flag a missing *asahi* driver: the tool expects asahi, while this
  Mac runs Aurora's `aurora` driver, which works.

Log each soak-test observation in `JOURNEY.md` with date, what Allan was doing, and the evidence
(`journalctl`, `dmesg`, a re-run of the relevant `omarchy-m-test` check). Anything to fix becomes
an `OMS` task.

### Running `omarchy-m-test`

The test tool comes from maralcbr/omarchy-m-testing; a fresh install doesn't have it. Allan
installs it at the Mac, as his user (not root). The installer fetches the latest tagged release,
checks its ssh-ed25519 signature against the key pinned in the installer, and installs under
`~/.local/share/omarchy-m-test`, linked from `~/.local/bin`. Running it again upgrades.

```
curl -fsSL https://omarchy-m-testing.org/install | bash
omarchy-m-test --dry-run                        # a full run that writes the report but never uploads
omarchy-m-test --skip network,power,sleep       # the run without the disruptive sections
```

- Run it at the Mac's own seat in the Hyprland session: the video, display, camera and other
  human checks need the desktop and are skipped over SSH. `--unattended` runs only the automatic
  checks, for a run over SSH.
- What a run changes: it may install temporary test packages with sudo (removed at the end;
  never kernel, firmware or boot packages), reloads `brcmfmac` in the network section, sets and
  restores the battery charge limit in the power section, and asks for a lid-close sleep test.
  Skip `network`, `power` and `sleep` unless those are what's being tested. Sections: boot,
  hardware, graphics, video, display, audio, network, sleep, input, touch-id, camera, ports,
  power, cpu, thermal, sensors, storage, benchmarks.
- It asks before uploading. An uploaded report is public on omarchy-m-testing.org; the tool
  scrubs addresses, network names, serials and hostnames first. Upload only a run Allan wants
  public, and record the report's URL in `JOURNEY.md`. For a check of one section, use
  `--dry-run` and quote the result from the local report.
- The tool expects the asahi GPU driver, so `gpu.driver` and `gpu.vulkan` report a gap on this
  Mac whatever happens (OMS-8).
