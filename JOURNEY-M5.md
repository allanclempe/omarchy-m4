# Journey: Omarchy on the MacBook Pro 14" M5 Pro (J714s)

Running log for bringing up, maintaining, and owning the Omarchy build on the **MacBook Pro 14-inch
with M5 Pro** (board `J714s`, SoC `T6050`). This is the M5 Pro companion to [`JOURNEY.md`](JOURNEY.md),
which stays the chronological log for the MacBook Pro 16" M4 Max (`J616c`, `T6041`).

Add new findings as the next numbered section (`### M5.N Title (date)`). Record corrections in a
later section rather than rewriting history. Keep private details out of this file (no Wi-Fi SSIDs,
home IPs, device serial numbers, LUKS UUIDs, credentials, or private team discussion).

---

## 1. Baseline install and hardware inventory (2026-12-08)

### M5.1 Ownership handover and initial system audit (2026-12-08)

- **Machine:** MacBook Pro 14" M5 Pro (`J714s`, chip `T6050`, macOS 27.2 stub).
  - **CPU:** 15 cores online (`0–14`), Apple M5 Pro (`10` cores up to `4380 MHz` + `5` cores up to
    `4608 MHz`), arm64 features include `mte`, `sme`, `sme2`, `sme2p1`, `bf16`, `i8mm`.
  - **Memory:** 24 GB unified memory (`21 GiB` visible to Linux, plus `21.9 GiB` zram swap).
  - **Storage:** 1 TB NVMe (`nvme0n1`, `931.8G`):
    - `nvme0n1p1` (550M, iSCPreboot / Apple)
    - `nvme0n1p2` (798.3G, macOS APFS)
    - `nvme0n1p3` (5.6G, macOS 27.2 stub)
    - `nvme0n1p4` (500M, Omarchy FAT ESP, serial `4F4D-5801`, mounted at `/boot/efi`, `umask=0077`)
    - `nvme0n1p5` (2G, ext4 `/boot`, `UUID=4f4d5801-424f-4f54-8000-000000000001`)
    - `nvme0n1p6` (119.9G, LUKS2 `/dev/mapper/root`, btrfs subvolumes `@`, `@home`, `@log`, `@pkg`)
    - `nvme0n1p7` (5G, Apple Recovery)
- **Starting image:** `betizzel/omarchy-m5` candidate test image built `2026-11-28`, installed on
  `2026-12-08`, configured for `[omarchy]` edge (`https://pkgs.omarchy.org/edge/$arch`).
- **Key installed candidate packages (all 15 pinned in `/etc/pacman.conf` `IgnorePkg`):**

  | Package | Installed version | `[omarchy]` edge version | Notes |
  | --- | --- | --- | --- |
  | `linux-aurora` | `7.3.0.aurora17.v272-23` | `7.3.0.aurora11-1` | M5 kernel (`t6050-j714s.dtb`, `7.3.0-17.v272-23-ARCH`) |
  | `m1n1-aurora` | `1.6.1.aurora24.v272-4` | `1.6.1.aurora23-5` | Aura J714s Stage 2 (`m1n1.bin`) + Mach-O Stage 1 |
  | `uboot-aurora` | `2026.07.aurora6.j714s3-1` | `2026.07.aurora12-1` | J714s normal-chain U-Boot with live ANS adoption |
  | `omarchy-aurora-firmware` | `20261014.j714s16-4` | `20261014-8` | M5 boot guard, two-card display env, J714s audio/camera/sleep/Wi-Fi |
  | `hyprland-m5` | `0.57.2-5` | none (`hyprland 0.57.2-16`) | Omarchy `0.57.2-7` + direct-scanout latch + alpha-only primary planes + EDID primaries guard |
  | `aurora-sep` | `1.17.g8679514f4dff-1` | none | SEP loader & Touch ID integration |
  | `libfprint-aurora` | `1.94.100-1` | none | Aurora `sep-bio` v4/v5 fingerprint driver |
  | `aurora-speaker-upgrade` | `0.1-16` | none | Automatic migration gate to `speakerguardd-v2` |
  | `speakerguardd-v2` | `1.0.0alpha.1-41.1` | none | In-graph speaker protection preview |
  | `omarchy-brightness-auto` | `0.1.20261118-1` | none | ALS auto-brightness helper |
  | `wluma` | `5.0.4-1` | none | Wayland ALS brightness daemon |
  | `omarchy` | `4.5.0-3.7141` | `4.6.0-2` | Pinned in test image; `4.6.0-2` migrates SDDM → `greetd`/`sway` |
  | `omarchy-settings` | `4.5.0-3.7141` | `4.6.0-3` | Pinned with `omarchy` |
  | `omarchy-mac` | `0.2.3-2` | `0.2.13-4` | Predates `aurora-touchid-rearm` (`0.2.12-1`) |
  | `omarchy-mac-boot` | `20261104-1` | `20261206-1` | Predates `aurora-scripts` and OMS-68 `growfs` fix |

- **Other notable installed packages:** `mesa-aurora` and `vulkan-aurora`
  `1:26.3.0_devel.20261122.232644.e705eca833f-1`, `aquamarine 0.16.0-1.2`,
  `omarchy-hyprland-titlebars 0.4.0-6`, `limine 12.11.1-1`, `asahi-scripts 20261023-1`,
  `aurora-audio 4.1.aurora3-3`, `alsa-ucm-conf-aurora 10.aurora3-1`, `speakerguardd 0.1.0.aurora3-1`,
  `speakersafetyd 2.0.1-1`.
- **Kernel command line flags specific to M5 bring-up:**
  `macsmc.m5_pcio_budget=2 macsmc.m5_n1_budget=3 pd_ignore_unused clk_ignore_unused m5_pmgr_ro m5_pmgr_allow=ans,gpx,afr,gfx,apcie_gp,fab6_soc,apcie_sys_gp,apcie_phy_sw,aphy_gp_aus5_a,aphy_gp_aus5,fpwm0 nvme_apple.flush_interval=0 idle=nop arm64.nowfxt user4k=on`.

### M5.2 Hardware subsystem status on baseline (2026-12-08)

Read-only probes run directly on the live J714s (`7.3.0-17.v272-23-ARCH`):

- **Display & GPU (two-card DCP + Zink/Vulkan):**
  - DRM splits into two nodes: `/dev/dri/by-path/platform-2300000000.gpu-card` (`card1`,
    `renderD128`) and `/dev/dri/by-path/platform-display-subsystem-card` (`card2`, `appledrm` DCP).
  - Live Vulkan `libvulkan.so.1` probe with `ASAHI_M5_BRINGUP=1` reports:
    `Apple M5 Pro (G17S B1) | Vulkan 1.4.363 | vendor=0x10005 device=0x6050`.
  - Because `appledrm` takes linear buffers only on the two-card M5 DCP hand-off,
    `/usr/lib/omarchy-aurora/aurora-m5-display-env` exports:
    `AQ_DRM_DEVICES=/dev/dri/by-path/platform-display-subsystem-card`, `AQ_NO_MODIFIERS=1`,
    `MESA_LOADER_DRIVER_OVERRIDE=zink`, `ASAHI_M5_BRINGUP=1`.
  - The user Hyprland session receives these via
    `/usr/lib/systemd/user-environment-generators/60-aurora-m5-display`, and SDDM receives them
    via `/etc/sddm.conf.d/60-aurora-m5-display.conf` → `/usr/lib/omarchy-aurora/start-hyprland-m5`.
- **Hardware video decode (`apple-avd`) — PASS:**
  - `/usr/lib/dri/aurora_drv_video.so` → `v4l2_request_drv_video.so` is present.
  - Live `LIBVA_DRIVER_NAME=aurora ffmpeg -hwaccel vaapi -hwaccel_device /dev/dri/renderD128`
    decoded a 1280×720 H.264 clip via `/dev/video14 [avd]` (`/dev/media1`), `NV12` capture:
    `30/30` frames in `0.02 s` (`46.5x` realtime, 0 errors).
- **Hardware video encode (`apple-ave`) — GAP:**
  - `/dev/video11` opens as `driver 'apple-ave' on card 'Apple AVE video encoder' in mplane mode`
    and negotiates `output=NV12/nv12 capture=H264/none` (and `HEVC/none`), then fails both H.264
    and HEVC at `VIDIOC_STREAMON failed on capture context` with `Operation not supported`
    (`EOPNOTSUPP`, `0` frames encoded). Needs kernel/firmware investigation on `T6050` (analogous
    to OMS-48 on `T6041`).
- **Camera, JPEG, ProRes, and Neural Engine:**
  - `apple_isp` (`/dev/video0`, `/dev/media0`) is loaded, and `aurora-j714s-camera-setfile`
    extracted both `isp_2224_01XX.dat` and `isp_2226_02XX.dat` (`28,672 B` each) into
    `/usr/lib/firmware/updates/apple/` from the macOS System volume (`apfs_ro`, read-only).
  - `apple_jpeg` (`/dev/video12`, `/dev/video13`), `apple_prores` (`/dev/video10`), and Neural
    Engine (`ane_t6021` + `ane_h16_{hwx,load,preload,program}`) modules are loaded. Live capture and
    ANE inference benchmarks are pending.
- **Audio:**
  - ALSA exposes card 0 `AppleJ714HPAI` (`snd_soc_t8152_aop_audio`), card 1 `AppleJ714`
    (`snd_soc_macaudio`, 6× `snd_soc_tas2764`, `snd_soc_cs42l84`), and cards 8–10 USB-C DisplayPort
    audio (`apple_dcp`).
  - `aurora-speaker-upgrade.service` is configured to auto-migrate to `speakerguardd-v2` at boot
    once `AppleJ714` registers and the parity/self-check gate passes.
- **Wireless, USB-C/Thunderbolt, SD, ALS:**
  - Apple N1 wireless (`apple_centauri`, `apple_centauri_t6050`, `btcentauri_t6050`), with Wi-Fi
    power save enabled (`wifi.powersave = 3` in `/etc/NetworkManager/conf.d/zz-j714s-wifi-powersave.conf`).
  - `thunderbolt_apple`, `atc_t6050_dp`, `phy_apple_atc`, `dwc3_apple`, `sdhci_pci`/`sdhci_uhs2`,
    and `aop_als` are loaded.
- **Sleep:**
  - Pinned to `s2idle` by `/usr/lib/tmpfiles.d/j714s-mem-sleep-s2idle.conf`. Deep sleep probes on
    `v272-23`, but on the 15-core M5 Pro the PMP fails to come back after a deep wake and CPUs stay
    capped around `1.3 GHz` until reboot (`aurora-silicon/linux#3419`).
- **Touch ID & PAM re-arm:**
  - `aurora-sep 1.17.g8679514f4dff-1` and `libfprint-aurora 1.94.100-1` are installed.
  - Running `bash tools/touchid-rearm-check.sh` reports `FAIL (5 issues)`: `omarchy-mac 0.2.3-2`
    predates `aurora-touchid-rearm` (`pam_aurora_touchid.so` absent; PAM stacks unwired).
- **Root `systemd-growfs` on LUKS2 (OMS-68 overlap):**
  - Running `bash tools/growfs-luks-check.sh --log /dev/null --skip-systemctl` confirms `/etc/fstab`
    still carries `x-systemd.growfs` on the encrypted btrfs root and `omarchy-mac-boot 20261104-1`
    ships unpatched `omarchy-mac-encrypt`, `factory-reset.sh`, and `omarchy-mac-snapshot-check`.

---

## 2. Boot chain, Stage 2 confinement, and update guards (2026-12-08)

### M5.3 How the J714s boots and protects its boot chain (2026-12-08)

```
aura Stage 1 (padded Mach-O, enrolled in 1TR)
  → aura Stage 2 (/boot/efi/m1n1/boot-ctxr.bin)
    → U-Boot (uboot-aurora 2026.07.aurora6.j714s3-1, live ANS adoption)
      → Limine (12.11.1-1)
        → linux-aurora 7.3.0.aurora17.v272-23 (UKI)
```

- **Stage 2 confinement hook:** `/etc/pacman.d/hooks/96-omarchy-j714s-boot-ctxr.hook` runs
  `/usr/local/lib/omarchy-j714s/update-boot-ctxr` after `95-m1n1-install.hook` (`update-m1n1`),
  keeping `/boot/efi/m1n1/boot-ctxr.bin` in step with `/boot/efi/m1n1/boot.bin` (handling either
  unified `ESP_STAGE2=1` `m1n1.bin` or split `m1n1-ctxr.bin`).
- **ESP / `/boot` mount generator:** `/usr/lib/systemd/system-generators/aurora-boot-mounts-generator`
  (from `omarchy-aurora-firmware`) reads `/proc/device-tree/chosen/asahi,efi-system-partition` and
  writes early `boot-efi.mount` and `boot.mount` units for the booted install's ESP and the
  immediately following `OMARCHY_BOOT` ext4 partition (same design goal as `tools/image/omarchy-esp-generator`
  on J616c).
- **M5 boot package guard:** `/usr/share/libalpm/hooks/00-omarchy-m5-boot-guard.hook` runs
  `/usr/lib/omarchy-aurora/m5-boot-guard packages` `PreTransaction` (`AbortOnFail`). It rejects
  removing or replacing `linux-aurora`, `m1n1-aurora`, `uboot-aurora`, or `omarchy-aurora-firmware`
  with any version that does not match `[.](v272|up273|j714s)`. It also rescues `/etc/pacman.conf.bak`
  to `/etc/pacman.conf.j714s-pinned` if `omarchy refresh pacman`, a channel switch, or
  `omarchy reinstall` overwrites `/etc/pacman.conf`.

---

## 3. First `omarchy update` audit and upgrade tooling (2026-12-08)

### M5.4 Why `omarchy update` fails on `hyprgraphics 0.8.0-1` and how to unblock it (2026-12-08)

- **Observed failure (`2026-12-08 22:59:48`, `/var/log/pacman.log`):**
  Keyring sync upgraded `archlinux-keyring` (`20260909-1 -> 20261204-1`) and `omarchy-keyring`
  (`20251027-1 -> 20261203-1`), then `pacman -Syu` aborted before starting any transaction:
  ```
  error: failed to prepare transaction (could not satisfy dependencies)
  :: installing hyprgraphics (0.8.0-1) breaks dependency 'libhyprgraphics.so=6-64' required by hyprland-m5
  ```
- **Root cause:** `hyprland-m5 0.57.2-5` is pinned in `IgnorePkg` and linked against
  `libhyprgraphics.so=6-64` (`hyprgraphics 0.7.0-1`). Arch Linux ARM `extra` bumped `hyprgraphics`
  to `0.8.0-1` (`libhyprgraphics.so=7-64`) along with `hyprtoolkit 0.8.0-1` (`libhyprtoolkit.so=8-64`),
  `hyprland-guiutils 0.2.2-8`, and `xdg-desktop-portal-hyprland 1.5.0-3`. In addition,
  `omarchy/omarchy-hyprland-titlebars` bumped `0.4.0-6 -> 0.7.4-5` against `omarchy/hyprland 0.57.2-16`
  (C++ plugin ABI risk against `hyprland-m5 0.57.2-5`, which is based on `0.57.2-7`).
- **Simulation check:** Adding those 5 Hyprland-ABI companion packages to `IgnorePkg`
  (`hyprgraphics hyprtoolkit hyprland-guiutils xdg-desktop-portal-hyprland omarchy-hyprland-titlebars`)
  on a temporary copy of `/etc/pacman.conf` makes `pacman --config <tmp> -Sup` resolve cleanly
  (`exit 0`, `109` pending packages, including `mesa-aurora`/`vulkan-aurora` `20261207`,
  `aquamarine 0.16.0-1.5`, `aurora-scripts 20261023-8`, `aurora-audio 4.1.aurora4-1`,
  `speakersafetyd 3.0.0-1`, `speakerguardd 0.1.12.aurora1-1`, `qemu-user-static 1:11.1.3-2`,
  `limine 12.11.3-1`, `chromium 158.0.8127.107-3`).
- **`avd-fw` advisory:** `avd-fw 0.2.aurora4-1` is in that pending set while
  `omarchy-aurora-firmware 20261014.j714s16-4` owns `/usr/lib/firmware/apple/avd-fw-v5-t2.bin`. If
  `avd-fw 0.2.aurora4-1` also ships `avd-fw-v5-t2.bin`, pacman will report a file conflict; holding
  `avd-fw` in `IgnorePkg` avoids it until `omarchy-aurora-firmware` drops the file.
- **Why `omarchy 4.6.0-2` needs care before unholding:**
  `omarchy 4.6.0-2` migrates from SDDM to `greetd` + `sway` (`wlroots0.20`). On this J714s image,
  only SDDM (`/etc/sddm.conf.d/60-aurora-m5-display.conf` → `start-hyprland-m5`) and the user's
  `uwsm` session (`60-aurora-m5-display`) carry the M5 two-card DCP display environment. There is
  no `greetd` / `wlroots` wrapper in `/etc/greetd` yet, so unholding `omarchy` without verifying or
  wrapping `greetd` risks a black greeter screen after logout (autologin `initial_session` enters
  the user session, which does run `60-aurora-m5-display`, while the greeter itself does not).
- **Read-only checker added to this repo:**
  - [`tools/j714s-upgrade-check.sh`](tools/j714s-upgrade-check.sh) audits the M5 boot guard,
    `boot-ctxr` hook, installed M5 boot package tags, `IgnorePkg` coverage, `hyprland-m5` SONAME
    compatibility (`libhyprgraphics.so` / `libaquamarine.so`) and plugin ABI holds, `omarchy` core
    hold state and `greetd` M5 display readiness, `pacman -Sup` dry-run resolution, and
    `omarchy-aurora-firmware` file-overlap checks (`avd-fw`, `alsa-ucm-conf-aurora`/`aurora-audio`);
    `--print-fix` prints exact remediation commands with backup and undo path.
  - Offline test suite [`tools/tests/j714s-upgrade-check-test.sh`](tools/tests/j714s-upgrade-check-test.sh):
    `37 passed, 0 failed`.

### M5.5 First `omarchy update` passes end-to-end with `omarchy-aurora-firmware` overlap holds (2026-12-09)

- **First commit attempt stopped on 3 upstreamed files already owned by `omarchy-aurora-firmware 20261014.j714s16-4`:**
  - `alsa-ucm-conf-aurora 10.aurora4-1`: `/usr/share/alsa/ucm2/conf.d/macaudio/MacBook Pro J714.conf`
    and `/usr/share/alsa/ucm2/conf.d/t8140-aop-audio/MacBook Pro J714 AOP Audio.conf`
  - `avd-fw 0.2.aurora4-1`: `/usr/lib/firmware/apple/avd-fw-v5-t2.bin`
  - Because `aurora-audio 4.1.aurora4-1` depends on `alsa-ucm-conf-aurora>=10.aurora4`, holding
    `alsa-ucm-conf-aurora` requires holding `aurora-audio` too. Scanning all cached pending
    packages in `/var/cache/pacman/pkg/` confirmed zero other overlaps with
    `omarchy-aurora-firmware`.
  - Upstream `[omarchy]` edge also offered replacing `m1n1-aurora 1.6.1.aurora24.v272-4` with
    `aura 1.0.0b18.r20261203-2`, which `IgnorePkg` cleanly ignored.
- **Second run with the 3 additional holds (`alsa-ucm-conf-aurora aurora-audio avd-fw`):**
  `omarchy update` completed cleanly through all 24 post-transaction hooks, shell restart, mise,
  AUR, and `omarchy-update-boot`:
  `Apple Silicon boot check: running linux-aurora 7.3.0-17.v272-23-ARCH; installed boot files match`.
- **Follow-up in tooling:** upgraded `tools/j714s-upgrade-check.sh` to flag both `avd-fw` and
  `alsa-ucm-conf-aurora`/`aurora-audio` file overlaps as `firmware_file_overlap: FAIL` (and emit
  them in `--print-fix`) instead of only warning on `avd-fw`. Once a newer `omarchy-aurora-firmware`
  drops those 3 upstreamed files, all 3 holds can be removed.

### M5.6 Enabled signed `[omarchy-m5]` repo: kernel `v272-28`, Aura `aurora25` (SLC + GPU OPPs), `j714s16-5`, and `apple-ave` H.264 encode works (2026-12-09)

- **Enabled `[omarchy-m5]`** via `betizzel/omarchy-m5`'s `tools/update-source/enable`
  (`/etc/pacman.d/omarchy-m5.conf`, signed with `E86FAF980FDC450871B7EA99FCA533429F69AE22`,
  included above `[omarchy]` in `/etc/pacman.conf`, with a `pre-refresh-pacman.d/omarchy-m5` hook).
- **Dropped the 3 temporary firmware-overlap holds** (`alsa-ucm-conf-aurora`, `aurora-audio`,
  `avd-fw`) and ran `omarchy update` + reboot. Booted cleanly into:
  - `linux-aurora 7.3.0.aurora17.v272-28` (`7.3.0-17.v272-28-ARCH`)
  - `m1n1-aurora 1.6.1.aurora25.v272-1` (System Level Cache enabled via Aura `#549`; GPU operating
    points populated from ADT via Aura `#534`)
  - `omarchy-aurora-firmware 20261014.j714s16-5` (drops the 3 upstreamed files)
  - `aurora-sep 1.17.g8679514f4dff-3`
  - `alsa-ucm-conf-aurora 10.aurora4-1`, `aurora-audio 4.1.aurora4-1`, `avd-fw 0.2.aurora4-1`
  - `mesa-aurora` / `vulkan-aurora 1:26.3.0_devel.20261208.236031.78d870ebcc3-1` (kept newer than
    `[omarchy-m5]`'s `20261127.a6853addcd0-1`; still emits non-fatal
    `DRM_IOCTL_ASAHI_VM_BIND failed: Invalid argument (vm=1, ops=1): {addr=0x5bfffcc000 range=0x4000 offset=0 handle=5 flags=0x22}`
    on Vulkan init while enumerating `Apple M5 Pro (G17S B1) | 1.4.363`)
- **Hardware H.264 encode (`apple-ave`, `/dev/video11`) now PASSES on `v272-28`:**
  `ffmpeg -f lavfi -i testsrc2=size=1920x1080:rate=30 -t 1 -pix_fmt nv12 -c:v h264_v4l2m2m -f null -`
  encoded `30/30` frames (`116 KiB`) in `0.15 s` (`6.44x` realtime, 0 errors) — resolving the
  `VIDIOC_STREAMON` `EOPNOTSUPP` gap seen on `v272-23` in `M5.2`.
- **Installed Omarchy Mac Lab (`lab v0.2.16` and `omarchy-m-test 0.2.16`)** under `~/.local/bin`
  for the baseline hardware test run.
- **Updated [`tools/j714s-upgrade-check.sh`](tools/j714s-upgrade-check.sh)** (and
  `tools/tests/j714s-upgrade-check-test.sh`, `43 passed, 0 failed`) to recognize `[omarchy-m5]`
  included above `[omarchy]` in `/etc/pacman.conf` and verify repo-served packages are not shadowed
  by `[omarchy]`.

### M5.7 First `lab test` baseline scorecard on `v272-28` + `Aura aurora25` (2026-12-09)

Run at the desktop seat: `lab test --dry-run --skip network,power,sleep` (`lab 0.2.16`, catalogue
v19, kernel `7.3.0-17.v272-28-ARCH`, `m1n1-aurora 1.6.1.aurora25.v272-1`, `mesa-aurora` /
`vulkan-aurora 1:26.3.0_devel.20261208.236031.78d870ebcc3-1`, `omarchy-aurora-firmware
20261014.j714s16-5`).

- **Scorecard:** **46 pass, 11 fail, 32 skip** (89 checks total; 0 failed systemd units, 0 firmware
  load failures, 0 driver probe errors).
- **Headline benchmarks (with SLC on via `Aura aurora25`):**
  - `benchmark.vulkan` (`vkmark`): **15,353** (`vertex` 16,710 fps, `texture` 18,210 fps, `desktop` 17,212 fps, `cube` 16,829 fps)
  - `benchmark.opengl` (`glmark2`, Zink over Vulkan): **4,989** (up from ~3,003 before SLC / Mesa `78d870ebcc`)
  - `benchmark.storage` (`fio`, LUKS2 + btrfs): **11,303 MB/s** seq read, **7,615 MB/s** seq write, **270,474 IOPS** 4K QD32 (`APPLE SSD AP1024Z`)
  - `benchmark.h264-decode` (VA-API `apple-avd`): **454 fps** (`video.h264-on-screen` PASS, zero-copy `gpu-next`/`waylandvk`, all 6 colour bars exact)
  - `benchmark.hevc-decode` (VA-API `apple-avd`): **432 fps** (`video.hevc-on-screen` PASS, all 6 colour bars exact)
  - `benchmark.h264-encode` (`apple-ave` V4L2 M2M): **102 fps** (150 frames 1080p in `1.47 s`)
  - `graphics.vulkan-spec`: Vulkan `1.4.363`, 53/53 mandatory features; `graphics.gl-spec`: OpenGL 4.6 core/compat + ES 3.2, 0 under minimum.
  - `display`: `eDP-1 3024x1964@120`, backlight `apple-panel-bl`, notch bar clear, cursor clean; `thermal`: 277 channels (hottest `51.4 °C`), 2 fans (`2317` / `2502 rpm`); `sensors`: lid-angle `112.0°`, ALS `52.2 lux` (`5496.7 K`); `cpu`: 3 clusters (`0–4` & `5–9` `300–4380 MHz`, `10–14` `300–4608 MHz`); `camera.frames`: `30/30` 1080p `nv12` frames from `apple-isp`; `audio.microphone-signal`: `omarchy_asahi_mic` peak `228`, rms `55.7`.
- **The 11 failures sorted into test-tool gaps vs real hardware/software gaps:**
  - **Test-tool (`lab 0.2.16`) false negatives (6 of 11):**
    - `gpu.opengl`: reports `no Apple GPU renderer` because `lab` does not match `zink Vulkan 1.4(Apple M5 Pro (G17S B1) (AURORA_BOREALIS))` even though hardware GL 4.6 passes (`glmark2 = 4,989`).
    - `audio.speaker-dsp`, `audio.speaker-protection`, `audio.speaker-amps-unlocked` (plus `audio.speaker-tone` skipped): speakers migrated to **`speakerguardd-v2`** (`sgv2.voicing.j714`, which `audio.default-sink` passed), so legacy `speakersafetyd`/`speakerguardd` v1 are inactive by design and `lab` does not recognize `speakerguardd-v2` yet.
    - `ane.enabled`: `ane_t6021` bound `508000000.neural-processor`, initialized `[drm] Initialized ane 3.2.0`, created `/dev/accel/accel0`, and `engines.ane` passed; `ane.enabled` flagged it because H17 ANE loads firmware lazily on first request.
    - `display.notch-strip`: flags `appledrm` exposing the notch strip (`3024x1964`), though `display.notch-bar` passed visually.
  - **Real hardware / feature gaps (5 of 11):**
    - `camera.image` (human: `no`): live `mpv /dev/video0` picture failed visual quality/orientation check despite `isp_2224_01XX.dat`/`isp_2226_02XX.dat` extraction and `30/30` frames captured.
    - `input.auto-keyboard-light` & `input.keyboard-light-follows-room`: `omarchy-brightness-keyboard-auto` is not shipped yet (same gap as J616c OMS-66).
    - `hardware.drivers`: 13 unclaimed DT nodes (`apple,atc-handoff`, `apple,mesa-fingerprint` [Touch ID not opted in yet], `apple,t6050-cluster-pwrgate`, `cache` ×9, `pci106b,1902`).
    - `sensors.motion`: no accelerometer among the 4 IIO devices.
- **Note from `packages.repositories`:** warned `[asahi-alarm]` is still in `/etc/pacman.conf` (retired repository; same cleanup as J616c OMS-67).

### M5.8 Unheld `omarchy 4.6.0-2` (`greetd`), `omarchy-mac`, and `omarchy-mac-boot` on two-card DCP (2026-12-09)

- **Audit of `omarchy 4.6.0-2` / `omarchy-settings 4.6.0-3` / `greetd 0.10.3-2.1` against J714s:**
  - `omarchy-system-login` writes `/etc/greetd/config.toml` with `[default_session]` running
    `/usr/share/omarchy/default/splash/greeter <user>` (`Hyprland --config
    /usr/share/omarchy/default/splash/greeter.lua` as user `greeter`) and `[initial_session]`
    running `/usr/share/omarchy/default/splash/login-session` (`uwsm`). `sway` is only used by
    `omarchy-splash` on busybox initramfs; Apple Silicon keeps systemd + Plymouth
    (`00-omarchy-hooks.conf`).
  - `hyprland-m5 0.57.2-5` carries every Lua API used by `greeter.lua` and `omarchy-settings
    4.6.0-3` (`hl.get_config`, `hl.on("hyprland.start", ...)`, `hl.exec_cmd`, `hl.dsp.exit()`,
    `hyprctl eval`, `misc:disable_watchdog_warning`, `cursor:invisible`), and newer options
    (`startup_hold_layer`, `hide_at_startup`, `bell_sound`) are guarded with `hl.get_config(...) ~= nil`.
  - **Two M5 gaps closed before upgrading:**
    1. `greetd` does not run systemd user-environment-generators for user `greeter`, and
       `omarchy-system-login` overwrites `/etc/greetd/config.toml` wholesale. With its default
       `source_profile = true`, `greetd` runs commands via `/bin/sh -c "[ -f /etc/profile ] && .
       /etc/profile; ...; exec <cmd>"`. Installed `/etc/profile.d/60-aurora-m5-display.sh`
       ([`tools/image/60-aurora-m5-display.sh`](tools/image/60-aurora-m5-display.sh)) to export
       `/usr/lib/omarchy-aurora/aurora-m5-display-env` dynamically, giving `greeter` the two-card
       DCP environment while keeping the `simpledrm` fallback and surviving `omarchy-system-login`
       rewrites (`greeter` is in `video` + `seat0`; `/dev/dri/renderD128` is `0666`).
    2. `omarchy-mac`'s `wait-for-display` checks `/proc/device-tree/soc/display-subsystem` →
       `platform-soc:display-subsystem-card`, while J714s exposes
       `/proc/device-tree/display-subsystem` → `platform-display-subsystem-card`. Installed
       `/etc/systemd/system/greetd.service.d/20-aurora-m5-wait-for-display.conf`
       ([`tools/image/20-aurora-m5-wait-for-display.conf`](tools/image/20-aurora-m5-wait-for-display.conf))
       to wait up to 10 s for `platform-display-subsystem-card` before starting `greetd`.
- **Upgrade & migration (managed via `omarchy-mac-lab` MCP on `m5pro14`):**
  - Removed `omarchy`, `omarchy-settings`, `omarchy-mac`, and `omarchy-mac-boot` from `IgnorePkg`
    (keeping `uboot-aurora`, the 5 `hypr*` ABI holds, and the remaining M5 runtime holds) and
    upgraded all 11 packages with zero file conflicts:
    `omarchy 4.6.0-2`, `omarchy-settings 4.6.0-3`, `omarchy-mac 0.2.13-4`,
    `omarchy-mac-boot 20261206-1`, `aurora-touchid-rearm 20261128-1`, `greetd 0.10.3-2.1`,
    `greetd-agreety 0.10.3-2.1`, `wlroots0.20 0.20.2-1.3`, `sway 1:1.12-4`, `libliftoff 0.5.0-1`,
    and `omarchy-themes-backgrounds 2026.12.01-1`.
  - `97-omarchy-mac-boot-ctxr.hook` rebuilt `/boot/efi/m1n1/boot-ctxr.bin` byte-for-byte identical
    to the backup (`10,427,638` bytes); `99-lab-only-autounlock.conf` remained in every rebuilt UKI;
    `omarchy-apple-silicon-boot-check --boot-chain` passed cleanly.
  - `omarchy-mac-drop-asahi-alarm.service` removed the retired `[asahi-alarm]` repo,
    `asahi-alarm-keyring`, and its signing key while keeping `Include = /etc/pacman.d/omarchy-m5.conf`
    above `[omarchy]`.
  - Switched display manager with `omarchy-system-login --from-sddm`, enabled `greetd.service`,
    disabled `sddm.service`, and generated `/var/lib/omarchy/login/{colors,shutdown.png}` via
    `omarchy-theme-set-splash`.
- **Live reboot & greeter verification:**
  - **Autologin desktop (`[initial_session]`):** rebooted cleanly (`0` failed systemd units,
    `greetd.service` active, `sddm.service` inactive, `speakerguardd-v2.service` active), `Hyprland`
    running as `dev` on `eDP-1 3024x1964@120` (`scale: 2`, `backend: drm`, `hardwareCursorsInUse:
    true`) with all 4 M5 display env vars.
  - **Login screen (`[default_session]`):** restarting `greetd.service` with `/run/greetd.run`
    present launched `greeter`'s `Hyprland --config /usr/share/omarchy/default/splash/greeter.lua`
    with `AQ_DRM_DEVICES`, `AQ_NO_MODIFIERS=1`, `MESA_LOADER_DRIVER_OVERRIDE=zink`, and
    `ASAHI_M5_BRINGUP=1` from `/etc/profile.d/60-aurora-m5-display.sh`, drove `eDP-1
    3024x1964@120` via `drm`, and mounted `quickshell`'s `omarchy-splash` (`greeter.qml`) full-screen
    overlay (`1512x982`, `a: 1`). Removing `/run/greetd.run` and restarting `greetd.service`
    restored `dev`'s autologin Hyprland + Quickshell session cleanly.
  - **Touch ID re-arm & OMS-68 `growfs` check:** `aurora-touchid-rearm 20261128-1`
    (`/usr/lib/security/pam_aurora_touchid.so`) and `/usr/lib/omarchy-mac/touchid-pam` (exits `0`,
    idle until Touch ID is opted in) are installed; `omarchy-mac-boot 20261206-1` carries the OMS-68
    `x-systemd.growfs` fixes in `factory-reset.sh` and `omarchy-mac-snapshot-check` (this
    pre-existing install's `/etc/fstab` still carries `x-systemd.growfs`, which logs the expected
    non-fatal `crypt_resize() ... Operation not permitted` message in `systemd-growfs-root.service`).
- **Updated [`tools/j714s-upgrade-check.sh`](tools/j714s-upgrade-check.sh)** (and
  `tools/tests/j714s-upgrade-check-test.sh`, `47 passed, 0 failed`) to recognize
  `/etc/profile.d/*.sh` exporting `aurora-m5-display-env` / `AQ_DRM_DEVICES` for `greetd` (unless
  `/etc/greetd/config.toml` sets `source_profile = false`).

### M5.9 Rebuilt `hyprland-m5 0.57.2-6` against `hyprgraphics 0.8.0-1` and dropped all five `hypr*` holds (2026-12-09)

- **Root cause (`betizzel/omarchy-m5#43`):** `hyprland-m5 0.57.2-5` was based on `omacom/omarchy-pkgs`
  `hyprland 0.57.2-7` (`libhyprgraphics.so=6-64`), so ALARM's `hyprgraphics 0.8.0-1`
  (`libhyprgraphics.so=7-64`) bump blocked `omarchy update` unless `hyprgraphics`, `hyprtoolkit`,
  `hyprland-guiutils`, `xdg-desktop-portal-hyprland`, and `omarchy-hyprland-titlebars` were all held.
- **Rebase & native build on `m5pro14` (`hyprland-m5 0.57.2-6`):**
  - Rebased `betizzel/omarchy-m5`'s `installer/recipes/hyprland-m5` (`65165e10`) onto
    `omacom/omarchy-pkgs` `hyprland 0.57.2-17` (`f77e2af5`), carrying all 8 Omarchy patches
    (adding `hypr-monitor-added-zoom`, `hypr-startup-hold`, `hypr-startup-cursor`, and
    `modeless-monitor-blur-refresh`) plus all 3 M5 DCP patches (`0001` direct-scanout latch with
    `CMonitor` latch fields kept at class end for plugin ABI compatibility, `0002` alpha-only
    scanout, `0003` degenerate EDID primaries guard). All 11 patches apply cleanly.
  - Saved the reproducible upstream patch as
    [`patches/omarchy-m5-hyprland-0.57.2-6.patch`](patches/omarchy-m5-hyprland-0.57.2-6.patch)
    (verified with `git apply --check` against `betizzel/omarchy-m5@65165e10`; not yet opened
    upstream).
  - Built `hyprland-m5 0.57.2-6` natively on `m5pro14` (`15` cores, `1m29s`), removed all five
    `hypr*` holds from `/etc/pacman.conf`, installed `hyprland-m5 0.57.2-6` alongside
    `hyprgraphics 0.8.0-1`, `hyprtoolkit 0.8.0-1`, `hyprland-guiutils 0.2.2-8`,
    `xdg-desktop-portal-hyprland 1.5.0-3`, and `omarchy-hyprland-titlebars 0.7.4-6`, and removed
    the temporary build makedepends.
- **Live verification on `m5pro14`:**
  - `ldd /usr/bin/Hyprland` links `libhyprgraphics.so.7` and `libaquamarine.so.15`; `hyprctl
    version` reports `Hyprgraphics: built against 0.8.0, system has 0.8.0`; `pacman -Sup` reports
    `0` pending packages.
  - **Greeter (`[default_session]`):** `greeter`'s `Hyprland` drove `eDP-1 3024x1964@120` with
    `quickshell`'s `omarchy-splash` overlay (`1512x982`, `a: 1`).
  - **Desktop (`[initial_session]`):** `dev`'s `Hyprland` + `quickshell` started cleanly on
    `eDP-1 3024x1964@120`, `hyprctl plugin list` confirmed `hyprbars` (`omarchy-hyprland-titlebars
    0.7.4-6`) loaded without ABI mismatch, and both `misc:startup_hold_layer`
    (`overlay:omarchy-background`) and `cursor:hide_at_startup` (`true`) are active.

### M5.10 Prepared upstream patches for M5 `greetd` display-env and display-wait (2026-12-10)

- **`patches/omarchy-m5-greetd-display-env.patch` (`betizzel/omarchy-m5@65165e10`):**
  Packages `60-aurora-m5-display.sh` into `/etc/profile.d/60-aurora-m5-display.sh` (`backup=()`)
  inside `installer/recipes/omarchy-aurora-firmware` (`pkgrel=6`), so `greetd`'s Hyprland login
  screen inherits `aurora-m5-display-env` dynamically via `source_profile = true` without editing
  `/etc/greetd/config.toml` and while keeping the `simpledrm` fallback. Uses a POSIX- and zsh-safe
  `while IFS= read -r` loop validating `KEY=VALUE` before `export` (passing `shellcheck -s sh`).
  Verified forward and reverse with `git apply --check`. **Migration note on `m5pro14`:** because
  `/etc/profile.d/60-aurora-m5-display.sh` was installed by hand in `M5.8` (unowned by pacman),
  back up and remove it before upgrading to `omarchy-aurora-firmware` `pkgrel=6` so pacman does not
  abort with `exists in filesystem`.
- **`patches/omarchy-mac-pkgs-m5-wait-for-display.patch` (`omacom/omarchy-mac-pkgs@a9934031`):**
  Extends `omarchy-mac/lib/wait-for-display` with an `elif [[ -e $proc/device-tree/display-subsystem ]]`
  branch waiting up to 10 s for `/dev/dri/by-path/platform-display-subsystem-card` (matching M5 /
  T6050's root-level DT node without changing M1–M4 behavior), plus regression tests in
  `omarchy-mac/test/display-test.sh`. Verified against `omacom/omarchy-mac-pkgs` CI checks
  (`.github/scripts/check-scope`, `.github/scripts/check-architecture-gates`,
  `omarchy-mac/test/display-test.sh`, `omarchy-mac/test/native-display-test.sh`). **Migration note
  on `m5pro14`:** remove the temporary `/etc/systemd/system/greetd.service.d/20-aurora-m5-wait-for-display.conf`
  drop-in once `omarchy-mac` ships this fix so `greetd` does not run a redundant second wait.
- Both patches are kept local to this repo awaiting Allan's go-ahead before opening upstream PRs.

### M5.11 Diagnosed `vulkan-aurora` `DRM_IOCTL_ASAHI_VM_BIND` (`flags=0x22`) warning on `v272-28` (2026-12-10)

- **Root cause (exact):**
  - `flags=0x22` is `DRM_ASAHI_BIND_READ (1<<1) | DRM_ASAHI_BIND_CACHED (1<<5)` (`0x02 | 0x20`).
  - `vulkan-aurora 1:26.3.0_devel.20261208.236031.78d870ebcc3-1` carries a port of open PR
    `aurora-silicon/mesa#1631` (PR head `ea47e1a49cef`; build commit `a903b1e094`, *hk: advertise a
    cached DEVICE_LOCAL memory type for GPU-populated weights*, not yet on `aurora-wip`). At
    physical-device init, `hk_cached_binds_supported()` (`src/asahi/vulkan/hk_physical_device.c`)
    probes a 16 KiB scratch BO (`range=0x4000`) with `DRM_ASAHI_BIND_READ | DRM_ASAHI_BIND_CACHED`.
  - **Kernel side:** `aurora-silicon/linux@75ba30cbbf` (`2026-12-07`, *drm/asahi: add opt-in
    DRM_ASAHI_BIND_CACHED user mappings (G17 PublishedRoots + G18)*) enables `Vm::cached_user_binds()`
    for `T6040`/`T6050` (G17 PublishedRoots, which includes this M5 Pro) and `T8152`. Both `v272-28`
    and `v272-29`'s `03e250c8a1d3` base (`2026-12-04`) predate `75ba30cbbf`, so the kernel rejects
    bit 5 with `-EINVAL`.
  - **Mesa side:** `hk_cached_binds_supported()` calls `agx_bo_bind()` → `agx_drm_bo_bind()`
    (`src/asahi/lib/agx_device.c:248`), which unconditionally prints `DRM_IOCTL_ASAHI_VM_BIND
    failed: ...` to `stderr` even on an expected capability-probe rejection (`-EINVAL` on pre-`75ba30cbbf`
    kernels, or `-EOPNOTSUPP` on Macs whose UAT firmware is neither G17 `PublishedRoots` (`T6040`,
    `T6050`) nor G18 (`T8152`), and on adopted VMs, even with `75ba30cbbf`).
- **Live verification on `m5pro14` (`v272-28` + `vulkan-aurora 20261208`):**
  - Live `libvulkan.so.1` probe confirmed `vkEnumeratePhysicalDevices` triggers the single
    `flags=0x22` `Invalid argument` stderr line and cleanly falls back to the 2 standard memory
    types (`type[0]: flags=0xf`, `type[1]: flags=0x7`, `memHeapCount=1`, omitting the pure
    `DEVICE_LOCAL` cached-weights type): no functional failure; rendering benchmarks in `M5.7` were
    taken on this stack (`vkmark 15,353`, `glmark2 4,989`); the cached `DEVICE_LOCAL` weights type
    is simply not offered until the kernel carries `75ba30cbbf`.
- **Fix prepared (`patches/mesa-hk-quiet-cached-bind-probe.patch`):**
  - Returns `false` early on `dev->is_virtio` in `hk_cached_binds_supported()` (where
    `agx_virtio_bo_bind` enqueues `ASAHI_CCMD_VM_BIND` asynchronously), adds `quiet_vm_bind_errors`
    to `struct agx_device`, and sets it around the single native DRM probe call, suppressing
    expected `EOPNOTSUPP`/`EINVAL` stderr spam while keeping all real `VM_BIND` errors logged.
    Verified forward and reverse with `git apply --check` against
    `aurora-silicon/mesa@78d870ebcc3ee29bec87f5a45ef0ad8602f3e0ab` (kept local awaiting go-ahead to
    post as a review suggestion on open PR `aurora-silicon/mesa#1631`, or as a follow-up PR once
    `#1631` merges).
  - Once the M5 kernel rebases past `aurora-silicon/linux@75ba30cbbf` (or backports it in `v272-30+`),
    `T6050` will also accept `DRM_ASAHI_BIND_CACHED` and expose the pure `DEVICE_LOCAL` cached
    memory type for GPU-populated weights.

### M5.12 Audited `camera.image`, Touch ID eligibility, and `lab test` M5 false negatives (2026-12-10)

- **Camera (`/dev/video0`, `apple-isp 580000000.isp`):**
  - `apple-isp` loads `apple/isp_2224_01XX.dat` (`sensor 0x958, 13 configs, platform 0x74`), and
    `/usr/lib/firmware/updates/apple/isp_{2224_01XX,2226_02XX}.dat` match `/usr/lib/firmware/apple/`
    byte-for-byte (`28,672 B` each).
  - Live `ffmpeg` capture (`1920x1080 NV12 @ 30 fps`, `10` frames) streams real converging
    auto-exposure frames (`frame[0]` Y mean `16.4` → `frame[4]` `26.6` → `frame[9]` `34.4`, Y range
    `0..98`, U `124..138`, V `123..143` in a dark room) — confirming the ISP capture pipeline is
    not blank or stuck.
  - Note: `M5.7` ran `mpv /dev/video0` *before* `M5.8` upgraded `omarchy-mac 0.2.3-2 -> 0.2.13-4`,
    whose `92-omarchy-mac-mpv-default.hook` updated `/etc/mpv/mpv.conf` to `vo=gpu-next` +
    `gpu-api=opengl` (avoiding green NV12 Vulkan imports). Re-checking `camera.image` visually at
    the desktop seat on `omarchy-mac 0.2.13-4` is the remaining human step.
- **Touch ID & `aurora-touchid-rearm`:**
  - `/run/omarchy-mac/touchid` reports **`unsupported:board`** because `/usr/lib/omarchy-mac/touchid-eligibility`
    (`omarchy-mac 0.2.13-4`) only admits M2/M3/M4 (`t8112`, `t6020`, `t6021`, `t8140`, `t8122`
    `j613`/`j615`, `t6040/j616s`, `t6041/j616c`) and does not yet include `apple,t6050` /
    `apple,j714s`.
  - `aurora-touchid-rearm 20261128-1` (`/usr/lib/security/pam_aurora_touchid.so`) and
    `/usr/lib/omarchy-mac/touchid-pam` (exits `0`) are installed and stay cleanly idle until
    `j714s` is admitted and the owner opts in.
- **`lab test` (`omacom/omarchy-maclab`) M5 false negatives fixed (`patches/omarchy-m-test-m5-gpu-opengl-ane.patch`):**
  - `gpu.opengl` (`cli/omarchy_m_test/hardware.py`): failed on `zink Vulkan 1.4(Apple M5 Pro (G17S B1)
    (AURORA_BOREALIS))` because it only checked `r.startswith("Apple")`. Patch matches anchored
    `re.match(r"^zink (?:Vulkan \d+\.\d+)?\(Apple ", r)` while keeping software Vulkan (`zink Vulkan
    1.4(llvmpipe ...)`) and `llvmpipe`/`softpipe` failing.
  - `ane.enabled` (`cli/omarchy_m_test/compute.py`): failed even though `ane_t6021` is loaded,
    `/dev/accel/accel0` exists, and `508000000.neural-processor` (`apple,t6050-ane`) is bound,
    because `ANE_NODE` / `ANE_DEVICE` only matched `*ane*` and missed `neural-processor`. This
    corrects `M5.7`'s lazy-firmware explanation: the check never saw the `neural-processor` platform
    device, so no bound device counted. Patch adds `neural-processor` / `neural-processor@*` to
    `ANE_NODE`, `ANE_DEVICE`, and `LOG_ANE`.
  - Verified against `omacom/omarchy-maclab@37c284576dc7`: `cli/scripts/check_boundary.py` (`56`
    files), `109/109` in `test_core_checks.py` + `test_compute.py` (including an end-to-end M5
    `FakeMac` `ane_result()` snapshot test and a negative `zink Vulkan 1.4(llvmpipe ...)` test),
    full standalone `cli` suite (`987` tests run, `0` failures, `5` skipped), and forward/reverse
    `git apply --check`. Kept local awaiting go-ahead before opening an upstream PR.
  - Remaining `lab test` M5 follow-ups: `speakerguardd-v2` recognition in `audio.py` / `mac-check`
    (`audio.speaker-*`), and `display.notch-strip` (same class as J616c OMS-62).

### M5.13 Added J714s image plan, derivation overlay script, and offline tests (2026-12-10)

- Added [`docs/j714s-image-plan.md`](docs/j714s-image-plan.md) documenting the verified J714s
  package set, `[omarchy-m5]` + `[omarchy]` repository ordering, minimal `IgnorePkg` holds (zero
  `hypr*` holds with `hyprland-m5 0.57.2-6`), and the five upstream-ready patches from `OMS-79`–`OMS-82`.
- Added [`tools/derive-j714s-image`](tools/derive-j714s-image) (`--root`, `--dry-run`, `--check`)
  to apply and verify the J714s rootfs overlay (`60-aurora-m5-display.sh`,
  `20-aurora-m5-wait-for-display.conf`, `/etc/pacman.d/omarchy-m5.conf` above `[omarchy]`, retired
  `[asahi-alarm]` removal, minimal M5 `IgnorePkg` holds, and boot-guard / `boot-ctxr` / `greetd`
  `source_profile` invariants), with offline tests in
  [`tools/tests/derive-j714s-image-test.sh`](tools/tests/derive-j714s-image-test.sh).

### M5.14 Upstreamed M5 patches to official `omacom/*` repos and moved `m5pro14` off `[omarchy-m5]` (2026-12-10)

- **Official upstream PRs opened (crediting original authors):**
  - [`omacom/omarchy-pkgs#5327`](https://github.com/omacom/omarchy-pkgs/pull/5327): `hyprland 0.57.2-18: treat degenerate EDID primaries as missing` (`--fuzz=0` verified against `Hyprland-0.57.2`; credits `@chrisohearn` / `betizzel/omarchy-m5#21` and `@betizzel`; complements existing `#3854` and `#4411`).
  - [`omacom/omarchy-mac-pkgs#300`](https://github.com/omacom/omarchy-mac-pkgs/pull/300): `omarchy-mac: wait for M5 root-level display-subsystem DRM card in wait-for-display`.
  - [`omacom/omarchy-mac-pkgs#301`](https://github.com/omacom/omarchy-mac-pkgs/pull/301): `omarchy-mac: add M5 two-card DCP display environment for user sessions and greetd` (`m5-display-env` with `omarchy-hw-apple-silicon` guard, systemd user-environment-generator symlink, `/etc/profile.d/60-omarchy-mac-m5-display.sh`, and `m5-display-env-test.sh`; passes `omarchy-mac/test/all` including `platform-test.sh`; credits `@rolotrealanis98` and `@betizzel`).
  - [`omacom/omarchy-maclab#97`](https://github.com/omacom/omarchy-maclab/pull/97): `fix(cli): accept Zink wrapping an Apple Vulkan renderer in gpu.opengl` (scoped to `gpu.opengl` only, since `omacom/omarchy-maclab#96` already covers M5 `neural-processor` ANE detection).
  - [`aurora-silicon/mesa#1631`](https://github.com/aurora-silicon/mesa/pull/1631#issuecomment-7568372373): posted review suggestion with `dev->is_virtio` guard and `quiet_vm_bind_errors` diff.
  - Left [`betizzel/omarchy-m5#44`](https://github.com/betizzel/omarchy-m5/pull/44) and [`#45`](https://github.com/betizzel/omarchy-m5/pull/45) open for community M5 testers.
- **Migrated `m5pro14` off external `[omarchy-m5]` repo:**
  - Removed `Include = /etc/pacman.d/omarchy-m5.conf` and `/etc/pacman.d/omarchy-m5.conf` (backed up in `/root/m5-external-repo-backup/`) and updated `IgnorePkg` to hold only the M5-specific packages official `[omarchy]` does not yet supersede (`aurora-sep`, `aurora-speaker-upgrade`, `hyprland-m5`, `libfprint-aurora`, `linux-aurora`, `m1n1-aurora`, `omarchy-aurora-firmware`, `omarchy-brightness-auto`, `speakerguardd-v2`, `uboot-aurora`, `wluma`).
  - Verified live upgrade strictly from official `[omarchy]` + `[core]` + `[extra]` + `[alarm]`: upgraded cleanly to `omarchy 4.6.1rc1-1`, `omarchy-settings 4.6.1rc1-1`, `chromium 159.0.8154.58-3`, and `yaru-icon-theme 27.04.0-3` with UKI + initramfs rebuilt cleanly and `pacman -Sup` returning `0` pending packages.

### M5.15 Full-stack GPU performance audit, upstream kernel A/B, Borealis `gpu-benchmark` fix, and `G17S` `AGX_CAP_CDM_PURE_SSBO_WEAK` qualification (2026-12-10)

- **Baseline on `m5pro14` (`7.3.0-17.v272-28-ARCH` + `mesa-aurora`/`vulkan-aurora 78d870ebcc3` + `m1n1-aurora 1.6.1.aurora25.v272-1`, AC, `performance`, `1620 MHz`):**
  - Vulkan identity: `Apple M5 Pro (G17S B1)`, `vendor=0x10005`, `device=0x6050`, `api=1.4.363`, `driverID=35` (`VK_DRIVER_ID_AURORA_BOREALIS`), `activeComputeUnitCount=16`, `memTypeCount=2` (`0xf`, `0x7`; `DRM_ASAHI_BIND_CACHED` `flags=0x22` rejected with `-EINVAL`).
  - Hardware ceilings are already reached in steady-state compute: GLES 3.2 compute hits `6.601 TFLOPS` / `272.52 GB/s` (Zink) vs `6.610 TFLOPS` / `271.58 GB/s` (native Gallium); `glmark2-es2-wayland --off-screen` (6 scenes) hits `5119` (Zink) vs `5050` (native Gallium); Vulkan `VK_KHR_cooperative_matrix` (`16×16×16` `matmad16`) hits `26.332 TFLOPS` (`f16→f32`, 99.2% of 26.54 TFLOPS peak), `26.343 TFLOPS` (`bf16→f32`), `52.291 TOPS` (`i8→i32`, 98.5%), and `21.131 TFLOPS` (`f16→f16`).
  - Real bottlenecks on `v272-28` were submission/idle wake overhead (`LD_PRELOAD` ioctl trace showed `568–761 µs/submit` `DRM_IOCTL_SYNCOBJ_WAIT` overhead on `copy`/`compute`/`raster` and `vkmark Score: 13,745`), missing kernel `DRM_ASAHI_BIND_CACHED`, broken `omarchy-m-test --gpu-benchmark` on Borealis (`driverID=35`), and missing `AGX_CAP_CDM_PURE_SSBO_WEAK` (plus `AGX_CAP_PBE_QUEUED_BUFFER_COPY` in Dec 8 Mesa) on `G17S`.
- **Upstream kernel A/B (`aurora-silicon/linux` `main` `1a6388e50`, `7.3.0-lab1a6388e5-0be4`, built on `mini` `b1210-112831-c834` with `CONFIG_ACPI`/`CONFIG_XEN` disabled for clean unpatched `bindgen`, booted via Mac Lab jobs `j1210-113959-6289`, `j1210-120424-6b59`, `j1210-120901-3231`):**
  - Activates `DRM_ASAHI_BIND_CACHED` (`memTypeCount` `2 → 3`, adding pure `DEVICE_LOCAL` `memType[2]: flags=0x1` with zero `VM_BIND` errors; sustained working-set SSBO read reaches `315.3 GB/s` at `4 MiB` via SLC), `J714.idle_standby_us = Some(3500)`, host-only render kicks, `SCHED_FIFO` event retirement, and M5 `RtScheduler`.
  - Measurable gains on `m5pro14` (`v272-28` + Dec 8 Mesa → `linux main` + Dec 8 Mesa → `linux main` + staged `aurora-wip c28826ce` + `G17S` patch), separating upstream kernel `main` gains from the staged Mesa/`G17S` delta:

  | Workload | `v272-28` + `78d870eb` | `main` + `78d870eb` | `main` + `c28826ce` + `G17S` | Kernel `main` delta | Total delta (`v272-28` → `main` + `c28826ce` + `G17S`) |
  | --- | --- | --- | --- | --- | --- |
  | `vkmark` headless (5 scenes) | `13,745` | `34,468` | **`35,585`** | **2.51× (+150.8%)** | **2.59× (+158.9%)** (`+3.2%` Mesa) |
  | `gpu-benchmark` `copy` (1 GiB, `submit_wait` / `gpu`) | `32.53` / `14.34 ms` | `15.23` / `9.56 ms` (5-rep med) | **`14.91` / `9.28 ms`** | **2.14× (-53.2% wall)** | **2.18× (-54.2% wall)** (`-2.9%` GPU via PBE copy) |
  | `gpu-benchmark` `submit-batched` (`submit_wait`) | `4.71 ms` | `2.55 ms` (5-rep med) | **`2.41 ms`** (`2.37 ms` @ `idle=16`) | **1.85× (-45.9%)** | **1.95× (-48.8%)** (`1.99×` / `-49.7%` @ `idle=16`) |
  | `gpu-benchmark` `compute` (`submit_wait` / `gpu`) | `14.99` / `8.90 ms` | `13.61` / `8.72 ms` (5-rep med) | **`12.30` / `6.62 ms`** (5-pair med) | `-9.2%` wall / `-2.0%` GPU | **-17.9% wall / -25.6% GPU** (`-5.7%` wall from `G17S` weak barrier) |
  | `gpu-benchmark` `raster` (`submit_wait` / `gpu`) | `19.39` / `8.20 ms` | `19.10` / `8.50 ms` (5-rep med) | **`17.55` / `8.29 ms`** | `-1.5%` wall | **-9.5% wall** |
  | `gpu-benchmark` `submit-single` (`idle_off_delay_ms=2` → `16`) | `19.91 ms` | `18.35 → 16.43 ms` | `19.41 ms` (@ `idle=2`) | `-7.8%` (@ `idle=2`), `-17.5%` (@ `idle=16`) | **-10.5% from `idle=2` → `16`** |

- **Patch #1 — [`patches/omarchy-m-test-gpu-benchmark-borealis.patch`](patches/omarchy-m-test-gpu-benchmark-borealis.patch) (`omacom/omarchy-maclab` `37c284576dc7`):**
  - Teaches `benchmark.c`, `launcher.py`, and `gpu_benchmark.py` to accept `VK_DRIVER_ID_AURORA_BOREALIS` (`35`) alongside `VK_DRIVER_ID_MESA_HONEYKRISP` (`26`), fixing both `J714s` and `J616c`.
  - Verified: `985/985` `cli` unit tests (`0` fail, `5` skipped), `check_boundary.py` (`56` files), aarch64 `mini` build (`b1210-113832-7df7`), and live `m5pro14` end-to-end `gpu_benchmark.execute(RealHost(), block=1, seed=0, repetitions=5)` returning `status="pass"`, `schema_errors=[]`, `integer_document=True`, and `driver_id=35` (`j1210-120424-6b59`).
- **Patch #2 — [`patches/mesa-g17s-cdm-pure-ssbo-weak.patch`](patches/mesa-g17s-cdm-pure-ssbo-weak.patch) (`aurora-silicon/mesa` `aurora-wip` `c5519c9e0690`, qualified at `c28826ced2bd`):**
  - Enables `AGX_CAP_CDM_PURE_SSBO_WEAK` on `G17S` (M5 Pro, matching merged `G17G` `#2259` and open `G17C` `#2245`) and extends `test-chip-caps.c` and `test-hk-cdm-barrier-stream.c` (`test_m5_indirect_refit_visibility` covering `G17S` 2-cluster deferred strong-flush upgrade).
  - Verified: host `meson test --suite asahi` `285/287` OK (`0` fail, `2` skipped, including `asahi-agx-chip-caps` and `hk_cdm_barrier_stream`); live `m5pro14` staged aarch64 `libvulkan_asahi.so` (`c1d5dc0b7c724a84...`, `j1210-120424-6b59`, `j1210-120901-3231`):
    - Cache-off (`MESA_SHADER_CACHE_DISABLE=true`) qualification: `13/13` PASS, `0` mismatches, `0` new kernel GPU faults (SSBO RAW `4 KiB`–`4 MiB`, WAW+WAR, atomics, SSBO→UBO, SSBO→indirect dispatch, SSBO→`R32UI` storage+sampled image, aliased-VA `vkBindBufferMemory`, SSBO→`vkCmdCopyBuffer`). Negative control `BRL_PERFTEST=nobarrier` produced `1,328` mismatches on `256KiB_x512`.
    - Exact same-binary A/B (`BRL_PERFTEST=fullcdmbarrier` → `Default` with `AGX_CAP_CDM_PURE_SSBO_WEAK` ON, median of 15 runs, `0` mismatches; collected with the standalone qualification harness in `j1210-120424-6b59`/`j1210-120901-3231`; `tools/j714s-gpu-bench.sh --ab-weak-barrier` runs the same 7 workloads and reports `ns_per_step` = `median / dispatches`): `4KiB_x1024` `1.147 → 1.011 ms` (`-11.9%`, `-132.9 ns/barrier` over `1023` inter-step barriers = `steps - 1`), `16KiB_x1024` `1.166 → 1.029 ms` (`-11.7%`), `64KiB_x512` `0.674 → 0.602 ms` (`-10.7%`), `256KiB_x512` `0.811 → 0.750 ms` (`-7.5%`), `1MiB_x256` `0.692 → 0.659 ms` (`-4.8%`), `4MiB_x128` `2.142 → 2.123 ms` (`-0.9%`), `atomics_x64` `0.077 → 0.068 ms` (`-11.7%`).
    - Interleaved 5-pair A/B on `gpu-benchmark-vulkan --workload compute`: `Default` won `5/5` pairs on GPU time (`6.685 → 6.624 ms` med) and cut `submit_wait` `13.035 → 12.296 ms` (`-5.7%`); `texture` (`3/3` pairs) was flat (`32.88` vs `33.01 ms`).
- **Tooling & M4 Max cross-check:**
  - Added read-only audit and benchmark script [`tools/j714s-gpu-bench.sh`](tools/j714s-gpu-bench.sh) with `47` offline assertions (when `gcc` and `glslangValidator` are installed; `43` without) in [`tools/tests/j714s-gpu-bench-test.sh`](tools/tests/j714s-gpu-bench-test.sh), verified read-only on live `m4-max-16` (`Apple M4 Max (G16C B1)`), where it also confirmed `omarchy-m-test`'s Borealis `driverID=35` bug and noted `omarchy-mlx 0.7.40-4` (`2026-11-10`, predating `G16S` direct matmul rows) running `bf16 NT 4096` at `6.64 TFLOPS` vs `f16 NT 4096` at `10.76–11.22 TFLOPS` (candidate for `G16C` / `G17S` `matmul_direct_select.h` calibration once updated to current `omarchy-mlx`).
- Sent upstream after review and risk assessment as [omacom/omarchy-maclab#98](https://github.com/omacom/omarchy-maclab/pull/98) and [aurora-silicon/mesa#2285](https://github.com/aurora-silicon/mesa/pull/2285).

### M5.16 Exact-head verification and Vulkan CTS A/B for `aurora-silicon/mesa#2285` (2026-12-10)

- **Forward-merge onto `aurora-wip` (`24ab9e0c9f2c`):** resolved the adjacent `G17S`/`G17C` row conflict in `src/asahi/lib/agx_chip_caps.h` (keeping `AGX_CAP_CDM_PURE_SSBO_WEAK` on `G17S` and `aurora-wip`'s `AGX_CAP_VDM_USC_INVAL_ELIDE` on `G17C`) as plain merge commit `720ae3b4530ccd2ed902b0d5914193933bcb0740` (no force push) and regenerated [`patches/mesa-g17s-cdm-pure-ssbo-weak.patch`](patches/mesa-g17s-cdm-pure-ssbo-weak.patch).
- **Host tests (`meson test --suite asahi` at `720ae3b4530`):** `289/291` OK (`0` fail, `2` skipped, including `asahi-agx-chip-caps`, `asahi-agx-cdm-barrier-word`, and `hk_cdm_barrier_stream`).
- **Live exact-head `m5pro14` qualification & perf A/B (`7.3.0-lab1a6388e5-0be4`, `j1210-184500-bdb6`, `boot_id=72f6d580-c33f-4257-83bf-4baeb0b422c2`):**
  - Cross-compiled both exact-head (`git-720ae3b453`, `libvulkan_asahi.so` sha256 `d0cc4c83389307fa...`) and exact-base (`git-24ab9e0c9f`, sha256 `ff09ef265e15a809...`) aarch64 Borealis overlays and verified both live via `driverInfo` (`Mesa 27.0.0-devel`, `apiVersion=1.4.370`, `driverID=35`).
  - Cache-off (`MESA_SHADER_CACHE_DISABLE=true`) qualification: `13/13` PASS, `0` mismatches, `0` GPU faults. Negative control (`BRL_PERFTEST=nobarrier`, cache-off): `3,968` mismatches on `16KiB_x1024`.
  - Same-binary perf A/B (`BRL_PERFTEST=fullcdmbarrier` → `Default`, median of 15, `0` mismatches): `4KiB_x1024` `1.156 → 1.014 ms` (`-12.3%`, `-139.5 ns/barrier`), `16KiB_x1024` `1.182 → 1.032 ms` (`-12.7%`), `64KiB_x512` `0.678 → 0.611 ms` (`-9.9%`), `256KiB_x512` `0.817 → 0.755 ms` (`-7.6%`), `1MiB_x256` `0.694 → 0.663 ms` (`-4.5%`), `4MiB_x128` `2.150 → 2.127 ms` (`-1.1%`), `atomics_x64` `0.077 → 0.068 ms` (`-11.7%`).
  - Interleaved 5-pair `gpu-benchmark-vulkan --workload compute` A/B: `submit_wait` median `13.283 → 12.103 ms` (`-8.9%`, `4/5` pairs faster), `gpu_timestamp` `6.918 → 6.877 ms`, `0` mismatches (`texture` 3-pair control flat: `40.86` vs `41.31 ms`).
- **Live cache-off Vulkan CTS A/B (`vulkan-cts-1.4.6.2`, `DEQP_TARGET=vulkan_headless`, `j1210-185152-92b9`, `boot_id=5f817df2-efd6-4061-aa29-aae691903438`, `52 s` total for `50,524` runs across 6 workers):**
  - `dEQP-VK.synchronization2.*` compute/smoke/basic (`7,962` cases, including all `48` `write_copy_buffer_read_ssbo_compute*` `copy→SSBO` cases): `7,956` Pass / `6` NotSupported / `0` Fail / `0` Crash / `0` Timeout on both base `24ab9e0c9f` and head `720ae3b4530` (**`0` diffs**).
  - `dEQP-VK.memory_model.*` (`17,300` mustpass cases): `4,020` Pass / `13,280` NotSupported / `0` Fail / `0` Crash / `0` Timeout on both base `24ab9e0c9f` and head `720ae3b4530` (**`0` diffs**).
  - Post-run `dmesg` audit: `0` new GPU faults/timeouts/warnings. Posted exact-head verification and updated PR body on [aurora-silicon/mesa#2285](https://github.com/aurora-silicon/mesa/pull/2285).

### M5.17 Diagnosed `sleep.lid-suspend` failure on `m5pro14`: Omarchy `HandleLidSwitchExternalPower=ignore` vs `omarchy-m-test` (2026-12-11)

- **Symptom (`omarchy-m-test-report.json`, `lab 0.2.16`, `2026-12-10`–`2026-12-11`):**
  - `sleep.lid-suspend` failed (`"before: eDP-1 on"`, `"logind: Docked=no, HandleLidSwitch=suspend, HandleLidSwitchDocked=ignore"`, `"lid closed: the Mac didn't go to sleep in the 5.6 s it was closed"`), causing `sleep.wifi-after-resume` and `sleep.thunderbolt-after-resume` to be skipped.
  - Meanwhile, in the same boot, `sleep.clamshell` (`HDMI-A-1` connected, `Docked=yes`), `sensors.lid-angle` (`98.0° → 0.0°`), and `power.sleep-drain` (`606.9 min` overnight in `s2idle` on battery, `2.06 W`, `2.8%/h`) all **passed**.
- **Root cause (proven from `m5pro14` boot journal `0e493951-317b-4041-9a28-e058cc596c79`):**
  1. **M5 Pro lid-close suspend works cleanly on battery — there is no kernel, `macsmc-input`, or `logind` failure on `J714s`.**
     - `macsmc-input` (`/dev/input/event6`, `Apple SMC power/lid events`, `SW_LID`) reliably delivered `SMC HID Event: 03 01 00` / `03 00 01` on every lid close and open (`20:16:01`, `20:24:16`, `20:30:23`, `06:37:19`).
     - At `20:30:23.743` (after `power.py` asked to unplug AC power, so `OnExternalPower=false`), `systemd-logind` logged `Lid closed.` and started `Suspending...` **10 ms** later (`20:30:23.753`); `omarchy-shell` locked (`secure=true`) in **0.54 s** (`20:30:24.285`); the kernel entered `PM: suspend entry (s2idle)` **4.23 s** later (`20:30:27.974`), slept `606.9 min`, and woke cleanly on lid open (`06:37:19.294`, `macsmc-input: lid open 72030001 ... MSLD=0: wakeup`), with `apple_centauri_t6050` Wi-Fi obtaining an IPv4 lease `3.46 s` after suspend exit (`06:37:22.763`) and `speakerguardd-v2` restoring in `0.86 s` (`06:37:20.162`).
     - Secondary observation: `~4.0 s` of the `4.23 s` suspend entry delay was `lab-agent`'s own `sleep` delay inhibitor timing out on its pre-sleep report (`20:30:27.754`, `could not tell labd before sleeping: context deadline exceeded`) after `NetworkManager` had already taken `wlan0` down (`20:30:23.835`) — non-blocking and well inside `CLOSED_SECONDS = 20 s`.
  2. **Why `sleep.lid-suspend` stayed awake at `20:16:01`:**
     - `omarchy-settings 4.6.1-1` (installed `2026-12-10 18:55:04`, carrying merged `omacom/omarchy#20325`, *"Don't suspend a closed laptop on external power"*) ships `/etc/systemd/logind.conf.d/30-lid-external-power.conf` setting `HandleLidSwitchExternalPower=ignore`.
     - Live `busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager` confirms `HandleLidSwitch=suspend`, `HandleLidSwitchDocked=ignore`, **`HandleLidSwitchExternalPower=ignore`**, and **`OnExternalPower=true`** while plugged in.
     - During `sleep.lid-suspend` (`20:16:01`), `m5pro14` was plugged into AC power (`power.py` does not ask to unplug the charger until the later `power` section). When the lid closed at `20:16:01.918`, `systemd-logind` intentionally ignored lid close because `OnExternalPower=true` and `HandleLidSwitchExternalPower=ignore`. `omarchy-system-lid-close` locked the session (`secure=true` at `20:16:02.484`, `0.57 s`), and `apple-dcp` powered off `eDP-1` `5.85 s` later (`20:16:07.770`, lock-screen idle blanking).
  3. **Two bugs in `omacom/omarchy-maclab` (`cli/omarchy_m_test/sleep.py`, `v0.2.16` @ `37c284576dc7`):**
     - `sleep.py` only queried `("Docked", "HandleLidSwitch", "HandleLidSwitchDocked")`, ignoring `HandleLidSwitchExternalPower` and `OnExternalPower`. It neither asked the tester to unplug the charger before closing the lid nor skipped when `OnExternalPower=true` with `HandleLidSwitchExternalPower=ignore|lock`, turning Omarchy 4.6.1+'s intentional AC lid policy into a false `asahi` `suspend-sleep` failure (and skipping `sleep.wifi-after-resume` and `sleep.thunderbolt-after-resume`).
     - `parse_lid()` discarded the timestamp `t` on `timeout <t>` lines (`lid.end = word` without saving `t`). When `LID_WATCH_SCRIPT` timed out after `CLOSED_SECONDS = 20 s` while the lid remained closed (`lid.opened is None`), `judge_suspend()` fell back to `lid.monitors[-1][0]` (`eDP-1=off` at `+5.6 s`), misreporting `"in the 5.6 s it was closed"` instead of `20.0 s`.
- **Fix & diagnostics added to this repo (`OMS-87`):**
  - [`patches/omarchy-m-test-sleep-external-power.patch`](patches/omarchy-m-test-sleep-external-power.patch) against `omacom/omarchy-maclab@37c284576dc7`: queries `HandleLidSwitchExternalPower` and `OnExternalPower` in `LOGIND_PROPERTIES`, adds an `UNPLUG_POWER_SCRIPT` countdown polling `logind`'s `OnExternalPower` before `watch_lid` when `OnExternalPower=true` and `HandleLidSwitchExternalPower` is `ignore`/`lock` (skipping cleanly if the charger stays plugged in, and printing `You can plug the charger back in.` once done), skips in `judge_suspend()` if still on external power with `ignore`/`lock`, records `Lid.ended` so timed-out lid watches report the real watch duration (`20.0 s` instead of `5.6 s`), and adds regression tests in `cli/tests/test_sleep.py` and `cli/tests/live_mac.py`. Verified: `cli/scripts/check_boundary.py` (`56` files), full standalone `cli` suite (`989` tests run, `0` failures, `5` skipped; `38/38` in `test_sleep.py`), forward/reverse `git apply --check`, and clean stacking with `omarchy-m-test-m5-gpu-opengl-ane.patch` and `omarchy-m-test-gpu-benchmark-borealis.patch`. Kept local awaiting Allan's go-ahead before opening an upstream PR on `omacom/omarchy-maclab`.
  - [`tools/lid-suspend-check.sh`](tools/lid-suspend-check.sh) (offline tests [`tools/tests/lid-suspend-check-test.sh`](tools/tests/lid-suspend-check-test.sh), `67` checks passing): read-only audit of `SW_LID` input device, `logind` effective lid policy (flagging AC + `HandleLidSwitchExternalPower=ignore` and `--require-battery-ready`), Hyprland Apple SMC bindings, `mem_sleep`, blocking inhibitors, installed `omarchy-m-test` `sleep.py` status, and boot journal suspend/resume events. Verified read-only against live `m5pro14` (`PASS: 0 fail, 2 warn` — AC external-power warning + unpatched `sleep.py`).
  - **Interactive verification for Allan:** unplug AC power (or test with the patched `omarchy-m-test`) and re-run `omarchy-m-test --dry-run` Sleep section at the `m5pro14` seat to confirm `sleep.lid-suspend` and `sleep.wifi-after-resume` both pass end-to-end.

### M5.18 Diagnosed `camera.image` failure on `m5pro14`: `mpv` preview is clean; `apple-isp` runs upscaled 570p without NVM LSC or ANE MLVNR/face detection (2026-12-11)

- **Symptom (`omarchy-m-test-report.json`, `lab 0.2.16`, `2026-12-10 20:25:25`):**
  - `camera.isp` (`PASS`, `/dev/video0`, `apple-isp`) and `camera.frames` (`PASS`, `30/30` frames of `1920x1080 NV12`) both passed, while the human `camera.image` check failed (`answer: no`: *"Did the camera window show you, live: the right way up, in focus, with natural colours and smooth movement?"*) even after `M5.8` upgraded `omarchy-mac` to `0.2.13-4` (`/etc/mpv/mpv.conf` with `vo=gpu-next`, `gpu-api=opengl`, `hwdec=vaapi-copy`).
- **Root cause (proven live on `m5pro14`, `7.3.0-17.v272-28-ARCH` + `mpv 0.42.0-3`):**
  1. **`mpv` / Wayland / Vulkan / Zink preview is NOT broken (correcting `M5.12`'s `/etc/mpv/mpv.conf` hypothesis):**
     - `omarchy-m-test`'s `camera.py` passes `--no-config` (`timeout 10 mpv --really-quiet --no-config --title="omarchy-m-test camera" --profile=low-latency --untimed av://v4l2:/dev/video0`), so `/etc/mpv/mpv.conf` was never read by `camera.image`.
     - Running `camera.py`'s exact sequence (`ffmpeg` 30 frames immediately followed by 10 s `mpv --no-config`) in `dev`'s live Hyprland session opened `vo=gpu-next` on `waylandvk` (`Apple M5 Pro (G17S B1)` Vulkan `1.4.363`) and streamed `1920x1080 NV12 bt.709/limited` at **`30.00 fps`** (`v4l2-ctl` 90-frame capture: `30.04 fps`, `33.29 ms` avg, `30.19–34.32 ms`) with **`0` frame drops**, **`0` decoder drops**, **`0` VO delayed frames**, and `estimated-frame-number` advancing by `30/s` for the entire 10 s (`exit 124`).
     - `grim` capture of the rendered `mpv` window matched raw `/dev/video0` NV12→RGB pixel-for-pixel (**`MAE = 2.19`**, video-area `RGB=(146.7, 143.3, 134.7)` vs raw `(144.3, 142.2, 132.8)`, `aspect=1.778`, `0.000` green/magenta/blue corruption, live updating with `temporal MAE = 1.10` across `1.0 s`, upright `vflip MAE = 53.65`). Running `mpv` with `/etc/mpv/mpv.conf` (`vo=gpu-next`, `gpu-api=opengl` over Zink, `target-colorspace-hint=yes`) also streamed cleanly at `30.00 fps` with `0` drops (`RGB=(172.2, 169.1, 160.0)` from Wayland `bt.1886 → sRGB` transfer conversion).
  2. **Three real `apple-isp` image-quality defects on `J714s` (`/dev/video0` itself):**
     - **Soft / out-of-focus 1.90× upscaled 570p crop (`config 8` in `t6050-j714s.dts`, still present on `aurora-silicon/linux` `main`):** `t6050-j714s.dts` still overrides `sensor-presets` with `#2233`'s pre-MLVNR 2×2-binned `config 8` (`1520×1440`, `crop = <254 434 1012 570>` → `1920×1080`), discarding 72% of spatial resolution and narrowing FOV (`66.6%` vs `88.4%` of sensor width). Live 1D DFT spatial-frequency measurement on `m5pro14` proved **literally `0.000` energy above 53% of Nyquist** (`1012/1920 = 0.527`, `570/1080 = 0.528`: horizontal bands `b0..b7` = `26.978, 0.595, 0.165, 0.104, 0.016, 0.001, 0.000, 0.000`; vertical = `9.183, 0.334, 0.061, 0.015, 0.003, 0.000, 0.000, 0.000`; `mean|dx2|/mean|dx1| = 1.84`). All M4 IMX958 Macs (`isp-imx958.dtsi`, `#4612`, `#4936`, `#5483`) already stream full-width `config 6` (`3040×5760`, `2688×1512 → 1920×1080`, 7.05× more source pixels).
     - **Missing per-module NVM colour shading on `v272-28` (`aurora-silicon/linux#3929` + `#3930`, merged `2026-12-05` after `v272-28`'s `03e250c8a1d3` base):** `v272-28` showed strong opposite-corner colour shift (`bot-left R/G=0.773, B/G=1.098` [`U=+7.1, V=-11.6`] vs `top-right R/G=1.088, B/G=0.928` [`U=-10.6, V=+8.9`]).
     - **Missing ISP↔ANE MLVNR + H17 Face Detection AE (`#4445` + `#4631`) and missing `ispane-j714s.afpp` firmware:** even on `aurora-silicon/linux` `main`, `t6050-j714s.dts` still omits `apple,ane = <&ane0>;` (`#4631` wired the T6050 peer doorbells `0x581668000`/`+0x1660000` and spill DSID `0xe`, but only added `apple,ane = <&ane0>;` to `t6050-k116s.dts` — live DT confirms `m5pro14`'s `ane0` already exposes `apple,dapf-ranges` `0x581668000..0x581668003`). Without `apple,ane` and `apple/ispane-j714s.afpp`, `J714s` gets no ANE MLVNR noise reduction (making full-width `config 6` grainy in dim rooms) and no face-detection AE (leaving faces dark against bright walls/monitors, as during the 20:25 evening run). Read-only `apfs_ro` inspection of `m5pro14`'s `/dev/nvme0n1p2` (`Macintosh HD`) confirmed `/System/Library/Isp/afpp/j714s/ispane.afpp` (`12,951,616` bytes, `sha256=d2d7e2a3f4e9b9db...`) and `2226_01XX` (`0x22260101`) are already present on the Mac, but `omarchy-aurora-firmware`'s `aurora-j714s-camera-setfile` only collected `isp_2224_01XX.dat` and `isp_2226_02XX.dat`.
- **Live upstream kernel A/B on `m5pro14` (`lab_run` `j1211-075540-f842`, build `b1211-074327-d711`, `7.3.0-lab80b07262-a317`, auto-reverted cleanly to `v272-28`):**
  - Verified `aurora-silicon/linux` `main`'s `apple-isp` driver live on `m5pro14`: read `ch 0: per-module LSC 19x17 (8-bit)` from sensor NVM with 0 errors and cut `bot-left` corner `R/G` colour shift by more than half on the same scene (`R/G 0.773 → 0.902`, `B/G 1.098 → 1.001`; `center R/G 1.026 → 1.003, B/G 0.925 → 0.961`), streaming `1920x1080 NV12` at `30.06 fps` (`dY=1.08, dU=0.49, dV=0.47`) and all 9 presets cleanly.
  - Note: because confined Stage 2 (`/boot/efi/m1n1/boot-ctxr.bin`) supplies the embedded DTB during `lab_run`, `j1211-075540-f842` booted with the installed `v272-28` DTB (which still carried `config 8`, no `apple,ane`, and `apple,camera-indicator = <&dcp>`, explaining why `omarchy-m-test`'s `camera.frames` later timed out under `main`'s indicator gate `a250dc5e4a` that `a1b63ce65e` already addressed in `main`'s `t6050-j714s.dts` with `/delete-property/ apple,camera-indicator;`). Accordingly, **only per-module NVM LSC (`#3929`/`#3930`) was live-verified on `m5pro14`**. The `apple,ane` + `apple,mlvnr-sensor-config = <8 7>` + `ispane-j714s.afpp` + face-detection AE path is compile/offline-verified only and remains unverified on hardware (including confirming the T6050 ANE endpoint attaches cleanly on `J714s`) until Allan approves updating Stage 2's DTB (`boot-ctxr.bin`) and re-running `camera.image` at the seat.
- **Fixes & tooling added to this repo (`OMS-88`):**
  - [`patches/linux-t6050-j714s-camera-ane-mlvnr.patch`](patches/linux-t6050-j714s-camera-ane-mlvnr.patch) (`aurora-silicon/linux@dc9524c6c195`, 2-commit series): documents optional `apple,mlvnr-sensor-config` in `Documentation/devicetree/bindings/media/apple,t6050-isp.yaml`, wires `apple,ane = <&ane0>;`, and sets `apple,mlvnr-sensor-config = <8 7>;` on `J714s` `&isp0` (matching `J813` / `#4466`). Keeping binned `config 8` (`1520×1440`) presets as the default avoids regressing dim-room noise on installs lacking `apple/ispane-j714s.afpp`, while switching `config 8` to full-resolution `config 7` (`3040×2880`, scaling `1012×570 → 2024×1140` for `1920×1080`) with ANE MLVNR and H17 face detection once the ANE peer endpoint is up. Passes `git am`, `scripts/checkpatch.pl --strict --git dc9524c6c195..HEAD` (`0/0/0` across both commits), `make ARCH=arm64 LLVM=1 W=1 apple/t6050-j714s.dtb`, and forward/reverse `git apply --check`. Kept local awaiting go-ahead and hardware qualification before opening an upstream PR.
  - [`patches/omarchy-m5-j714s-camera-ispane.patch`](patches/omarchy-m5-j714s-camera-ispane.patch) (`betizzel/omarchy-m5@4b4c479d9169`): extends `aurora-j714s-camera-setfile` (and `.service` + `PKGBUILD` `pkgrel=7`) to extract `/System/Library/Isp/afpp/j714s/ispane.afpp` → `/usr/lib/firmware/updates/apple/ispane-j714s.afpp` and `2226_01XX` alongside `2224_01XX`/`2226_02XX`, recording completion (`ispane=collected`/`ispane=absent`) in `/var/lib/omarchy-aurora/j714s-camera-setfile-ispane.stamp` so the unit runs once on existing installs without looping on older macOS volumes lacking `ispane.afpp`. Passes `6/6` offline unit tests in `test-camera-setfile.py` alongside `test-boot-guard.sh` (`PKGBUILD sha256sums match`) and forward/reverse `git apply --check`. Kept local awaiting go-ahead before opening upstream PR.
  - [`tools/j714s-camera-check.sh`](tools/j714s-camera-check.sh) (offline tests [`tools/tests/j714s-camera-check-test.sh`](tools/tests/j714s-camera-check-test.sh), `65 passed, 0 failed`): read-only audit of `apple-isp` device node, DT `preset0` + `apple,mlvnr-sensor-config` + `apple,ane`, non-empty IMX958 setfiles + `ispane-<board>.afpp` firmware, V4L2 formats/`face_detection` control, kernel log (`journalctl` → `dmesg` fallback, `per-module LSC`, real `isp-ane.c`/`isp-cam.c` MLVNR strings, errors), `mpv` / `camera.py` `--no-config`, and optional `--probe-frames` (first-to-last-frame FPS, temporal RMS, center Laplacian sharpness, 1D DFT `hf62_100` / `hf_mid_ratio`, and center/corner RGB ratios). Verified live read-only on `m5pro14` (`v272-28`: `PASS (0 fail, 6 warn)` warning on `dt_preset0`, `dt_isp_ane`, `fw_ispane`, `v4l2_face_detection`, `kernel_nvm_lsc`, and `kernel_isp_mlvnr`; `frame_probe` `PASS` with `frames=30 fps=30.96 dt=0.94s dY=1.24 dU=0.48 dV=0.48 sharp_lap=9.25 hf62_100=0.00042 hf_mid_ratio=0.0034 center_rg=0.990 bl_rg=0.947 corner_rg_dev=0.079`).
  - **Follow-up for Allan (required before closing `OMS-88` on hardware):** approve extracting `ispane-j714s.afpp` to `/usr/lib/firmware/updates/apple/` and upgrading `m5pro14`'s kernel + Stage 2 DTB (`boot-ctxr.bin`) to `aurora-silicon/linux` `main` + `patches/linux-t6050-j714s-camera-ane-mlvnr.patch`, verify `ANE endpoint set` + `MLVNR sensor config 8 -> 7 (3040x2880)` (and the missing-`.afpp` fallback), and re-run `omarchy-m-test --dry-run` Camera section at the `m5pro14` seat to confirm `camera.image` passes visually.

### M5.19 Diagnosed `sensors.motion` failure on `m5pro14`: `aop-sensors-devmotion6` is quaternion-only; `accel`/`gyro` await `#4441` kernel + Stage 2 DTB (2026-12-11)

- **Symptom (`omarchy-m-test-report.json`, `lab 0.2.16`, `2026-12-11 06:38`):**
  - `sensors.lid-angle` (`PASS`, `aop-sensors-las`, `110.0°`, fell `98.0 → 0.0`) and `sensors.light` (`PASS`, `aop-sensors-als`, `5.3 lux`, `5411.0 K`) both passed, while `sensors.motion` failed: `"no accelerometer among this Mac's 4 IIO devices; its always-on processor (AOP) is in the device tree"`.
  - Earlier sysfs listing saw 4 IIO devices (`iio:device0` `aop-sensors-las`, `iio:device1` `aop-sensors-als`, `iio:device2` `aop-sensors-als-temp`, `iio:device3` `aop-sensors-devmotion6`), raising the hypothesis that `sensors.motion` failed to recognize `aop-sensors-devmotion6` as M5 Pro's IMU.
- **Root cause (proven live on `m5pro14` `7.3.0-17.v272-28-ARCH` + `aurora-silicon/linux` & `aurora-silicon/aura` source):**
  1. **`aop-sensors-devmotion6` (`iio:device3`, `aop_devmotion.ko`) is NOT an accelerometer or gyroscope — teaching `sensors.motion` to pass on it would be wrong:**
     - `drivers/iio/common/aop_sensors/aop_devmotion.rs` (`platform:devmotion6`, bound unconditionally wherever AOP announces `devmotion6` since `aurora-silicon/linux#2264`) exposes **only** a fused attitude quaternion: `in_rot_quaternion_raw` (Q30 `[w, x, y, z]`), `in_rot_quaternion_scale = 0.000000000` (`1 >> 30`), `sampling_frequency = 50`, and kfifo scan elements `le:s32/32X4>>0` + `timestamp`. It exposes zero `in_accel_*` or `in_anglvel_*` channels and cannot measure gravity (`9.8 m/s² ±15%`) or angular stillness (`≤ 0.35 rad/s`).
     - Reading `/sys/bus/iio/devices/iio:device3/in_rot_quaternion_raw` live on `m5pro14` (`v272-28`) returns **`ENODATA` (`No data available`)** on 3 consecutive reads with `0` errors in `dmesg` (`ClientOpen` and `PROP_INTERVAL` succeed, but the AOP 6-DOF fusion engine never publishes a non-identity quaternion within `500 ms` while `accel` and `gyro` remain uncalibrated).
     - Note: `hid-generic 0019:05AC:0359.0005` (`[Apple MTP tp-accel]` on `294b30000.input.5`, `hidraw4`) is the trackpad's internal MTP HID interface, not a system IIO accelerometer.
  2. **M5 Pro (`J714s`, `T6050`) HAS real AOP accelerometer and gyroscope services — unbound on `v272-28` because `v272-28` predates merged `aurora-silicon/linux#4441`:**
     - Live sysfs on `m5pro14` shows `/sys/devices/platform/soc@200000000/290c00000.aop/` already creates **`accel.2.auto`** (`MODALIAS=platform:accel`, unbound, no `of_node`) and **`gyro.3.auto`** (`MODALIAS=platform:gyro`, unbound, no `of_node`).
     - `linux-aurora 7.3.0.aurora17.v272-28` (built `2026-12-01`) predates **`aurora-silicon/linux#4441`** (`80e614ffc62e`, merged `2026-12-05`, part of `#4110`):
       - `v272-28`'s DTB (`/usr/lib/modules/7.3.0-17.v272-28-ARCH/dtbs/t6050-j714s.dtb`, embedded in `/boot/efi/m1n1/boot-ctxr.bin`) has only `als`, `audio`, and `las` under `/soc@200000000/aop@290c00000` (`apple,t6050-aop-accel`, `apple,t6050-aop-gyro`, and `accel-base` are all absent).
       - `v272-28`'s `aop_motion.ko` advertises only legacy `apple,aop-accel` / `apple,aop-gyro` (`PROTOCOL_V1`: `50 Hz`, no M5 companion properties), lacking `#4441`'s `apple,t6050-aop-{accel,gyro}` (`ACCEL_T8142` / `GYRO_T8142`: `100 Hz` + M5 companion properties `0x3d=2`, `0x16=1`, `0x5c=0`).
     - **Stage 2 bootloader (`m1n1-aurora 1.6.1.aurora25.v272-1`) is ALREADY ready:** `/usr/lib/asahi-boot/m1n1.bin` and `/boot/efi/m1n1/boot-ctxr.bin` already carry `aurora-silicon/aura#306` (`dt_find_aop()` + `dt_set_aop_motion_cal()`), which skips `/soc/aop@291600000` (`apple,t6050-aop2` / `apple,aop2`), finds `/soc@200000000/aop@290c00000` (`apple,t6050-aop`), and copies `/arm-io/aop/iop-aop-nub/{accel,gyro}`'s three calibration properties (`apple,range-intrinsic-cal`, `apple,nominal-extrinsic-cal`, `apple,range-extrinsic-cal`) into the DT nodes as soon as the Stage 2 DTB defines them.
     - Upstream hardware verification on sibling `T6050` (`K114s`, `aurora-silicon/linux#4110`) on `main` (carrying `#4441`) confirmed all 5 IIO sensors live (`aop-sensors-accel` `9.804 m/s²`, `aop-sensors-gyro` 3-axis live, `aop-sensors-devmotion6` quaternion live at `50 Hz`). `omarchy-m-test`'s `sensors.motion` already passes on `aop-sensors-accel` + `aop-sensors-gyro` unchanged once `#4441` is booted; no new kernel patch is needed on `aurora-silicon/linux` `main` (and `betizzel/omarchy-m5`'s `v272-29` candidate `539c2862ad` at `adfbed8fafe0` already includes `#4441`).
  3. **Two small diagnostic/discovery fixes in `omacom/omarchy-maclab` (`hwread.py` + `sensors.py`):**
     - `hwread.py:_sensors()` only scanned `DEVICE_TREE/soc` and `DEVICE_TREE` for `aop@*`, missing addressed `soc@*` buses (`/soc@200000000/aop@290c00000` on `T6050`, where `aop_node=True` only succeeded accidentally via `/soc/aop@291600000` `aop2`, and `/soc@200000000/aop@2a8c00000` on `T6032` `J575d`, where `aop_node` falsely returned `False`).
     - When a laptop has `aop-sensors-devmotion6` without `aop-sensors-accel`, `sensors.motion` reported only `no accelerometer among this Mac's 4 IIO devices` without explaining that `aop-sensors-devmotion6` is quaternion-only.
- **Fixes & tooling added to this repo (`OMS-89`):**
  - [`patches/omarchy-m-test-sensors-soc-bus.patch`](patches/omarchy-m-test-sensors-soc-bus.patch) (`omacom/omarchy-maclab@37c284576dc7`): updates `hwread.py:_sensors()` (`_dt_aop_node()`) to search root and all `soc` / `soc@<hex>` buses, marks quaternion IIO devices from directory entries (`in_rot_quaternion_{raw,input}`) without reading `in_rot_quaternion_raw` (avoiding `aop_devmotion`'s `500 ms` `ENODATA` wait / DMA open), and adds the quaternion-only diagnostic line to `sensors.motion` failure evidence while keeping `fail` on laptops and `skip` on desktops, plus 6 unit tests in `cli/tests/test_sensors.py`. Verified: `cli/scripts/check_boundary.py` (`56` files), `36/36` `test_sensors.py`, standalone `cli` suite (`990` tests run, `0` failures, `5` skipped), forward/reverse `git apply --check`, and clean stacking with `omarchy-m-test-m5-gpu-opengl-ane.patch`, `omarchy-m-test-gpu-benchmark-borealis.patch`, and `omarchy-m-test-sleep-external-power.patch` (`999` tests run, `0` failures, `5` skipped). Kept local awaiting go-ahead before opening upstream PR.
  - [`tools/j714s-motion-check.sh`](tools/j714s-motion-check.sh) (offline tests [`tools/tests/j714s-motion-check-test.sh`](tools/tests/j714s-motion-check-test.sh), `55 passed, 0 failed`): read-only audit of board/SoC identity, sensors AOP DT node (`apple,*-aop`, skipping `-aop2`), `accel`/`gyro` DT subnodes, Stage 2 calibration handoff (DT properties, or booted ESP `/boot/efi/m1n1/boot-ctxr.bin` falling back to `/usr/lib/asahi-boot/m1n1.bin` verified for both `apple,range-intrinsic-cal` and Aura `#306`'s `-aop` NUL-string), `aop_motion` OF compatibles, AOP platform subdevice bindings, live IIO accelerometer gravity (`9.8 m/s² ±15%`) and gyroscope stillness (`≤ 0.35 rad/s`), quaternion-only `devmotion6` (opt-in `--probe-devmotion`), and installed `omarchy-m-test` status (`--require-motion-ready` acceptance gate). Verified live read-only on `m5pro14` (`v272-28`: default `PASS (0 fail, 6 warn)` confirming booted ESP `boot-ctxr.bin` and `/usr/lib/asahi-boot/m1n1.bin` both carry `apple,range-intrinsic-cal` + `-aop` Aura `#306` strings and `accel.2.auto`/`gyro.3.auto` are unbound; `--probe-devmotion` `PASS (0 fail, 7 warn)` confirming `ENODATA`; `--require-motion-ready` `FAIL (5 fail, 1 warn)`).
  - **Follow-up for Allan (shares the single Stage 2 DTB + kernel upgrade with `OMS-88`):** once approved, upgrading `m5pro14`'s kernel + Stage 2 DTB (`boot-ctxr.bin`) to `aurora-silicon/linux` `main` (which already carries `#4441`, alongside `OMS-88`'s camera patch) will bind `aop-sensors-accel` and `aop-sensors-gyro` via Stage 2's existing Aura `#306` calibration handoff; then verify `bash tools/j714s-motion-check.sh --require-motion-ready --probe-devmotion` and re-run `omarchy-m-test --dry-run` Sensors section to confirm `sensors.motion` passes live.

### M5.20 Diagnosed `input.auto-keyboard-light` & `input.keyboard-light-follows-room` on `m5pro14`: hardware works, `omarchy-mac` awaits `#142` (2026-12-11)

- **Symptom (`omarchy-m-test-report.json`, `lab 0.2.16`, `2026-12-11 06:38`):**
  - `input.ambient-light` (`PASS`, lux-only fallback) and `sensors.light` (`PASS`, `aop-sensors-als`, `5.3 lux`, `5411.0 K`) passed, while `input.auto-keyboard-light` failed (`"FAIL - the ALS keyboard loop runs"`, `"omarchy-brightness-keyboard-auto isn't installed: Omarchy doesn't ship the automatic keyboard light yet"`) and `input.keyboard-light-follows-room` failed (`"before: ambient light 54 lux, keyboard light 0/255"`, `"while covered: ambient light 28 lux, keyboard light 0/255"`, `"answer: no"`).
- **Root cause (proven read-only live on `m5pro14`, `7.3.0-17.v272-28-ARCH`, `omarchy 4.6.1-1`, `omarchy-mac 0.2.13-4`):**
  1. **M5 Pro (`J714s`) ALS, keyboard LED, and session prerequisites all work out of the box — zero kernel or M5-specific hardware bug:**
     - **ALS:** `/sys/bus/iio/devices/iio:device1` (`aop-sensors-als`, `of_node=/soc@200000000/aop@290c00000/als`, `apple,t6050-aop-als`) reads live `in_illuminance_input` (`60.83–86.44 lux`) and `in_colortemp_input` (`3164–3970 K`).
     - **Keyboard LED:** `/sys/class/leds/kbd_backlight` (`../../devices/platform/led-controller/leds/kbd_backlight`, `pwm-leds`, `max_brightness=255`, `brightness=0`, `-rw-rw-r-- root video`, trigger `[none]`). Unlike M4 Max `J616c` (`apple::kbd_backlight`) and M3 Pro/Max (`white:kbd_backlight`), `J714s` uses the bare legacy name `kbd_backlight`, so stock `omarchy-m-test` (`apple-display-check.sh` and `display.py`) already discovers it without needing `OMS-66` / `omacom/omarchy-maclab#70`.
     - **Session prerequisites inside `dev`'s `systemd --user` manager:** `omarchy-hw-apple-silicon` exits `0`; `omarchy-hw-laptop-closed` exits `1` (open); `omarchy-hyprland-session-locked` exits `1` (unlocked); `WAYLAND_DISPLAY=wayland-1` and `HYPRLAND_INSTANCE_SIGNATURE` are exported in `systemd --user`; `/org/freedesktop/login1/session/auto` resolves to active session `2` on `seat0` so `brightnessctl -d kbd_backlight` works without root; `omarchy-brightness-keyboard` uses the `$XDG_RUNTIME_DIR/omarchy-brightness-keyboard-$device.lock` `flock` lock.
     - **Lock-only blanking confirmed on `omarchy 4.6.1-1` (and pinned `omacom/omarchy@f03edf86`):** `shell/plugins/services/idle/Service.qml` only locks (`omarchy-system-lock`), and `shell/plugins/lock/Service.qml:851` is the sole caller of `omarchy-brightness-keyboard off` (paired with `omarchy-system-wake` → `omarchy-brightness-keyboard restore`). Nothing blanks the keyboard while unlocked.
  2. **Why nothing drives `kbd_backlight` on `m5pro14`:**
     - `omarchy-mac 0.2.13-4` does not yet ship `omarchy-brightness-keyboard-auto` or `omarchy-brightness-keyboard-auto.service`.
     - `omarchy-brightness-auto 0.1.20261118-1` (packaged in `betizzel/omarchy-m5` from open PR `omacom/omarchy-mac-pkgs#144`) + `wluma 5.0.4-1` are installed on `m5pro14`, **but** `wluma.service` is `disabled` (`~/.config/wluma/config.toml` absent) and, even when enabled via `omarchy brightness auto on`, `/usr/bin/omarchy-brightness-auto` explicitly writes `[[keyboard]] enabled = false` because `wluma` (with its idle off) mislearns the lock screen's `omarchy-brightness-keyboard off` blank as a manual user choice and leaves keys dark.
     - `aurora-kbd-light` (`aurora-silicon/kbd-light`, packaged in `aurora-silicon/alarm-aurora` as a system service) is not in official `[omarchy]` repos and not installed on `m5pro14`; its package also enables `aurora-display-light.service` (which would compete with `wluma`/`omarchy-brightness-auto` for screen brightness) and does not share Omarchy's `omarchy-brightness-keyboard` `flock` lock or off toggle.
- **Upstream landscape (`2026-12-11`):**
  - **`omacom/omarchy-mac-pkgs#142`** (*"Follow the room light with the keyboard backlight"*, Dylan Ironside `@IronsideXXVI`, carrying on Gabe Ohlson / Scott Jones / Marcelo Alcantara): **the official upstream PR** chosen by maintainers (`@scottjones`, `2026-11-17`) to ship `/usr/bin/omarchy-brightness-keyboard-auto` and `omarchy-brightness-keyboard-auto.service` (`graphical-session.target.wants`, off toggle `~/.local/state/omarchy/toggles/keyboard-light-auto-off`, `Ctrl + F1/F2` manual handoff, `25 %` default dark end). All 6 CI checks are green on `dd743af8`, and `@maralcbr` posted a `CHANGES_REQUESTED` review on `2026-12-10 23:08 UTC` flagging lock-only vs idle wording, a mid-tick `restore` race in `tick()`, first-boot `128` (`90-omarchy-mac-kbd-backlight.rules`) overwriting the `25 %` default dark end, failed `brightnessctl` writes setting `wrote=1`, staging + `systemd-analyze verify`, and a runtime integration test.
  - **`omacom/omarchy#13148` & `#14557`:** open generic-laptop PRs, superseded on Apple Silicon by `omacom/omarchy-mac-pkgs#142`.
  - **`omacom/omarchy-maclab#91` (OPEN, Tony Rose):** adds `aurora-kbd-light.service` fallback recognition in `input.auto-keyboard-light` for Aurora-stack installs (useful for non-Omarchy Aurora builds; does not supply a daemon itself).
  - **`omacom/omarchy-maclab#70` (OPEN, Allan `OMS-66`):** adds prefixed `*kbd_backlight*` LED discovery for M3/M4 Macs (`apple::kbd_backlight`, `white:kbd_backlight`); not triggered on `J714s`'s bare `kbd_backlight`.
- **Fixes & diagnostics added to this repo (`OMS-90`):**
  - [`patches/omarchy-mac-pkgs-kbd-backlight-auto.patch`](patches/omarchy-mac-pkgs-kbd-backlight-auto.patch) (`omacom/omarchy-mac-pkgs@a9934031fb08`): tracks open PR `#142` (`dd743af81260`) plus fixes for all four `@maralcbr` review findings and base-10 lux parsing (lock-only wording, blank-stash-before-LED read in `tick()` closing the mid-tick `restore` race, first-boot `128` held without replacing `25 %` default dark end when no state file exists, `wrote=1` only when `brightnessctl` succeeds, atomic `save_state()`, `10#` + leading-dot `.5` parsing in `lux_to_percent()`/`read_lux()`, `./install` staging + `systemd-analyze cat-config` on the user unit + `systemd-analyze verify` under stubbed system targets matching `gpu-check-test.sh`, and `test/integration/brightness-keyboard-auto-test.sh` against pinned `omacom/omarchy@f03edf86`). Verified: `.github/scripts/check-scope`, `.github/scripts/check-architecture-gates`, `19/19` `brightness-keyboard-auto-test.sh`, `3/3` `test/integration/brightness-keyboard-auto-test.sh`, full `omarchy-mac/test/all` (`193` ok, `0` fail), forward/reverse `git apply --check`, clean stacking with `omarchy-mac-pkgs-m5-wait-for-display.patch`, and live read-only on `m5pro14` (`--available` exit `0`; `--map-lux 0=25, 28=22, 54=18, 60=17, 180=0`). Kept local (**do not open a competing PR** against `#142`; share the review fixes on `#142` with Allan's go-ahead and drop once `#142` merges). Not added to `tools/derive-j714s-image` so unmanaged `/usr/` files never collide with the `omarchy-mac` upgrade that ships `#142`.
  - [`tools/als-kbd-backlight-check.sh`](tools/als-kbd-backlight-check.sh) (offline tests [`tools/tests/als-kbd-backlight-check-test.sh`](tools/tests/als-kbd-backlight-check-test.sh), `70 passed, 0 failed`): read-only audit of board identity, IIO ALS (`in_illuminance_input` or `in_illuminance_raw` matching `#142`'s unscaled read with `scaled_lux`/`note=scale_ignored_by_142` when `scale != 1`, `in_colortemp_input`, expected `%` under `#142`'s curve), `*kbd_backlight*` LED (`legacy` vs `prefixed`, `brightnessctl`), both `omarchy-brightness-keyboard-auto.service` and `aurora-kbd-light.service` daemons (plus `$HOME/.local/state` off-toggle, user/runtime mask, unreachable user systemd, and competing-daemon detection), `wluma` screen-only status (`[[keyboard]] enabled = false` and `aurora-display-light` conflict), bounded-timeout runtime & `systemd --user` session prerequisites, and installed `omarchy-m-test` (standalone and `lab/engine/*`) `#70`/`#91` compatibility (`--require-auto-active` acceptance gate; `--hardware-only` mutually exclusive with `--require-auto-active`). Verified live read-only on `m5pro14` (via `runuser -u dev -- env XDG_RUNTIME_DIR=/run/user/1000 systemd-run --user ...`): default `PASS (0 fail, 1 warn)` (`als: PASS lux=86.435218 expected_kbd_pct=13%`, `kbd_led: PASS name=kbd_backlight naming=legacy`, `runtime_prereqs: PASS`, `omarchy_m_test: PASS`, warning `auto_daemon: WARN (provider=none reason=no_daemon_installed_awaiting_omarchy_mac_pkgs_142)`); `--require-auto-active` `FAIL (1 fail, 0 warn)`.
  - **Acceptance status & optional host trial for Allan (not applied here — live disk changes await Allan's approval or upstream merge of `#142`):** `input.auto-keyboard-light` and `input.keyboard-light-follows-room` will remain `FAIL` on `m5pro14` until either `omacom/omarchy-mac-pkgs#142` merges into `omarchy-mac` or Allan approves running the reversible `/usr/local` + `~/.config/systemd/user` trial below (run at the `m5pro14` desktop seat as user `dev` from an `omarchy-m4` checkout; if driven over `lab_exec` as root, wrap the `systemctl --user` and `~/.config` steps inside `runuser -u dev -- env XDG_RUNTIME_DIR=/run/user/1000 bash -lc '...'` so `~` expands to `/home/dev`, and omit `sudo`):
    ```bash
    # Read-only pre-check (expected: result: PASS (0 fail, 1 warn), awaiting #142)
    REPO=/path/to/omarchy-m4
    bash "$REPO/tools/als-kbd-backlight-check.sh"

    # Trial omarchy-brightness-keyboard-auto locally under /usr/local + ~/.config/systemd/user
    # (never touches /usr/bin or /usr/lib/systemd/user so future omarchy-mac upgrades have zero conflicts)
    git clone --depth 1 https://github.com/omacom/omarchy-mac-pkgs /tmp/omarchy-mac-pkgs-trial
    git -C /tmp/omarchy-mac-pkgs-trial fetch --depth 1 origin a9934031fb0854be2f2081a9b18911760e3af7be
    git -C /tmp/omarchy-mac-pkgs-trial checkout a9934031fb0854be2f2081a9b18911760e3af7be
    git -C /tmp/omarchy-mac-pkgs-trial apply "$REPO/patches/omarchy-mac-pkgs-kbd-backlight-auto.patch"
    sudo install -Dm755 /tmp/omarchy-mac-pkgs-trial/omarchy-mac/bin/omarchy-brightness-keyboard-auto \
      /usr/local/bin/omarchy-brightness-keyboard-auto
    sed 's|/usr/bin/omarchy-brightness-keyboard-auto|/usr/local/bin/omarchy-brightness-keyboard-auto|g' \
      /tmp/omarchy-mac-pkgs-trial/omarchy-mac/vendor/systemd/user/omarchy-brightness-keyboard-auto.service \
      | install -Dm644 /dev/stdin ~/.config/systemd/user/omarchy-brightness-keyboard-auto.service
    systemctl --user daemon-reload
    systemctl --user enable --now omarchy-brightness-keyboard-auto.service

    # Verify (expected: result: PASS (0 fail, 0 warn); input.auto-keyboard-light & input.keyboard-light-follows-room PASS)
    bash "$REPO/tools/als-kbd-backlight-check.sh" --unit-path ~/.config/systemd/user/omarchy-brightness-keyboard-auto.service --require-auto-active
    omarchy-m-test --dry-run --only input

    # Undo (also run before upgrading to an omarchy-mac release that ships #142)
    systemctl --user disable --now omarchy-brightness-keyboard-auto.service
    rm -f ~/.config/systemd/user/omarchy-brightness-keyboard-auto.service
    sudo rm -f /usr/local/bin/omarchy-brightness-keyboard-auto
    systemctl --user daemon-reload
    rm -rf /tmp/omarchy-mac-pkgs-trial
    ```

### M5.21 Audited all 13 `hardware.drivers` unclaimed DT nodes on `m5pro14` (`T6050`, `J714s`) and extended `omarchy-m-test` inventory (2026-12-11)

- **Symptom (`omarchy-m-test-report.json`, `lab 0.2.16`, `2026-12-11 06:38`):**
  - `hardware.drivers` failed with `13` unclaimed DT nodes (`452` total: `232` bound, `24` none, `6` containers, `5` by-design, `172` disabled, `13` unclaimed): `apple,atc-handoff` (`1`), `apple,mesa-fingerprint` (`1`), `apple,t6050-cluster-pwrgate` (`1`), `cache` (`9`), and `pci106b,1902` (`1`). `hardware.firmware` and `hardware.probe-errors` both passed with `0` errors.
- **Live forensic audit on `m5pro14` (`7.3.0-17.v272-28-ARCH`, root `lab_exec`) and `aurora-silicon/linux` `main` (`9339a405c`):**
  - **`/sys/kernel/debug/devices_deferred`:** completely empty (**`0` deferred devices**). Zero real missing or failing driver bindings on `T6050` — all 12 in-scope nodes are intentionally unbound by design (either bootloader/initcall/phandle descriptors or owned by a sibling PCI function driver):
  1. **`apple,atc-handoff` (`1` node: `/firmware/atc0-handoff`, `platform:firmware:atc0-handoff`):**
     - Bootloader Type-C debug-port handoff descriptor (`Documentation/devicetree/bindings/firmware/apple,atc-handoff.yaml`, `arch/arm64/boot/dts/apple/t6050-j714s-left-back.dtsi`). References `apple,phy = <&atc0_phy>` (`0x50`) and `27` `apple,devices` phandles for left-back `ATC0` (all `27` currently `status = "disabled"` on `m5pro14`). Binding explicitly states: *"Older producers leave the group disabled; Linux does not activate it."* `of_platform_default_populate()` creates a platform device only because it sits under `/firmware`; no Linux driver binds it on `v272-28` or `main`. **Verdict: unbound by design** (`UNBOUND_BY_DESIGN`).
  2. **`apple,t6050-cluster-pwrgate` (`1` node: `/soc@200000000/power-gate@28062c000`, `compatible = ["apple,t6050-cluster-pwrgate", "apple,cluster-pwrgate"]`):**
     - Handled by `early_initcall(apple_cluster_pwrgate_init)` in `drivers/soc/apple/apple-cluster-pwrgate.c` (`CONFIG_APPLE_CLUSTER_PWRGATE=y`; verified live in `/proc/kallsyms`: `__initcall__kmod_apple_cluster_pwrgate__384_78_apple_cluster_pwrgate_initearly`). Intentionally never binds a platform driver (`/* Shared with the sleep code, so not claimed. */`) because bit 31 (`CLUSTER_PWRGATE_EN`) must be set before secondary CPUs start and restored via `syscore_ops`. **Verdict: unbound by design** (already covered by Allan's open PR `omacom/omarchy-maclab#74`).
  3. **`cache` (`9` nodes at DT root: `/l2-cache-mcluster0`, `/l2-cache-mcluster1`, `/l2-cache-pcore0`..`5`, `/l3-cache-pcluster`):**
     - Standard ARM64 Devicetree L2/L3 cache descriptors (`t6050-base.dtsi`), consumed via `next-level-cache` phandles by `drivers/base/cacheinfo.c`. Verified live under `/sys/devices/system/cpu/cpu{0,5,10}/cache/index*`: `L2 8192K` shared `0-4` / `5-9`, per-P-core `L2`, and `L3 16384K` shared `10-14`. **Verdict: unbound by design** (already covered by open `omacom/omarchy-maclab#74`).
  4. **`pci106b,1902` (`1` node: `/pcie@1cb0000000/pci@0,0/wifi@0,1`, PCI `0000:01:00.1`, class `0x0d2000`):**
     - **Apple N1 Centauri Alpha (Wi-Fi) PCI function 1 (`106b:1902`), NOT a missing driver and NOT unconditionally `UNBOUND_BY_DESIGN`:**
       - On `T6050` (`v272-28` and `main`), `apple_centauri_t6050` binds Function 0 (`0000:01:00.0`, `106b:1900`, `control@0,0`; `wlan0` backs onto `0000:01:00.0`) and in `enumerate_functions()` (`drivers/net/wireless/apple/centauri/t6050/centauri_ipc.c:310-377`) **explicitly requires `ipc->function[1]->dev.driver == NULL`** (aborting with `-EBUSY` if any PCI driver binds Function 1!), then directly claims Function 1 (`ipc->owned[1] = true`), takes its IOMMU domain lease, maps BAR0 (`64K`), enables memory space and bus mastering, attaches `centauri_t6050_alpha_pm_domain`, sets 40-bit DMA, and requests 16 MSIs. Verified live on `m5pro14`: `0000:01:00.1` has `enable=1`, `MSI Count=16/32`, and `/proc/interrupts` shows `IRQ 165–180` actively servicing tens of thousands of `PCI-MSI-0000:01:00.1` `centauri_t6050` interrupts. Meanwhile, `apple_centauri` (`centauri_pci.c:576-579`) explicitly returns `-ENODEV` behind `apple,t6050-pcie`, and `btcentauri_t6050` binds Function 2 (`0000:01:00.2`, `pci106b,1903`).
       - On **non-T6050 Apple N1 Macs** (`T8142` J813/J815, `T8152` J804/J873g), `apple_centauri` binds `0x1902` directly via its PCI ID table. Therefore `pci106b,1902` must **not** be added blindly to `UNBOUND_BY_DESIGN`: it is `by_design` **if and only if** its PCI function-1 sysfs device (`.../DDDD:BB:SS.1`) has sibling function 0 (`.../DDDD:BB:SS.0`) bound to `apple_centauri_t6050` and is not deferred.
  5. **`apple,mesa-fingerprint` (`1` node: `/soc/spi@505108000/fingerprint@0`, `spi0.0`) — out of scope (`omacom/omarchy-maclab#90` overlap):**
     - Touch ID is not enabled on `m5pro14` (`/run/omarchy-mac/touchid` = `unsupported:board`, `/etc/omarchy-mac/touchid-on` absent, `/sys/module/apple_sep` unloaded, `modinfo -F parmtype apple-sep` exposes `sensor_spi_mode:uint`).
     - **Important T6050 nuance for `omacom/omarchy-maclab#90`:** unlike M1–M4 where `apple,sep` is `status = "okay"` and `unbound`, `arch/arm64/boot/dts/apple/t6050-sep.dtsi` deliberately keeps `/soc@200000000/sep@502600000` (`apple,t6050-sep`, `apple,sep`) at `status = "disabled"` until `apple_sep` enables it (while `&sep_mbox` and `&ps_sep` are `okay`). Open PR `#90` currently gates `apple,mesa-fingerprint` on `any(node.opt_in and node.status == "okay" and node.driver == "unbound" for node in marked)`, so `#90` alone will not clear `apple,mesa-fingerprint` on `T6050` unless `#90` also accepts a `disabled` `apple,sep` node (when `CONFIG_APPLE_SEP=m`, Touch ID is off, `apple_sep` is unloaded, and `sensor_spi_mode:uint` is present).
- **Fixes & tooling added to this repo (`OMS-91`):**
  - [`patches/omarchy-m-test-hardware-drivers-t6050.patch`](patches/omarchy-m-test-hardware-drivers-t6050.patch) (`omacom/omarchy-maclab@37c284576dc7`): self-contained against `main`, carrying and extending Allan's open PR `#74` (`apple,cluster-pwrgate`, `cache`, `apple,t[0-9]{4}-(cluster-cpufreq|cluster-pwrgate|display-power)`, `deferrals_read`-gated `AUTO_MANAGED_PMGR`, and tightening `#74`'s PMGR deferral guard from `not deferred` to `path not in deferred_at`) with `"apple,atc-handoff"` in `UNBOUND_BY_DESIGN` and `_is_centauri_t6050_alpha(devices_of, driver_of, path)` using `driver_of` parsed from the existing `DEVICES` read (zero extra host calls; checks `path not in deferred_at` so empty-reason deferrals stay unclaimed without conflicting with `#90`), plus unit tests in `cli/tests/test_inventory.py` (including empty-reason PMGR and `pci106b,1902` deferrals).
    - Verified: `cli/scripts/check_boundary.py` (`56` files), `29/29` `test_inventory.py`, full standalone `cli` suite (`986` tests run, `0` failures, `5` skipped), 5-patch stack with all existing `omarchy-m-test-*.patch` files (`1,001` tests run, `0` failures, `5` skipped), clean stacking with open `omacom/omarchy-maclab#90` (`30/30` `test_inventory.py`), and forward/reverse `git apply --check`.
    - Live read-only verification on `m5pro14` (running `inventory.take()` on a temporary copy of `/home/dev/.local/share/lab/engine/4163532a37e9768b/omarchy-m-test`, zero host edits): clears all `12/12` in-scope nodes (`5 → 17` by-design, `13 → 1` unclaimed, leaving only out-of-scope `apple,mesa-fingerprint`). Kept local awaiting Allan's go-ahead (because it is diffed against `main` `37c284576dc7` rather than `#74`'s head `18606d2`, widening `#74` means rebasing `#74` onto `main` and replacing its diff, or extracting only the T6050 delta as a follow-up PR once `#74` merges).
  - [`tools/j714s-drivers-check.sh`](tools/j714s-drivers-check.sh) (offline tests [`tools/tests/j714s-drivers-check-test.sh`](tools/tests/j714s-drivers-check-test.sh), `74 passed, 0 failed`, `shellcheck` clean): read-only audit of board identity, `devices_deferred`, `apple,atc-handoff` phandle target statuses, `apple,*-cluster-pwrgate` (`CONFIG_APPLE_CLUSTER_PWRGATE` + `/proc/kallsyms`), root DT `cache` nodes vs live `cacheinfo`, `pci106b,1902` direct or sibling-`apple_centauri_t6050` ownership + MSI IRQs + `wlan*` health warnings, `apple,mesa-fingerprint` + `apple,sep` `disabled` nuance, full unexpected-unclaimed DT inventory scan, and AST-verified `omarchy-m-test` `inventory.py` readiness (`--require-patched-inventory` acceptance gate). Verified live read-only on `m5pro14`: default `PASS (0 fail, 2 warn)` (`0 deferred`, `/firmware/atc0-handoff` `27/27 disabled`, `cluster_pwrgate` `CONFIG_APPLE_CLUSTER_PWRGATE=y` + `kallsyms=present`, `9` cache nodes `L2,L3`, `0000:01:00.1` `owned_by_sibling_fn0=apple_centauri_t6050 msi_irqs=16 net=wlan0`, `0 unexpected unclaimed` across `452` nodes / `232` bound / `17` by-design, warning only on out-of-scope `mesa_fingerprint` and unpatched `lab` `inventory.py`); `--require-patched-inventory` `FAIL (1 fail, 1 warn)`.
  - **Follow-up for Allan:** (1) approve rebasing open `omacom/omarchy-maclab#74` onto `main` (`37c284576dc7`) and applying `patches/omarchy-m-test-hardware-drivers-t6050.patch` (widening `#74` to Linux 7.3+ T6041/T6050), or opening a follow-up PR with the T6050 delta after `#74` merges; (2) share the T6050 `apple,t6050-sep` `status = "disabled"` finding on open `omacom/omarchy-maclab#90` so `#90` clears `apple,mesa-fingerprint` on M5 Pro too — once both `#74` (+ T6050) and `#90` (+ disabled-SEP) land in `lab`, `hardware.drivers` will pass with `0` unclaimed on `m5pro14`.

### M5.22 Audited `display.notch-strip` on `m5pro14` (`J714s`) and closed four gaps in `omacom/omarchy-maclab#68` (2026-12-11)

- **Symptom (`omarchy-m-test-report.json`, `lab 0.2.16`, `2026-12-11 06:38`):**
  - `display.outputs` (`PASS`, `1 active: eDP-1 3024x1964@120`) and `display.notch-bar` (`PASS`, human `answer: yes`, every icon and label clear of the camera notch) both passed, while `display.notch-strip` failed (`"FAIL - appledrm is showing the notch strip"`).
- **Live forensic audit on `m5pro14` (`7.3.0-17.v272-28-ARCH`, `m1n1-aurora 1.6.1.aurora25.v272-1`, `omarchy-mac 0.2.13-4`):**
  1. **Zero hardware, kernel, bootloader, or Hyprland notch bug on M5 Pro (`J714s`):**
     - Aura Stage 2 (`1.0.0b18-gf6d78b68-dirty`) populates `/proc/device-tree/chosen/asahi,show-notch` as the NUL-terminated ASCII string **`"1\0"`** (`31 00`).
     - `/proc/device-tree/soc/dcp@48ae00000/apple,notch-height` is **`74` px** (`0x0000004a`), and `apple-dcp` logs `Detected display with notch of 74 pixel (shown)`.
     - On M5 Pro's two-card DCP split (`card1` = `2300000000.gpu`, `card2` = `display-subsystem`), `/sys/class/drm/card2-eDP-1` reports `status=connected`, `enabled=enabled`, **`notch=shown`**, and **`modes=3024x1964`** (full height with the 74 notch rows included; notch-free would be `3024x1890`).
     - Hyprland drives `eDP-1 3024x1964@120.00Hz`, `scale: 2`, `reserved: [0, 32, 0, 0]`, matching `/usr/share/omarchy-platform/display-cutouts.json` (`3024x1964, top: 64`).
  2. **Why `display.notch-strip` failed in `lab 0.2.16`:**
     - Linux 7.3+ `appledrm` removed `module_param(show_notch, ...)` (confirmed absent in `/sys/module/appledrm/parameters/` and `modinfo -F parm appledrm`) in favor of boot handoff via `/chosen/{aurora,asahi},show-notch` (`dcp_boot_show_notch()`) and live runtime control via `/sys/class/drm/card*-eDP-*/notch` (`apple_drv.c:1714`) and the DRM `"notch"` connector property.
     - Bundled `apple-display-check.sh --read-only` still runs `grep -qx Y /sys/module/appledrm/parameters/show_notch`, which exits `2` (`No such file or directory`) and prints `FAIL - appledrm is showing the notch strip` on every Linux 7.3+ Mac.
     - Separately, static `/usr/lib/modprobe.d/asahi-notch.conf` (`options appledrm show_notch=1`, from `omarchy-mac 0.2.13-4`) emits the harmless boot log `appledrm: unknown parameter 'show_notch' ignored` — already addressed upstream by open [omacom/omarchy-mac-pkgs#283](https://github.com/omacom/omarchy-mac-pkgs/pull/283) (which rebases and supersedes Allan's `OMS-62` PR `#248` and adds runtime `notch-policy-apply` via `/usr/lib/udev/rules.d/94-omarchy-mac-notch.rules`).
  3. **Audit of open upstream PR [omacom/omarchy-maclab#68](https://github.com/omacom/omarchy-maclab/pull/68) (`932dba99`):**
     - `catalogue.json` (`v19`) already lists `j714s` with `hardware.notch = true` (all 59 boards have non-null `notch`). `#68` happens to pass on `m5pro14` today **only coincidentally** (`any(b"1\x00") == True`), and has four real defects against `aurora-silicon/linux` (`dcp.c:9064`, `dcp_handoff_test.c:84-141`, `apple_drv.c:1714`, `include/linux/soc/apple/chosen.h`), `aurora-silicon/aura` (`tests/kboot_legacy_host.c`), and `omacom/omarchy-mac-pkgs#283`:
       1. **Never reads `/sys/class/drm/card*-eDP-*/notch`:** ignores live runtime `dcp->notch_policy`, so it falsely passes if `notch` is switched to `hidden` while `/chosen="1\0"` and misses runtime `shown` applied by `omarchy-mac-pkgs#283`'s `notch-policy-apply` when `/chosen` is absent or `"0\0"`.
       2. **Misparses `/chosen` string bytes and ignores `aurora,show-notch`:** `#68`'s `return not value or any(value)` evaluates `any(b"0\x00") == True` (`0x30 != 0`), **falsely passing when Aura explicitly hid the notch with `"0\0"`**, evaluates `not b"" == True` on empty properties, and ignores `aurora,show-notch` (which `aurora_chosen_read_string()` checks before `asahi,show-notch`).
       3. **Missing PROLED XDR modes:** `#68`'s `NOTCH_PANEL_MODES` omits `3024x1986` and `3472x2266` listed in `omarchy-mac`'s `display-cutouts.json`.
       4. **Unsorted DRM scan:** `host.list_dir("/sys/class/drm")` is unsorted; sorting deterministically and preferring `status == "connected"` handles multi-card/multi-eDP layouts cleanly (M5 Pro `card2-eDP-1`, M5 Max `card2-eDP-2`).
- **Fixes & tooling added to this repo (`OMS-92`):**
  - [`patches/omarchy-m-test-notch-strip.patch`](patches/omarchy-m-test-notch-strip.patch) (`omacom/omarchy-maclab@37c284576dc7`): updates `checks.display_check` and `scripts.display_check` / `_notch_strip()` (leaving vendored `apple-display-check.sh` untouched, skipping non-notched boards, leaving legacy `show_notch`-parameter kernels untouched) to judge missing-`show_notch` kernels in priority order: (1) live `/sys/class/drm/card*-eDP-*/notch` (`shown` → `PASS`, `hidden`/other → `FAIL`), (2) `/chosen/aurora,show-notch` then `/chosen/asahi,show-notch` parsed as non-empty NUL-terminated strings matching `dcp_boot_show_notch()` (`"1"` → `PASS`, `"0"`/other → `FAIL`, absent/empty/unterminated falls through), (3) all 6 `NOTCH_PANEL_MODES` from `display-cutouts.json`, plus 13 unit tests in `cli/tests/test_core_checks.py`.
    - Verified: `cli/scripts/check_boundary.py` (`56` files), full standalone `cli` suite (`997` tests run, `0` failures, `5` skipped), 6-patch stack with all `37c284576dc7`-based `omarchy-m-test-*.patch` files (`66/66` `test_core_checks.py`), forward/reverse `git apply --check`, and live read-only `m5pro14` execution against a temp copy of `/home/dev/.local/share/lab/engine/4163532a37e9768b/omarchy-m-test` flipping `display.notch-strip` from `FAIL` to `PASS` (`"this kernel has no appledrm show_notch parameter; /sys/class/drm/card2-eDP-1/notch is shown"`).
    - Kept local (**do not open a competing PR** against `#68`; share the hardware/kernel review findings on `#68` with Allan's go-ahead or follow up after `#68` merges).
  - [`tools/j714s-notch-check.sh`](tools/j714s-notch-check.sh) (offline tests [`tools/tests/j714s-notch-check-test.sh`](tools/tests/j714s-notch-check-test.sh), `99 passed, 0 failed`): read-only audit of board identity (synced to `catalogue.json`'s 59 boards plus unlisted-desktop fallback) + DT `apple,notch-height`, `appledrm` interface (`show_notch` param vs Linux 7.3+ runtime), stale `modprobe.d` `show_notch` options across kmod's full search path (`/lib`, `/usr/lib`, `/usr/local/lib`, `/run`, `/etc` with `/dev/null` masking), `/chosen/{aurora,asahi},show-notch` string decoding, live DRM `card*-eDP-*` `notch` + `modes`, `display-cutouts.json` + Hyprland `eDP-*` alignment, kernel log (read directly in Python to avoid `MAX_ARG_STRLEN` `E2BIG`), and name-independent AST inspection of `omarchy-m-test` `scripts.py` + sibling `checks.py` (`--require-patched-test`). Verified live read-only on `m5pro14`: default `PASS (0 fail, 3 warn)` (stale `/usr/lib/modprobe.d/asahi-notch.conf`, harmless `unknown parameter 'show_notch' ignored` log, unpatched `lab` `scripts.py`); `--require-patched-test` `FAIL (1 fail, 2 warn)` on installed `lab` `scripts.py` and `PASS (0 fail, 2 warn)` against the patched temp copy.
  - **Follow-up for Allan:** approve posting the 4 hardware/kernel review findings (live `card2-eDP-1/notch`, `b"0\x00"`/`aurora,show-notch` string parsing, PROLED XDR modes, deterministic connector ordering) on open `omacom/omarchy-maclab#68`, and track `omacom/omarchy-mac-pkgs#283` to retire the stale `/usr/lib/modprobe.d/asahi-notch.conf` boot warning.

### M5.23 Audited `network.wifi-first-join` on `m5pro14` (`apple_centauri_t6050`), live-verified `#3955` warm-reset reload on `J714s`, and extended `omarchy-m-test` (2026-12-11)

- **Symptom (`omarchy-m-test-report.json`, `lab 0.2.16`, `2026-12-11 06:38`):**
  - `network.wifi` (`PASS`, `wlan0 is connected`), `network.wifi-backend` (`PASS`, `NetworkManager uses iwd`), `network.bluetooth` (`PASS`, `controller powered`), and `network.bluetooth-pairing` (`PASS`, `0 before, 1 after`) all passed, while `network.wifi-first-join` skipped with `"skipped: no Wi-Fi interface driven by brcmfmac (the Mac's Broadcom Wi-Fi)"`.
- **Kernel & live forensic audit on `m5pro14` (`7.3.0-17.v272-28-ARCH` vs `aurora-silicon/linux` `main` `92b90b18d69c`):**
  1. **PCI & module topology on `J714s` (`T6050`):**
     - `wlan0` backs onto PCI function 0 (`0000:01:00.0`, `106b:1900`, `DRIVER=apple_centauri_t6050`, `CONFIG_APPLE_CENTAURI_T6050=m`, `CONFIG_APPLE_CENTAURI_T6050_WIFI=y`); function 1 (`0000:01:00.1`, `106b:1902`, Alpha) is owned directly by `apple_centauri_t6050`; function 2 (`0000:01:00.2`, `106b:1903`, Beta Bluetooth) is driven by `btcentauri_t6050`.
     - `btcentauri_t6050` depends on `apple_centauri_t6050` (`EXPORT_SYMBOL_GPL` sleep-coordination symbols `apple_centauri_sleep_{register,unregister,reboot,rewake,mark_fallback}`): live `/sys/module/apple_centauri_t6050/refcnt` is `1` with `holders/btcentauri_t6050`. Running `modprobe -r apple_centauri_t6050` alone fails with `Module apple_centauri_t6050 is in use by: btcentauri_t6050`; unloading must remove `btcentauri_t6050` first and reload both `apple_centauri_t6050` and `btcentauri_t6050`.
  2. **Critical safety finding — installed `v272-28` lacks `aurora-silicon/linux#3955` and MUST NOT be unloaded:**
     - `centauri_t6050_remove()` quiesces DMA and releases buffers while leaving the N1 firmware running past its ROM (`stage != 0`).
     - Before merged [`aurora-silicon/linux#3955`](https://github.com/aurora-silicon/linux/pull/3955) (`2026-12-02 16:12 UTC`, *"wifi: apple: centauri: t6050: warm-reset an N1 found past its ROM"*), `centauri_t6050_rom_boot()` returned `-EBUSY` on `stage != 0` without queuing warm-reset recovery, stranding both Wi-Fi and Bluetooth until reboot.
     - `m5pro14`'s installed `7.3.0-17.v272-28-ARCH` was built `2026-12-01 07:28 UTC` (one day before `#3955` merged): while its root-port DT `/proc/device-tree/pcie@1cb0000000/pci@0,0` already carries `apple,function-warm-reset` and `apple,warm-reset-writes`, binary inspection of `/lib/modules/7.3.0-17.v272-28-ARCH/kernel/drivers/net/wireless/apple/centauri/t6050/apple_centauri_t6050.ko` confirmed `#3955`'s `"N1 not in its ROM (stage %#x); warm reset"` path (and `#3946`'s `host_reset_used`) are **absent**. Unloading `apple_centauri_t6050` on `v272-28` risks stranding Wi-Fi and Bluetooth until physical reboot.
  3. **Non-T6050 `apple_centauri` (`T8142`/`T8152`, e.g. J813/J815/J804/J873g) cannot reload yet:**
     - On `aurora-silicon/linux` `main`, open PR `#4624` (automatic firmware boot on probe) is not yet merged, and `centauri_rom_boot()` (`drivers/net/wireless/apple/centauri/centauri_pci.c:132`) returns `-EBUSY` whenever `stage` is not `0`/`1`/`4` (no `#3955`-style warm-reset-on-reload path). `network.wifi-first-join` must skip `apple_centauri` explicitly rather than unloading it.
  4. **6 GHz / `omarchy-mac-pkgs` audit:**
     - `/usr/lib/omarchy-mac/wifi-supported` and `omarchy-wifi-resume-fix` intentionally target Broadcom PCI IDs (`14e4:4425|4433|4434`) only (`exit 1` on `J714s`), which is right for N1 (N1 handles its own recovery/resume cleanly; `M5.17` saw `3.46 s` IPv4 rejoin after `606.9 min` suspend).
     - `/usr/lib/omarchy-mac/iwd/main.conf` (`omarchy-mac 0.2.13-4`) still sets `BandModifier6GHz=0.0` globally (Broadcom BCM4388 workaround), keeping 6 GHz off on M5 until open [omacom/omarchy-mac-pkgs#101](https://github.com/omacom/omarchy-mac-pkgs/pull/101) lands (`5 GHz` already works for `network.wifi-first-join`, which accepts any frequency `>= 5000 MHz`).
- **Live hardware verification on `m5pro14` (`J714s`) under `aurora-silicon/linux` `main` (one-shot `lab_run` `j1211-111302-fbcd`, build `b1211-074327-d711`, `7.3.0-lab80b07262-a317`, auto-reverted cleanly to `v272-28`):**
  - First-ever `J714s` reload test with Bluetooth active (closing `#3955`'s own *"Still to run: Bluetooth after the reload, and a J714s row"* gap):
    - `#3955` probe on `/lib/modules/7.3.0-lab80b07262-a317/.../apple_centauri_t6050.ko`: `supported`; DT `apple,function-warm-reset` and `apple,warm-reset-writes`: present; `holders`: `btcentauri_t6050`; pre-reload `wlan0` on `5 GHz` (`5180 MHz`), `btcentauri_t6050` bound (`Powered: yes`).
    - `modprobe -r btcentauri_t6050 apple_centauri_t6050` (`rc=0`, both modules gone; `pcie-apple 1cb0000000.pcie: port 0: taken down and up for the endpoint's warm reset: reset` in `298 ms`, plus the single expected mid-exit `probe with driver apple_centauri_t6050 failed with error -108` line noted in `#3955` — harmless in normal `omarchy-m-test` runs where `hardware.probe-errors` runs before `network`).
    - After `sleep 1`, `modprobe apple_centauri_t6050` (`rc=0`) and `modprobe btcentauri_t6050` (`rc=0`): `wlan0` reappeared at **`3.23 s`**, associated on **`5 GHz` (`5180 MHz`)** and received a routable IPv4 address on the **same NetworkManager connection** at **`4.03 s`** (`joins: 1`, well within `WATCH_SECONDS = 45 s`), and `0000:01:00.2` re-bound `btcentauri_t6050` with Bluetooth **`Powered: yes`** (`0` oops/WARN).
- **Fixes & tooling added to this repo (`OMS-93`):**
  - [`patches/omarchy-m-test-wifi-centauri.patch`](patches/omarchy-m-test-wifi-centauri.patch) (`omacom/omarchy-maclab@37c284576dc7`): extends `changes.py` and `network.py` to support `apple_centauri_t6050` alongside `brcmfmac` (zero extra host calls on `brcmfmac`), unloading `btcentauri_t6050` before `apple_centauri_t6050` and restoring `btcentauri_t6050` via LIFO restorer after the Wi-Fi rejoin watch (and on Ctrl-C, so Bluetooth probe timing or failure never shifts the Wi-Fi rejoin clock or masks the Wi-Fi verdict), waiting up to 15 s in `WAIT_RECONNECT_SCRIPT` for both `wlan0` and NetworkManager/iwd readiness (past unmanaged/unavailable `10`/`20`), warning the user that Bluetooth bounces briefly with the shared N1 radio, gating reload before prompting on live module state + no unexpected holders + root-port DT warm-reset properties + `#3955` in the running kernel's `apple_centauri_t6050` module binary (`.ko`/`.zst`/`.xz`/`.gz`, distinguishing missing decompressors and corrupt archives from pre-`#3955` kernels), explicitly skipping non-T6050 `apple_centauri`, and adding 9 unit tests in `cli/tests/test_network.py` (including real plain/`.zst`/corrupt-`.zst`/`.gz`/missing shell-probe tests and `safety.refusal()` guard checks).
    - Verified: `cli/scripts/check_boundary.py` (`56` files), `32/32` `test_network.py`, full standalone `cli` suite (`993` tests run, `0` failures, `5` skipped), 7-patch stack with all `37c284576dc7`-based `omarchy-m-test-*.patch` files (`222/222` targeted tests), forward/reverse `git apply --check`, and live read-only `m5pro14` (`v272-28`) execution confirming `changes.wifi_link()` skips safely before prompting with the `#3955` explanation. Kept local awaiting Allan's go-ahead before opening an upstream PR on `omacom/omarchy-maclab`.
  - [`tools/j714s-wifi-check.sh`](tools/j714s-wifi-check.sh) (offline tests [`tools/tests/j714s-wifi-check-test.sh`](tools/tests/j714s-wifi-check-test.sh), `55 passed, 0 failed`): strictly read-only, privacy-safe (never prints SSIDs, BSSIDs, MACs, or IPs) audit of board identity, Wi-Fi driver, module `initstate` + holders (`btcentauri_t6050`), root-port DT warm-reset properties, kernel `#3955` module support (draining stdin to avoid `SIGPIPE` under `pipefail` and distinguishing missing decompressors/decompress errors), associated frequency band (anchored `$1 == "freq:"`) + `iwd` `BandModifier6GHz=0.0` (`#101`), and AST-verified `omarchy-m-test` `changes.py` + sibling `network.py` readiness (`--require-reload-ready`, `--require-patched-test`). Verified live read-only on `m5pro14` (`v272-28`): default `PASS (0 fail, 3 warn, 4 pass)`; `--require-reload-ready --require-patched-test` `FAIL (2 fail, 1 warn, 4 pass)`; against patched temp copy `omarchy_m_test: PASS`.
  - **Follow-up for Allan:** (1) approve opening an upstream PR on `omacom/omarchy-maclab` with `patches/omarchy-m-test-wifi-centauri.patch`; (2) once `m5pro14`'s installed kernel upgrades to `aurora-silicon/linux` `main` (carrying `#3955`, shared with `OMS-88`/`OMS-89`) and is associated on `5 GHz` (or `6 GHz` once `omacom/omarchy-mac-pkgs#101` lands), run `bash tools/j714s-wifi-check.sh --require-reload-ready --require-patched-test` and re-run `omarchy-m-test --dry-run` Network section at the `m5pro14` seat to confirm `network.wifi-first-join` passes live end-to-end.

### M5.24 Forensic audit of Dell WD19 USB-C dock reliability on `m5pro14` (`J714s`, `T6050`) (2026-12-11)

- **Symptom reported by Allan (`OMS-94`):** HDMI worked reliably on `m5pro14`, while plugging the Dell USB-C docking station produced *"no image"* intermittently and needed another try/fixes. In `/home/dev/omarchy-m-test-report.json` (`2026-12-11 06:38`, boot `0e493951-317b-4041-9a28-e058cc596c79`), `ports.usb-c` (`3` ports in `/sys/class/typec`), `ports.external-displays` (`DP-1: in use, 3840x2160 preferred`), `ports.external-display-picture`, and `ports.devices-work` (`11 USB device(s)`) passed once lit on an enabled port, while `ports.thunderbolt` skipped (`no Thunderbolt/USB4 domain registered`).
- **Live forensic audit on `m5pro14` (`7.3.0-17.v272-28-ARCH`, `m1n1-aurora 1.6.1.aurora25.v272-1`, across all 27 recorded boots and live sysfs/DT):**
  1. **Left-back USB-C port (`ATC0` / `hpm0` / `spmi-1/1-0c`, next to MagSafe 3) is completely disabled on `J714s` — and `ports.usb-c` hides this by counting MagSafe 3 as port 0:**
     - Exact live port map on `J714s` (`t6050-j714s.dts`):
       - `/sys/class/typec/port0` (`spmi-1/1-08`, `hpm5`, `/soc@200000000/spmi@28a188000/usb-pd@8`): **MagSafe 3** (`apple,no-liquid-detection`, no `connector` DT child, fixed `power_role=[sink]` and `data_role=[device]`). Power-in only; `omarchy-m-test`'s `ports.usb-c` iterates `/sys/class/typec/port*` without filtering power-only MagSafe controllers, reporting `"USB-C ports: 3"` even though only 2 USB-C ports are active.
       - `hpm0` (`spmi-1/1-0c`, `/soc@200000000/spmi@28a188000/usb-pd@c`, **`USB-C Left-back`**, `ATC0`): **`status = "disabled"`**, along with all 27 nodes listed under `/firmware/atc0-handoff` (`atc0_phy`, `usb_drd0`, `acio0`, `acio0_nhi`, `atc0_dpxbar`, `ps_atc0_*`). On every boot all three external DCP engines (`2b2e00000.dcp`, `302e00000.dcp`, `392e00000.dcp`) log `typec-routes/route@2: its DP PHY is disabled, route skipped`. Plugging the Dell dock into the Left-back port gives power only — zero USB host and zero DisplayPort.
       - `/sys/class/typec/port1` (`spmi-1/1-0a`, `hpm1`, **`USB-C Left-front`**, `ATC1`): enabled (`dwc3`, `atc1_phy`, `acio1` USB4, `dcpext0`/`dcpext2` DP alt + `dcpext1` tunnel).
       - `/sys/class/typec/port2` (`spmi-2/2-0c`, `hpm2`, **`USB-C Right`**, `ATC2`): enabled (`dwc3`, `atc2_phy`, `acio2` USB4, `dcpext0`/`dcpext2` DP alt + `dcpext1` tunnel).
     - **Upstream `ATC0` status:** `J714s` is the only T6050 MacBook Pro still including `t6050-j714s-left-back.dtsi` (`/firmware/atc0-handoff`), originally waiting on stalled/conflicting `aurora-silicon/aura#278`. Meanwhile, `aurora-silicon/aura#574` (merged `2026-11-30`) already exports `ATC0` PHY tables on normal boots (and withholds them on debug boots), and `m5pro14`'s installed `m1n1-aurora 1.6.1.aurora25.v272-1` already carries both `aura#574` (`FDT: T6050 ATC0 kept for the debug link: no tunables`) and Aura's ADT display route writer (`%s/typec-routes/%s`, `port-type`). Every other T6050 MacBook Pro (`J714c`, `J716s`, `K114s`, `K114c`, `K116s`, `K116c`) already includes `t6050-atc0-enable.dtsi`.
     - **Why no unverified local `t6050-j714s.dts` `ATC0` patch is emitted here:** `t6050-j714s-display.dtsi` statically references `phys = <&atc2_phy 6>, <&atc1_phy 6>, <&atc0_phy 6>;` on `dcpext0..2` and explicitly warns that an enabled PHY failing to probe (e.g. `atc0_phy` with tunables withheld on a debug boot) holds every `dcpext` until `-EPROBE_DEFER` times out (~10 s), breaking all external displays and causing `apple-sleep` to refuse sleep (`refused: display 1: no provider`, the exact reason `aurora-silicon/linux` reverted J714s HDMI commit `d12c53be6a` on `2026-12-10`). Enabling `ATC0` cleanly on `J714s` upstream requires either moving `dcpext0..2` to Aura-written `typec-routes` (as `J716s` did in `a7bb0af0a0` on `2026-12-10`) or having Aura disable `atc0_phy` on debug boots (`aura#278`).
  2. **Repeatable "no image" black-screen failures on enabled ports (`port1`/`port2`) under `v272-23` / installed `v272-28` (`b32acf0b7844`, `2026-12-01`):**
     - **Journal proof across four attach events in three boots on `m5pro14`** (all 11 USB dock devices enumerate cleanly and `apple-dcp` logs `allocated Type-C DPTX PHY 1/2`; three attaches never asserted `plug_gated: display HPD asserted` and stayed dark, and one suffered a 25 s dark delay before HPD arrived):
       - **Boot `-25`** (`v272-23`, `2026-12-08 23:29:22`, `1-0a` Left-front): dock USB devices enumerated, `allocated Type-C DPTX PHY 1`, **0 HPD**, stayed dark for 21 h.
       - **Boot `-4`** (`v272-28`, `2026-12-10 20:18:14`, `1-0a` Left-front): 25 s dark delay before HPD arrived at `20:18:40`.
       - **Boot `-4`** (`v272-28`, `2026-12-11 06:49:26`, `2-0c` Right, 12 min after overnight `s2idle` wake at `06:37:19`): `383000000.phy: RTKit: Initializing` fired twice back-to-back (`06:49:27`), `allocated Type-C DPTX PHY 2`, **0 HPD**, stayed dark for **66 min** (`06:49` → `07:55`).
       - **Boot `-2`** (`v272-28`, `2026-12-11 07:58:01`, `2-0c` Right, booted with dock already plugged in): `allocated Type-C DPTX PHY 2`, **0 HPD**, stayed dark for **12 min** (`07:58` → `08:10`); physical unplug emitted `2× DPTXController.cpp:4728: logic error: called with device == NULL` (`10×` total across `v272-28` boots) and replug at `08:23:45` lit `3840x2160@60` immediately.
     - **Root causes — all already fixed on `aurora-silicon/linux` `main` after `v272-28`'s base `b32acf0b7844` (`2026-12-01`):** verified via GitHub commit ancestry (`b32acf0b7844` is behind all 10 PRs below) and binary inspection of `m5pro14`'s `appledrm.ko` (`dcp_typec_probe_dropped` absent):
       - **`aurora-silicon/linux#2835`** (`993916221c`, merged `2026-12-05`): `dcp_typec_route_apply()` previously gated premature DP-alt pipeline allocation on `!port->owner && !hpd` only for `26_6_DESKTOP`, `T6041`, and `T8142` — omitting `T6050`. On `v272-28`, the Dell WD19 entering DP Alt Mode immediately allocated a DPTX pipe *before* its internal Synaptics VMM5330 DP MST hub finished bringing up the monitor and asserting HPD. `#2835` gates DP-alt routing on HPD for every SoC including `T6050`.
       - **`aurora-silicon/linux#3908`** (`bf2931e570`, merged `2026-12-02`): guards `dcp_dptx_disconnect_oob()` with `READ_ONCE(dcp->dptxport[port].connected)` (eliminating `DPTXController.cpp:4728: logic error: called with device == NULL`) and keeps firmware 27 direct Type-C DPTX connected across DPMS off (`dcp_typec_keep_dptx_on_dpms()`).
       - **`aurora-silicon/linux#4264`** (`7a21b4ff56`, merged `2026-12-05`): sends `SSPS S3/S0` in `cd321x_prepare()` for `PM_SUSPEND_TO_IDLE` as well as deep sleep — directly explaining the post-`s2idle` Boot `-4` black screen because `omarchy-aurora-firmware` pins `mem_sleep=s2idle` on `J714s` (`j714s-mem-sleep-s2idle.conf`).
       - **`aurora-silicon/linux#3360`** (`8b8af4f0ca`, merged `2026-12-05`): prevents `dptxep` from refilling stalled ports with duplicate unanswered HPD requests (`-ENOSPC` AFK slot exhaustion).
       - **`aurora-silicon/linux#4343`** (`e715eccf8c`, merged `2026-12-04`): raises `TYPEC_MUX_MAX_DEVS` `3 → 8` and stably orders lane muxes (`atc-t6050-dp`) before transactional consumers (`dcp-fabric`).
       - **`aurora-silicon/linux#4516`** (`9f4f20a24d`, merged `2026-12-05`): adds `dcp_typec_probe_dropped()` bounded backoff auto-probes (`2 s / 4 s / 8 s`) + forced DRM detect to recover a Type-C sink dropped after link-up with HPD high without a cable replug.
       - **`aurora-silicon/linux#4568`** (`d568e508d2`, merged `2026-12-05`): clears cached DPTX `link_rate` / `pending_link_rate` on connect.
       - **`aurora-silicon/linux#4057`** (`c0b78482ee`, merged `2026-12-03`), **`#4458`** (`735c5978d8`, merged `2026-12-05`), and **`#3273`** (`b60eced5cb`, merged `2026-12-10`): debugfs `replug`/reset, `PR_Swap` recovery, and firmware 27 dock display hardening.
       - **Live boot evidence on `aurora-silicon/linux` `main`:** in `Boot -1` (`2026-12-11 11:13:47`, `7.3.0-lab80b07262-a317`, `j1211-111302-fbcd` with the Dell WD19 plugged into `2-0c` at boot — the exact boot-plugged scenario that stayed dark 12 min in `Boot -2` on `v272-28`), `2b2e00000.dcp` allocated PHY 2 and asserted `plug_gated: display HPD asserted` within the same second (`11:13:48`), lit `card2-DP-1` cleanly (`11:13:49`), and logged `0` `DPTXController.cpp:4728: logic error` events.
       - **Two open upstream PRs still to track (`2026-12-10`):** [`aurora-silicon/linux#5494`](https://github.com/aurora-silicon/linux/pull/5494) (*"drm/apple: stop Type-C dock ports from going permanently dark after a refused disconnect"*) and [`aurora-silicon/linux#5434`](https://github.com/aurora-silicon/linux/pull/5434) (*"drm/apple: recover a Type-C display after a failed mode set"*).
  3. **Missing `core/linux-firmware-realtek` breaks Dell WD19 Gigabit Ethernet firmware load (same gap as J616c `OMS-7`):**
     - Every dock attach on `m5pro14` logs `r8152 2-1.4:1.0: Direct firmware load for rtl_nic/rtl8153b-2.fw failed with error -2` (`unable to load firmware patch rtl_nic/rtl8153b-2.fw (-2)`). `/usr/lib/firmware/rtl_nic/` does not exist on `m5pro14`; `core/linux-firmware-realtek` (`20261124-1`, Arch Linux ARM `[core]`) provides it.
  4. **Dell WD19 / WD19S hardware architecture — DP Alt Mode only, single-display MST limit (by design):**
     - Live USB-PD partner identity on `port2`: `id_header=0x4c00413c` (Dell), `product=0xb0700712` (**Dell WD19 / WD19S**), partner alt mode **`svid=ff01` (DisplayPort Alt Mode only, `vdo=0x00001c05`, Pin Assignments C/D/E)**, **no `svid=8087` Thunderbolt / USB4**. USB tree: `0bda:5487`/`0bda:0487` (10 Gbps hub), `0bda:5413`/`0bda:0413` (5 Gbps hub), `413c:b06e` (Dell dock EC HID), `413c:b06f` (Synaptics VMM5330 DP MST hub HID), `0bda:8153` (Realtek RTL8153B GbE), `0bda:402e` (USB Audio).
     - `thunderbolt-apple-acio` IS bound on both enabled ports (`2a9ac0000.acio` Left-front and `381ac0000.acio` Right); `thunderbolt-apple-nhi` registers domains dynamically only while a Thunderbolt/USB4 partner attaches, so `0` domains and `ports.thunderbolt` skipping are **by design** with a WD19/WD19S.
     - Apple DCP (matching macOS) does not support DP MST over USB-C DP Alt Mode: **1 monitor through the WD19 works at full resolution** via SST (verified live on `card2-DP-1`: Samsung `U28E590` `3840x2160@60` preferred, `8100 Mb/s × 2`, `DSC=n`), while 2 independent external displays require either a Thunderbolt/USB4 dock (tunneling two DP streams) or HDMI + one USB-C port.
- **Tooling & docs added to this repo (`OMS-94`):**
  - [`tools/j714s-usbc-dock-check.sh`](tools/j714s-usbc-dock-check.sh) (offline tests [`tools/tests/j714s-usbc-dock-check-test.sh`](tools/tests/j714s-usbc-dock-check-test.sh), `81 passed, 0 failed`): strictly read-only, privacy-safe (never prints serial numbers, product/manufacturer strings, EDID, MACs, SSIDs, or IPs) audit of board/`mem_sleep` mode, Type-C/USB-PD ports (separating MagSafe 3 `port0` from USB-C ports, flagging disabled DT USB-C ports, active `/firmware/atc0-handoff` with disabled targets, and unprobed enabled DT controllers, checking `m1n1.bin` `aura#574` + route-writer readiness, reporting PD VID/PID + alt modes), USB4/Thunderbolt `acio`/`nhi` state (flagging unbound enabled `acio` controllers and missing bus when a TB/USB4 partner is attached), external `DP-*`/`HDMI-A-*` connectors (catching connected-but-unlit displays and DP-alt-without-HPD dark screens), `appledrm` module check for `dcp_typec_probe_dropped` (`#4516` in `appledrm`, plain/`.zst`/`.xz`/`.gz`), `rtl_nic/rtl8153b-2.fw` presence, and a count-only ordered kernel boot-log signature scan tracking per-DCP unanswered `allocated Type-C DPTX PHY` events (`--require-all-ports`, `--require-dock-fixes`, `--require-realtek-fw`, `--require-dock-display`).
  - Verified live read-only on `m5pro14` (`v272-28`, Dell WD19 on `port2` Right, `U28E590` lit on `card2-DP-1`): default `PASS (0 fail, 4 warn, 3 pass)` (flagging disabled `ATC0`, missing post-`v272-28` `dcp_typec_probe_dropped` amplified by `mem_sleep=s2idle`, missing `rtl8153b-2.fw`, and `rtl8153b-fw-err=1` in journal); strict `--require-all-ports --require-dock-fixes --require-realtek-fw --require-dock-display` `FAIL (3 fail, 1 warn, 3 pass)` (`external_displays: PASS`).
  - Updated [`docs/j714s-image-plan.md`](docs/j714s-image-plan.md) to track `core/linux-firmware-realtek` (`rtl_nic/rtl8153b-2.fw`, matching J616c `OMS-7`) and `tools/j714s-usbc-dock-check.sh`.
- **Follow-up for Allan (next physical test & approvals on `m5pro14`):**
  1. **Port placement:** plug the Dell WD19 into **USB-C Left-front** or **USB-C Right** (never Left-back next to MagSafe 3, which is disabled by `atc0-handoff` on `J714s`), and attach **1 display** through the WD19 (use the built-in HDMI port for a second external display, or a Thunderbolt/USB4 dock for dual displays over one cable).
  2. **Install Realtek dock Ethernet firmware (requires Allan's approval — writes to rootfs/initramfs via `pacman`):**
     ```bash
     # Read-only check first (expected: missing /usr/lib/firmware/rtl_nic/rtl8153b-2.fw):
     bash tools/j714s-usbc-dock-check.sh --require-realtek-fw
     # Install (undo: sudo pacman -Rns linux-firmware-realtek):
     sudo pacman -S --needed core/linux-firmware-realtek
     # Re-verify (expected: realtek_firmware: PASS):
     bash tools/j714s-usbc-dock-check.sh --require-realtek-fw
     ```
  3. **Upgrade `m5pro14`'s kernel to `aurora-silicon/linux` `main`** (shared with `OMS-88`/`OMS-89`/`OMS-93`, carrying `#2835`, `#3908`, `#3360`, `#4343`, `#4264`, `#4516`, `#4568`, `#4057`, `#4458`, `#3273`; track open `#5494`/`#5434` and upstream `J714s` `ATC0` enablement), then verify `bash tools/j714s-usbc-dock-check.sh --require-dock-fixes --require-realtek-fw --require-dock-display` and test cold boot, hot-plug, DPMS standby, and `s2idle` wake with the Dell WD19 plugged in.

### M5.25 Upstreamed `G-23` fixes to official `omacom/*` channels (2026-12-11)

- **New official upstream PRs opened (verified with `bash scripts/ci-local cli`):**
  - [`omacom/omarchy-maclab#99`](https://github.com/omacom/omarchy-maclab/pull/99) (`OMS-87`, `patches/omarchy-m-test-sleep-external-power.patch`, `7302e7b6`): `fix(cli): handle HandleLidSwitchExternalPower and timeout duration in sleep.lid-suspend`.
  - [`omacom/omarchy-maclab#100`](https://github.com/omacom/omarchy-maclab/pull/100) (`OMS-89`, `patches/omarchy-m-test-sensors-soc-bus.patch`, `a800c1ac`): `fix(cli): search soc@ buses and classify quaternion-only AOP IMU in sensors.motion`.
  - [`omacom/omarchy-maclab#101`](https://github.com/omacom/omarchy-maclab/pull/101) (`OMS-93`, `patches/omarchy-m-test-wifi-centauri.patch`, `781c8673`): `feat(cli): support Apple N1 apple_centauri_t6050 in network.wifi-first-join`.
- **Existing official upstream PR updated:**
  - [`omacom/omarchy-maclab#74`](https://github.com/omacom/omarchy-maclab/pull/74) (`OMS-91`, `patches/omarchy-m-test-hardware-drivers-t6050.patch`, rebased onto `37c284576dc7` at `866dd05e`, [update comment](https://github.com/omacom/omarchy-maclab/pull/74#issuecomment-7607843735)): widened to `fix(cli): recognize Linux 7.3 T6041/T6050 by-design unbound nodes in hardware.drivers`.
- **Official review comments posted on active teammate PRs (no competing PRs opened):**
  - [`omacom/omarchy-maclab#90`](https://github.com/omacom/omarchy-maclab/pull/90#issuecomment-7607776987) (`OMS-91`): flagged T6050 `apple,t6050-sep` `status = "disabled"` so `#90` can also clear `apple,mesa-fingerprint` on M5 Pro.
  - [`omacom/omarchy-maclab#68`](https://github.com/omacom/omarchy-maclab/pull/68#issuecomment-7607777380) (`OMS-92`): shared the four `m5pro14` / Linux 7.3+ findings (`card*-eDP-*/notch` live state, NUL-terminated ASCII `b"0\x00"` / `aurora,show-notch` parsing, PROLED XDR modes `3024x1986`/`3472x2266`, deterministic connected-first DRM scan).
  - [`omacom/omarchy-mac-pkgs#142`](https://github.com/omacom/omarchy-mac-pkgs/pull/142#issuecomment-7607777768) (`OMS-90`): confirmed lock-only keyboard blanking on `omarchy 4.6.1-1` / `f03edf86`, reported M5 Pro `J714s` readiness, and shared local verification of all four before-merge fixes.
- **Intentionally kept local (not sent upstream):**
  - `patches/omarchy-m5-j714s-camera-ispane.patch` (`betizzel/omarchy-m5` is not an official Omarchy channel).
  - `patches/linux-t6050-j714s-camera-ane-mlvnr.patch` (`aurora-silicon/linux` requires exact-head live hardware verification on `m5pro14`, awaiting approval to update Stage 2 `boot-ctxr.bin` and extract `ispane-j714s.afpp`).

### M5.26 Enabled and verified Touch ID end-to-end on M5 Pro (J714s) (2026-12-11)

- **Read-only preflight on `m5pro14` (`7.3.0-17.v272-28-ARCH`, `m1n1-aurora 1.6.1.aurora25.v272-1`, `aurora-sep 1.17.g8679514f4dff-3`, `libfprint-aurora 1.94.100-1`, `fprintd 1.94.5-2`, `omarchy 4.6.1-1`, `omarchy-mac 0.2.13-4`):**
  - DT & manifests: `/proc/device-tree/soc/spi@505108000/fingerprint@0` (`apple,mesa-fingerprint`, `firmware-name: apple/mesacal-j714s.bin apple/msrk-j714s.bin`), `sep@502600000` (`iboot-manifest` `8,066 B`, `local-policy-manifest` `2,917 B`), `/chosen/apfs-preboot-uuid`, and `/dev/disk/by-partlabel/iBootSystemContainer` all present.
  - ESP factory records (`/boot/efi/asahi/all_firmware.tar.gz`): `1 FSC2`, `1 MSRk`, `1 seal for chip 00006050`, `2 trustobject`.
  - xART metadata audit (`apfs-xart-inspect.py`, read-only): single unsnapshotted, uncloned `.gl` extent (`snapshot_count=0`, `links=1`, `refcount=1`, `shift_blocks=0`, `12/12` live records CRC-valid, `0` malformed).
  - Backed up `/dev/disk/by-partlabel/iBootSystemContainer` to root-only `/var/lib/aurora-rollback/iboot-system-container-2026-12-11.img.zst` (`8.3 MiB`, `0600`) with verified `sha256sum` match before opting in.
- **Opt-in & first SEP bring-up (`OMS-96`):**
  - Created `/etc/modprobe.d/aurora-sep-xart.conf` (comment-only override clearing `/usr/lib/modprobe.d/aurora-sep-xart.conf`'s `install apple_sep /bin/false` and legacy `xart_writes`/`provision_keybag` options, which `v272-28` removed in `aurora-silicon/linux#2591`; keeps `xart_guard` at `T6050`'s kernel default `1`).
  - Ran `aurora-touchid-setup`: built `/usr/lib/firmware/apple/mesacal-j714s.bin` (`133,820 B`, `0600`) and `/usr/lib/firmware/apple/msrk-j714s.bin` (`14,241 B`, `0600`).
  - Enabled `aurora-sep.service` (pulling in `aurora-sep-ready.service`) and rebooted `m5pro14`.
  - First boot with SEP: `502600000.sep` (`T6050/J714s, K116s, J716c`, `warm`, `variant5`) attached in `617 ms`, ready in `1479 ms`, all `12/12` endpoints (`cntl sbio scrd sse hdcp xars sks xarm hibe pnon skdl stac`), trusted keys sealed & unsealed in `1 s`, HWRNG live (`32 B`), `xart_guard=1` protecting all 10 pre-existing macOS session records (`0` refusals), `apple-mesa spi0.0` bound (`8 MHz`, mode 2, IRQ 184 interrupt-driven capture), `/dev/sep-bio` present, `fprintd-list dev` showing `Apple secure enclave fingerprint sensor`.
- **Enroll → Lock-screen unlock → Reboot → Restore → Match proof (all live on `m5pro14`):**
  - **Enroll:** `fprintd-enroll -f right-index-finger dev` completed in `36 s` (`enroll-completed`; `user 1000 now has 1 enrolled identity in the enclave`, `catacomb state Some(7)`).
  - **Pre-reboot match:** `fprintd-verify dev` returned `Verify result: verify-match (done)` in `0.98 s` (`SAVE_LOCKOUT` + `TemplatesUpdated` persisted in `561 ms`, `0` `xart_guard` refusals).
  - **Lock screen:** `OMARCHY_INSTALL_USER=dev OMARCHY_PATH=/usr/share/omarchy omarchy-apply-lock` installed `/etc/pam.d/omarchy-lock-fingerprint`, `/usr/lib/systemd/system-sleep/fprintd-resume`, and `/etc/systemd/system/fprintd.service.d/10-stop-timeout.conf` (`omarchy-shell`'s lock screen gates Touch ID on `/etc/pam.d/omarchy-lock-fingerprint`); live lock-screen unlock with Touch ID succeeded.
  - **Post-reboot Catacomb restore & match:** after a clean reboot (no re-enrollment):
    - `aurora-sep status` returned **`PASS` (`23 pass, 0 warn, 0 fail`)**: `attach_ms=615`, `ready_ms=1444`, `restore=restored` (`Touch ID: restored 1 enrolled identity/identities; enrolment survived reboot`, `unlock preflight gate passed for user 1000`), `xart-guard-refusals=0`, `xarm-failures=0`, `log-errors=0`, `log-warnings=0`.
    - `fprintd-verify dev` returned **`Verify result: verify-match (done)`** in `2.15 s` (`SAVE_LOCKOUT` + `TemplatesUpdated` persisted in `561 ms`, `0` `xart_guard` refusals, `aurora-sep status` still `23 pass, 0 warn, 0 fail`).
    - `lab test --dry-run --unattended` Touch ID checks: **`sep.attach: PASS`**, **`touch-id.ready: PASS`**.
- **Official upstream `omacom/omarchy-mac-pkgs#255` cross-check:**
  - Running `omarchy-mac`'s `touchid-root-key` with `#255`'s `"00006050"` chip entry (`--chip 00006050 --record MSRk` and `--record FSC2` against `/boot/efi/asahi/all_firmware.tar.gz`) matched `/usr/lib/firmware/apple/msrk-j714s.bin` (`14,241 B`) and `/usr/lib/firmware/apple/mesacal-j714s.bin` (`133,820 B`) **byte-for-byte** (`--check` exit `0` on both).
  - Note for `#255`: on `v272-28`+ (post-`aurora-silicon/linux#2591`), `xart_writes=1 provision_keybag=1` is ignored as unknown parameters; `#283` gates stale `apple_sep` modprobe options. Posted the second J714s hardware verification receipt on [omacom/omarchy-mac-pkgs#255](https://github.com/omacom/omarchy-mac-pkgs/pull/255#issuecomment-7608899455).

---

## 4. Open work for owning the M5 Pro build

1. **Completed (`2026-12-09`–`2026-12-10`, Goal `G-22`):**
   - Upgraded `m5pro14` to `linux-aurora v272-28`, `m1n1-aurora aurora25` (SLC + GPU OPPs),
     `omarchy-aurora-firmware j714s16-5`, `omarchy 4.6.1rc1-1` / `greetd`, `hyprland-m5 0.57.2-6`
     against `hyprgraphics 0.8.0-1`, and `omarchy-hyprland-titlebars 0.7.4-6` (`M5.6`–`M5.9`, `M5.14`).
   - Opened all official upstream PRs (`omacom/omarchy-pkgs#5327`, `omacom/omarchy-mac-pkgs#300`,
     `omacom/omarchy-mac-pkgs#301`, `omacom/omarchy-maclab#97`, `aurora-silicon/mesa#1631` comment)
     and moved `m5pro14` off external `[omarchy-m5]` onto official repos only (`M5.14`).
   - Added [`docs/j714s-image-plan.md`](docs/j714s-image-plan.md),
     [`tools/derive-j714s-image`](tools/derive-j714s-image), and
     [`tools/tests/derive-j714s-image-test.sh`](tools/tests/derive-j714s-image-test.sh) (`M5.13`, `OMS-83`).
2. **Track official upstream PRs & retire remaining M5 holds:** once `omacom/omarchy-pkgs` ships
   `T6050`/`v272` builds of `linux-aurora`, `aura`/`m1n1-aurora`, `uboot-aurora`, and `hyprland`
   (`#3854`, `#4411`, `#5327`) and `omacom/omarchy-mac-pkgs` merges `#300`/`#301`, drop the
   corresponding `IgnorePkg` holds and temporary `/etc/profile.d/60-aurora-m5-display.sh` +
   `/etc/systemd/system/greetd.service.d/20-aurora-m5-wait-for-display.conf` drop-ins on `m5pro14`.
3. **Interactive follow-ups (`M5.12`, `M5.17`, `M5.18`, `M5.19`, `M5.20`, `M5.21`, `M5.22`, `M5.23`, `M5.24`):** once approved, extract `ispane-j714s.afpp`, install `core/linux-firmware-realtek` (`M5.24`, `r8152` RTL8153B dock Ethernet firmware), and upgrade `m5pro14`'s kernel + Stage 2 DTB (`boot-ctxr.bin`) to `aurora-silicon/linux` `main` (which already carries `#4441` for `aop-sensors-accel`/`aop-sensors-gyro` + `sensors.motion` via existing Aura `#306` Stage 2 calibration handoff, `#3955` for safe `apple_centauri_t6050` warm-reset reload, and the `2026-12-05` Type-C dock display + `s2idle` `SSPS` fix batch `#2835`/`#3908`/`#3360`/`#4343`/`#4264`/`#4516`/`#4568`/`#4057`/`#4458`/`#3273`) + `patches/linux-t6050-j714s-camera-ane-mlvnr.patch`, verify `bash tools/j714s-motion-check.sh --require-motion-ready --probe-devmotion`, `bash tools/j714s-wifi-check.sh --require-reload-ready`, and `bash tools/j714s-usbc-dock-check.sh --require-dock-fixes --require-realtek-fw --require-dock-display`, and re-run `camera.image`, `sensors.motion`, (on `5 GHz`/`6 GHz`) `network.wifi-first-join`, and cold-boot/hot-plug/`s2idle`-wake Dell WD19 dock tests on Left-front/Right USB-C at the seat (while tracking open `aurora-silicon/linux#5494`/`#5434` and upstream `J714s` `ATC0` Left-back enablement); re-run the `sleep` section on battery (or once `patches/omarchy-m-test-sleep-external-power.patch` lands upstream in `omacom/omarchy-maclab`) to confirm `sleep.lid-suspend` and `sleep.wifi-after-resume` pass; share the `#142` review fixes / `omarchy 4.6.1-1` lock-only confirmation on `omacom/omarchy-mac-pkgs#142` (or run the reversible `/usr/local` trial in `M5.20`) and re-run `input.auto-keyboard-light` + `input.keyboard-light-follows-room` once `#142` lands in `omarchy-mac`; rebase open `omacom/omarchy-maclab#74` onto `main` and apply `patches/omarchy-m-test-hardware-drivers-t6050.patch` (or open a follow-up PR with the T6050 delta once `#74` merges) and flag the T6050 `apple,t6050-sep` `status = "disabled"` nuance on `omacom/omarchy-maclab#90` so `hardware.drivers` passes with `0` unclaimed on `m5pro14`; share the 4 hardware/kernel review findings (`card*-eDP-*/notch`, `b"0\x00"`/`aurora,show-notch` parsing, PROLED XDR modes, deterministic connector ordering) on open `omacom/omarchy-maclab#68` so `display.notch-strip` passes cleanly on Linux 7.3+ (and track `omacom/omarchy-mac-pkgs#283` to retire the stale `asahi-notch.conf` warning); approve opening an upstream PR on `omacom/omarchy-maclab` for `patches/omarchy-m-test-wifi-centauri.patch` (and track `omacom/omarchy-mac-pkgs#101` for M5 6 GHz `iwd` defaults); and track `speakerguardd-v2` recognition in `omarchy-maclab` plus `j714s` Touch ID eligibility once `aurora-sep` adds `T6050`.
