# Omarchy on a MacBook Pro 16" M4 Max (J616c): the journey

A running log of getting Omarchy onto this Mac (Mac16,5, board J616c, chip T6041) through
omacom/omarchy-mac-installer, and of the J616c support written along the way. It lives in the
allanclempe/omarchy-m4 repo with the scripts and patch the work produced (section 10). Paths
under `build/`, `~/` or a machine name in sections 2 to 9 are working trees on the build Mac or the
dev machines at the time, not files in the repo. Nothing has gone upstream yet: no PR to omacom or
aurora-silicon.

Last updated: 2026-11-15.

> For the **MacBook Pro 14" M5 Pro (`J714s`, `T6050`)**, see [`JOURNEY-M5.md`](JOURNEY-M5.md).

---

## 1. Starting point

- **Goal:** run Omarchy (Arch + Hyprland) natively on this Mac and contribute M4 Max support
  upstream.
- **Upstream status:** omarchy-mac-installer supports M1, M2, M3 and the MacBook Neo. Every M4
  Mac is refused (`scripts/supported-models.json`).
- **Advice from Marcelo Alcântara (maralcbr, installer maintainer):**
  - Use omacom/omarchy-mac-installer.
  - He had "modified our installer with an image based on the Aurora kernel".
  - Later, about the J616c image: build it ourselves.
- **Repos involved:**
  - omacom/omarchy-mac-installer
  - omacom/omarchy-pkgs and omacom/omarchy-mac-pkgs (Omarchy packages)
  - aurora-silicon/linux, aura, u-boot, alarm-aurora and aurora-installer (Aurora Silicon, where
    the M4 Max bring-up happens)

## 2. Preparing this Mac

- **Developer tools:** Xcode Command Line Tools, then full Xcode with its licence accepted.
- **macOS:** updated from 26.3 to 26.7.3. The pinned engine needs the system firmware to be at
  least as new as the 26.6.2 OS firmware it installs.
- **Local toolchain:** in `~/aurora-m4/toolchain` and `~/.local/bin`, because there is no
  Homebrew.

  | Tool | Version or note |
  | --- | --- |
  | uv | provides Python 3.12 and 3.14 |
  | Bash | 5.2, built from source |
  | GNU make | 4.4 |
  | dtc | |
  | LLVM | 23 |
  | Rust | 1.100 |
  | Lima | 2.3.0 |

- **Claude Code permissions:** `.claude/settings.local.json` allows `make`, `gmake` and
  `git clone` in this project.

## 3. Step 1: a developer-catalog admission for J616c (modelled on PR #133, J713)

- **Branch:** local and uncommitted, `j616c/developer-admission` in `omarchy-mac-installer-git/`.
- **Patch:** the whole branch is `patches/j616c-installer.patch` in this repo, against `a576543`
  (section 7).
- **Changes:**
  - **Engine patch:** chip `0x6041` (T6041) and device `j616cap`, both pinned to 26.6.2 OS
    firmware.
  - **Overlay:** a J616c board Stage 1 (`esp/aurora/stage1-j616c.bin`) and a J616c Stage 2
    (`esp/m1n1/boot-j616c.bin`).
  - **`supported-models.json`:** `apple,j616c` in the **developer** section only. Public
    builds still refuse every M4.
  - **`MacModelNames.swift`:** the friendly name for J616c.
  - **Tests:** M4 Max adapter, firmware-selection and catalog tests.
- **Engine re-pinned:** `v0.9.2-omarchy.20261113.0b0aa194ccb5`, built twice with
  byte-identical results.
- **Results:**
  - Python `test/all` passes (831+ tests).
  - `swift test` passes: 638 XCTest tests, 0 failures, 1 skipped (needs a private catalog).
    (An earlier draft of this log said 833; that was wrong.)
  - The live host test on this Mac reads `Mac16,5 / J616c / Apple M4 Max` (`apple,j616c`).
  - The engine's firmware selection with this Mac's real values picks 26.6.2 and a 6 GB stub.

## 4. Step 2: first boot files (later found to be wrong)

- **What I built from source:**
  - aura Stage 1 (`RELEASE=1 CHAINLOADING=1`).
  - aura Stage 2 (`ESP_STAGE2=1`).
  - The `t6041-j616c.dtb` device tree from aurora-silicon/linux integration/aurora.
  - A composed Stage 2 (`build/boot-j616c.bin`) using the U-Boot from Omarchy edge,
    `uboot-aurora 2026.07.aurora6`.
- **Why it's wrong:** aurora-silicon/alarm-aurora#244 shows that U-Boot before `250385f8`
  stops on T6041 with `Unsupported SoC`. The Omarchy edge `aurora6` build is one of those.
  **Don't use `build/boot-j616c.bin`.**

## 5. What Omarchy's package repos can and can't do for J616c

Omarchy edge (`pkgs.omarchy.org/edge`) on 2026-11-13:

- **Kernel:** `linux-aurora 7.2.11.aurora16` is built from omacom/linux-aurora `bed544bd`,
  which has **no T604x device trees**.
- **U-Boot:** `uboot-aurora 2026.07.aurora6` doesn't recognise T6041.
- **Boot loader:** `m1n1-aurora 1.6.1.aurora23` **replaces `aura`** and conflicts with it.

Aurora Silicon's signed ALARM testing repo (`aurorasilicon.org/alarm-aurora/testing/aarch64`,
key `A33623FB…219B20F7`) has the right set:

| Package | Version | What matters |
| --- | --- | --- |
| `linux-aurora` | 7.3.0.aurora1-36 | ships `t6041-j616c.dtb`; sha256 `9ff674b9…` |
| `uboot-aurora` | 2026.07.aurora11-1 | recognises T6041; sha256 `86c10a56…` |
| `aura` | 1.0.0b12.1-1 when first checked, 1.0.0b13-1 at derivation time | raw and Mach-O Stage 1, Stage 2 m1n1 and the `monitor-free` marker |
| `asahi-scripts` | 20261023-9 | Aurora's `update-m1n1` (bootchain.py) and the Stage 2 trial and commit services |

All four hashes match the repo database. In the derivation, pacman checked every package's
signature against Aurora's key (fingerprint confirmed before use).

## 6. The big finding: M4-class Macs boot from a padded Mach-O Stage 1

From aura's docs and aurora-installer's code (`Recovery/README.md`, `AuraStage1.swift`,
`NativeBootChain.swift`):

- **Enrolment:** on M4 and later (T8132, T6040/T6041, T8140 and newer), iBoot confines each
  secondary core's EL2 execution to a window (CTXR_D). It ends where the boot object's
  read-only region ends (kmutil's `kcrz`).
- **Padding:** aura's Stage 2 refuses to start the OS without a usable 128 MiB window. Aurora
  therefore enrols aura's **Mach-O** boot object (`aura-boot.macho`) with `__TEXT_EXEC` padded
  with zeros to about 146 MiB, using `kmutil configure-boot -c <obj> -v <vol> --compress`,
  never `--raw`.
- **Stage 2 location:** the padded Stage 1 loads **`m1n1/boot-ctxr.bin`**, not
  `m1n1/boot.bin`. On T604x Macs with the `monitor-free` marker, Aurora's `update-m1n1` writes
  that file.
- **Omarchy's current flow:** its Recovery app accepts only `bootMode: raw` and
  `stage2Path: m1n1/boot.bin`, and enrols with
  `--raw --entry-point 2048 --lowest-virtual-address 0`. A raw Stage 1 can't arm the window,
  so **J616c needs a new Mach-O mode in the Omarchy installer**.
- **Risks still open:**
  - Omarchy boots Limine and a UKI, not GRUB. If the kernel is loaded outside the window,
    aura's docs say it still boots, but on the boot CPU only.
  - A kmutil in Recovery hasn't yet been tested on a padded object (Aurora's README says so
    too).

## 7. Upstream work this builds on

- **omacom/omarchy-mac-installer#212:** collects M4-family (BCM4388 C2) Wi-Fi firmware from the
  installed macOS. Without it, an M4 install has no Wi-Fi, and it refuses a J616c package that
  lacks the board's Wi-Fi. Our branch is now fast-forwarded onto it (`a576543`), with the J616c
  changes re-applied uncommitted.
- **omacom/omarchy-mac-installer#157:** "Recovery: add Mach-O NV2 mode". It is open, has
  conflicts and doesn't pad. Used as a reference only.

## 8. What was built

### 8.1 The edge image (official recipe)

Built with the repo's own `image-builder/` in an arm64 Ubuntu 26.04 VM (Lima, VZ, rootful Docker).

- Inputs: `channel_set=omarchy-edge-d6cc6b6b3c83`, signed by the Omarchy key `40DFB630…`.
- Output: `omarchy-2026.11.13-aarch64-apple-silicon-mac-edge-os-package.zip`, 3,598,414,409 bytes.
  Both of the builder's contract checks pass.

### 8.2 The J616c derivation (`tools/derive-j616c-image`)

It runs in a privileged ALARM container and takes the edge image, its rootfs, Aurora's key and a
Recovery build. It:

1. adds `[aurora]` first in `pacman.conf`, with `aurora-keyring` and `IgnorePkg = m1n1-aurora`;
2. removes `m1n1-aurora` and installs `linux-aurora 7.3.0.aurora1-36`, `aura 1.0.0b13-1`,
   `uboot-aurora 2026.07.aurora11-1` and Aurora's `asahi-scripts 20261023-9`;
3. lets the image's own hooks rebuild the UKI (`EFI/Linux/omarchy_linux-aurora.efi`, kernel
   `7.3.0-1-36-ARCH`) and checks the kernel ships `t6041-j616c.dtb`;
4. builds `m1n1/boot.bin` and the confined `m1n1/boot-ctxr-j616c.bin` with Aurora's
   `update-m1n1`, then checks that the J616c tree and U-Boot are inside it and that it fits aura's
   16 MiB slot;
5. stages `esp/aurora/stage1-j616c.bin` (raw) and `stage1-j616c.macho` (Mach-O), and points the
   MacBook Neo's pair (`stage1-j700.bin`, `boot-j700.bin`) at the same aura build;
6. replaces the image's Recovery app with one built from this branch (it knows `macho-ctxr`);
7. re-seals `@factory`, runs `e2fsck` and `btrfs check`, and zips the payload.

The builder's own `mac-image-check payload edge … --profile release` passes on the result.

### 8.3 Engine: `macho-ctxr` for `j616cap`

- The engine fills the raw Stage 1 with `m1n1/boot-ctxr.bin`, copies its config block into
  aura's Mach-O object (a port of Aurora's `MachOBootObject.fill`) and stages both for Recovery
  as mode `macho-ctxr`.
- It refuses a J616c payload without the native Recovery app.
- Re-pinned as **`v0.9.2-omarchy.20261113.d0241e13f2b5`**: 17,911,222 bytes, sha256
  `db339847…66f1b5`. Two repacks were byte-identical.

### 8.4 Recovery app: the `macho-ctxr` mode

- `MachOStage1.swift` ports aurora-installer's `AuraStage1.swift` (MIT, at `b43c3d81`).
- Before enrolment, Recovery:
  - checks that the object's config block names this install's ESP and `m1n1/boot-ctxr.bin`;
  - pads `__TEXT_EXEC` to the 128 MiB window and checks free space;
  - checks that `kmutil configure-boot` offers `--compress`;
  - runs `kmutil inspect` and requires `kcbz 0` and the expected `kcrz`.
- It then enrols with `--compress`, with a 30-minute authorization timeout.
- **Cross-check on this Mac:** `kmutil inspect` on the padded real aura object reported
  `kcrz 153141248`, `kcbz 0` and `kcwf 153141248`, exactly what the code computes. The padded
  size is 153,190,400 bytes.

### 8.5 Tests

| Suite | Result |
| --- | --- |
| `test/all` (Bash 5.2, Python 3.12) | 863 tests pass (62 skipped) |
| `swift test` | 638 tests, 0 failures, 1 skipped |
| Recovery `test-all.sh` | 20 checks pass |
| Engine overlay | 162 tests (asahi) and 34 (recovery) |

### 8.6 Developer catalog and app (in progress)

- **Local key:** a local Ed25519 catalog key (`build/dev-catalog/keys/`, never shared), with trust
  root `sha256:e22b1ea6…6c47`.
- **Release descriptor:** an ad-hoc descriptor on `.invalid` hosts, so nothing can ever be
  fetched.
- **Sealed developer catalog:**
  - 36 models, sequence 1794561495, evidence revision `j616c-dev.20261113`.
  - The main group (every supported Mac, as the generator requires) shares the J616c payload.
  - `apple,j616c` has its own metadata, limited to 26.6.2 firmware.
- **J616c payload:** sha256 `704f48f5…06edb0`, 3,919,297,365 bytes. It passes the builder's
  release payload check and the engine's `validate_payload`, and its Recovery executable is
  `2db9d308…`, the `macho-ctxr` build.
- **Developer app:** `build/dev-app/Omarchy Installer.app`, version 2.3.16 (build 2611130925),
  built with `OMARCHY_DEVELOPER_BUILD=1 OMARCHY_OFFLINE_BUILD=1`.
  - Ad-hoc signed, 3.7 GB with the payload embedded.
  - Its own Recovery template is that `macho-ctxr` source, re-signed inside the app. It is used
    only for payloads without `recovery_gui`, while this payload uses its own copy.
- **Developer package:** `build/Omarchy-J616c-Developer.pkg`, unsigned, for local use only.
  - 3,948,399,572 bytes, sha256 `c44dc316…bbb9b0`.
  - Installing it registers the root helper, and the helper blocks older builds until it is
    removed (see `Packaging/README.md`).

### 8.7 Install on this Mac

**Attempt 1 (2026-11-13, approved by the owner): failed in `install_stub_and_esp`.**

- **What worked:** inspection admitted `apple,j616c`, then the plan, the macOS resize (to 857 GB), the
  6 GB stub container with its 26.6.2 Recovery, and the ESP, Boot and Root partitions.
- **Diagnosis:** the engine's stderr tail was empty, so I replayed each step offline against the
  real payload and the still-attached 26.6.2 ramdisk.
  - Stage 1, the Mach-O fill and the ESP layout all pass on the real payload.
  - Wi-Fi: board `hostomel`, and the installed macOS has every file it needs. Bluetooth is
    complete too.
  - **The cause:** the fallback firmware archive. PR #212's `_SystemWiFiArchive` copied
    `/usr/share/firmware/wifi` with `shutil.copytree`, whose `copystat` calls `chflags`. Every
    file on the sealed system volume carries SIP's `restricted` flag, which even root can't set,
    so it fails with `EPERM`.
  - This only affects M4 Pro and M4 Max Macs collecting Wi-Fi from macOS, so it is an upstream
    bug in #212 worth reporting.
- **Fix:** `omarchy_wifi._stage_tree` copies names, bytes, modes and symlinks only. A new test fails
  on the old code and passes on the new. Replayed live on this Mac, the archive builds
  (43 MB, 363 C2 entries).
- **Rebuilt:**
  - Engine `v0.9.2-omarchy.20261113.e19ff4512988` (sha256 `6f9176af…`, 17,911,578 bytes;
    two repacks identical).
  - `test/all` passes (864 tests).
  - Catalog re-signed, app build 2611131000, package sha256 `0053c6a1…f0f0`.

## 9. Things that went wrong, and the fixes

| Problem | Fix |
| --- | --- |
| No git or Python on a fresh macOS | used tarballs and curl, then CLT, uv Python 3.12 and Bash 5 |
| `apple-installer-identity-test` needs a git checkout | moved the work into a real clone |
| The dtc build failed on a clang warning flag | built with `WARNINGS=-Wall` |
| The macOS update wiped the scratchpad | rebuilt the engine and reproduced the same hash |
| `mac-image-check` refused the J700 Stage 2 | the derivation now rebuilds the J700 pair from aura too |
| loop devices leaked across derivation runs | `loop` ran in a `$(...)` subshell, so cleanup never saw them; fixed |
| the edge image's Recovery app predates `macho-ctxr` | the derivation swaps in a Recovery build from this branch |
| pr-212's Wi-Fi test fails on macOS (`/var` vs `/private/var`) | not a J616c issue; run `test/all` with a real-path `TMPDIR` |
| `sudo` doesn't work inside `!` commands | the owner accepted the Xcode licence in a separate terminal |
| Lima VZ guests use ACPI with no device tree | the image builder fakes the device tree in its chroot, so this is fine |
| Mac folders are mounted read-only in the VM | logs and outputs stay in the VM's `~/work` and are copied out with `limactl copy` |

## 10. Where things are

In this repo:

| What | File |
| --- | --- |
| Agent and team context | `AGENTS.md` |
| Installer changes (admission, Mach-O Recovery modes, engine, Wi-Fi fix) | `patches/j616c-installer.patch`, against omarchy-mac-installer `a576543` |
| J616c image derivation | `tools/derive-j616c-image` |
| Same-size file overwrite on an unmounted FAT ESP | `tools/esp-overwrite-same-size.py` |
| Stage 2 over USB with console capture | `tools/aura-usb/` |
| Team write-up | `j616c-boot-fix.html` |

Not in the repo, because they are build outputs or too large: the engine, payloads, signed
developer catalog and its key, the app and package, Aurora's packages, the Lima build VM and the
Mac data dump. They are rebuilt from the files above on the build Mac (sections 3 and 8).

**Attempt 2 (2026-11-13): installed, 1TR enrolment finished, boot loops.**

- **The old partitions remain.** Remove wasn't run first, so the first attempt's partitions are still
  there (its stub container `DFF95EA9…` and its unformatted ESP `406A9E32…`). The new install
  sits ahead of them: ESP `272043E7…` (disk0s4); macOS is now 720 GB.
- **The new ESP is complete:** `m1n1/boot-ctxr.bin`, `m1n1/boot.bin`, the UKI, Limine and
  `vendorfw`.
- **In 1TR,** the Recovery step padded, inspected and enrolled the object and reported success.
- **Symptom:** choosing Omarchy shows the Apple logo and iBoot's progress bar, then the Mac
  reboots. That repeats until it drops into startup options. No aura text ever appears.
- **The enrolled Stage 1 is aura's `dev` build (1.0.0b13-gf0f180af).** When it runs but can't
  start Stage 2 or the OS, it prints the reason on the panel and offers the proxy, then reboots
  after 10 s. Seeing no text means the failure comes before aura draws anything: iBoot itself, or
  aura faulting at entry.
- **Aurora's status** (aura `docs/macho-boot-object.md`): the padded Mach-O path is qualified on
  T8140 and T6040 (J616s). "Any chip other than T8140 and T6040" is listed as not tested.
  J616c is T6041.
- **No record survived:** iBoot breadcrumbs, the macOS logs and DiagnosticReports have nothing
  for the failed boots.

**USB test (2026-11-13 21:37–21:41).** `dev-machine-02` (Omarchy, Linux 7.2.11) was connected by
USB-C, and its `dmesg` is saved in `build/aura-test/aura-usb-test.log`.

- **The cable and port carry data.** The J616c appears as `05ac:1905` "Mac" (Apple's CDC NCM) in
  macOS, at 21:37 and 21:41, and in recoveryOS (startup options), at 21:38:41 and 21:40:38.
- **During the Omarchy attempts (21:39:18 to 21:40:38),** only Type-C power events
  (`ucsi_acpi`) appear, in pairs at 21:39:22/23 and 21:39:32/33. That is one reboot cycle about every
  10 s. aura never shows up as a USB device: no proxy, and no `ttyACM`.
- **With `aura-proxy` on the ESP,** a running aura would wait 15 s before going on. A 10 s cycle
  means it never got as far as reading the ESP.

**Test 2 plan: an unpadded Mach-O.** `build/aura-test/aura-unpadded-test.macho` (sha256 `1140f3a6…`)
is the same aura b13 object, filled for ESP `272043e7…` and `m1n1/boot-ctxr.bin`, but not padded.
`kmutil inspect` reports `kcbz 0` and `kcrz 1769472`. It gets enrolled by hand in 1TR with
`--compress` (`enroll-test.sh`).

- If aura shows its "no usable window" refusal and comes up on USB, Mach-O entry works on T6041 and
  the padding is the problem.
- If it still loops silently, the Mach-O object fails on T6041 altogether.

**Test 2 result (2026-11-13 22:57): the unpadded Mach-O boots.** It was enrolled in 1TR by hand
(`go.sh`: `kmutil configure-boot -c aura-unpadded-test.macho -v <stub> --compress`).

- **22:57:43:** `dev-machine-02` sees `1209:316d` "aura uartproxy 1.0.0b13-gf0f18" (Aurora
  Silicon) on ttyACM0/1. It disconnects 15 s later, which is the `aura-proxy` wait.
- **Then:** aura Stage 1 loads `m1n1/boot-ctxr.bin` from the ESP. Stage 2 starts U-Boot
  `2026.07-g250385f8c8aa`, which stops at its `=>` prompt with no other output on the panel.
- **Conclusions:**
  - On T6041 the same aura object boots when unpadded and does not when padded to the 128 MiB
    window. The silent loop with the padded object happens in iBoot or at aura's entry; it is
    not caused by our ESP, Stage 2 or U-Boot.
  - The chain from Stage 2 to U-Boot works on J616c.
- **Still open:** why U-Boot doesn't autoboot. Without the window, Linux would also run on the
  boot CPU only.
- **At the U-Boot `=>` prompt** the built-in keyboard does nothing. On M2 and later laptops it is
  not a USB or SPI device, and U-Boot apparently has no driver for it on T6041. No autoboot
  output was shown.
- **Where Aurora stands** (aura `94d8e6e`; aurora-installer `1b6c895`, 2026-11-13):
  - The b11 and b12 release qualifications boot padded Stage 1 to gdm on J616s and J700, never
    on J616c.
  - The 1.0.0b10 notes say no M4 Mac had booted from a padded Stage 1 at that time.
  - aurora-installer pads T6041 the same way (128 MiB window, `--compress`). It warns that J616c
    is experimental: "Aurora has run on one, but not from this installer … Aurora may not start".
  - So the padded silent loop on J616c is new information for Aurora.
- **Tools on `dev-machine-02`:** aura's proxyclient is in `~/aura-tools` (venv with pyserial and
  construct; `USE_CLANG=1` for the copy stub). It can drive the 15 s `aura-proxy` window, but
  needs `sudo` or the `uucp` group for `/dev/ttyACM*`.

## 9. Online check after the U-Boot stop (2026-11-13, 23:15)

- u-boot#42 (T6041 "Unsupported SoC" panic) is already in our U-Boot: `strings` on aurora11 shows `apple,t6041`. That fits U-Boot reaching `=>` instead of hanging at the logo.
- aura#1 (J616C DAPF SError + NVMe split-BAR, merged Oct 24) predates b13.
- The only reported J616C Linux boot (aura#1) used a separately built aura with `ESP_STAGE2=1`. It doesn't say whether Stage 1 was padded. aurora-installer#97 says the installer has never installed on a J616C.
- aura#114 (J616s padded, works): it needs kernel linux#1184 (boot CPU stays at EL2). A Mach-O enrolment silently re-enables Kernel CTRR. Before going back to a raw Stage 1, run `bputil -nc` again, or only one CPU comes up.
- u-boot#42 notes that on T6041, U-Boot skips the MTP keyboard handoff and leaves the keyboard to Linux. That explains the dead built-in keyboard at `=>`.
- No public report of a padded Stage 1 boot loop on T6041.
- The session transcript and this file were copied to dev-machine-02 (`~/.claude/projects/-home-clempe/`, `~/aurora-m4/`).

### 9.1 Next: capture the boot log over USB
- dev-machine-02 `~/aura-tools/capture.sh` waits for aura's proxy and sends `boot-ctxr.bin` itself; it's `boot-ctxr-j616c.bin` from the J616c payload. It records 90 s of console output to `~/aura-tools/capture-HHMM.log`.
- Nothing changes on the Mac's disk. The enrolled unpadded test object stays as it is.

### 9.2 Capture result (23:27) and the SSD controller handoff
- `capture-output.log` (dev-machine-02): aura b13 Stage 1 runs at EL2 on J616c (T6041). It initializes NVMe, reads `m1n1/boot-ctxr.bin` (4,518,605 B) and logs `nvme: ANS powered off, 9 SART entries kept`. It also logs `cpufreq: Chip 0x6041 is unsupported`. Stage 2 then reports "Valid payload found" (U-Boot), and USB drops as it hands over.
- aura's `chainload_load()` always ends with `nvme_shutdown()`, and Stage 2 has the string "FDT: ANS will be off; %d SART entries passed on". So U-Boot receives the SSD controller (ANS) powered off.
- U-Boot aurora11 (`250385f8`) has only the adopt path: "ANS is not running …: post-M4 ANS can only be adopted from the boot loader". Starting ANS from off is u-boot#38/#48, still drafts and not in aurora11.
- Likely result: no NVMe in U-Boot → `bootflow scan` finds nothing → `=>`. This is not yet confirmed: a photo of the full U-Boot screen should show the NVMe probe error.
- The USB keyboard at `=>` fits too: the T6041 ports are USB 2 only without aura#147 (ATC tunables, merged Nov 11, after b13), and u-boot#42 leaves the built-in keyboard to Linux on T6041.

### 9.3 Test: U-Boot with u-boot#48 (start ANS from off), sent over the cable
- Source: aurora-silicon/u-boot `pull/48/head` = `cfebc31da5`. It includes #38's series and is based on aurora-wip, which contains aurora11 `250385f8` and the T6041 fix #42.
- Built in the Lima VM with `apple_m1_defconfig` (stock, no changes). `u-boot-nodtb.bin` is 767,640 B, sha256 `7a24e1b4…998c`.
- `build/uboot-pr48/boot-ctxr-pr48.bin` is the first 4,164,055 B of the payload's `boot-ctxr-j616c.bin` (aura Stage 2 + J616c DTB) followed by `gzip -9 -n` of the new U-Boot. Size 4,531,811 B, sha256 `187985d0…3f44`.
- Run on dev-machine-02: `~/aura-tools/capture.sh ~/aura-tools/boot-ctxr-pr48.bin`. Nothing on the Mac's disk changes.

### 9.4 Move to dev-machine-01 (2026-11-14)
- dev-machine-02 went down. The tools now live on dev-machine-01 `~/aura-tools`: aura clone at `94d8e6e`, a venv with pyserial and construct, both Stage 2 files and `capture.sh` (which takes the file as an argument). The steps are in `~/aura-tools/UBOOT-TEST.txt`.
- The session is resumed on dev-machine-01. The build files stay on the Mac and are reached with `ssh allanclempe@allans-macbook-pro` once Remote Login is on.

### 9.5 PR #48 run (2026-11-14 07:02, dev-machine-01)
- aura b13 Stage 1 behaved as before: NVMe up, `boot-ctxr.bin` read from the ESP, `ANS powered off, 9 SART entries kept`, then the 15 s `aura-proxy` wait. The host attached at 8.72 s (boot watchdog off).
- `chainload.py` sent `boot-ctxr-pr48.bin` (kernel image 0x452667 bytes, so the PR #48 build) and vectored at 9.1 s. `capture-0659.log` holds only `[9.708154] Valid payload found`, then USB dropped (07:02:44), as in the first capture.
- After that, the Mac rebooted several times and ended up in macOS. dev-machine-01's kernel log shows **no** USB device from the Mac between 07:02:44 and 07:04:15: no aura proxy, no `05ac:1905`. So the extra reboots never reached aura's USB setup, which takes about 7 s in Stage 1. Still to note: what the screen showed after the handover, and how fast the reboots came.

### 9.6 Kernel source, checked on the Mac (2026-11-14)
- The image's kernel is Aurora Silicon's, not omacom's. `tools/derive-j616c-image` sets `AURORA_SERVER='https://aurorasilicon.org/alarm-aurora/testing/$arch'` and installs `aurora/linux-aurora`. The package in `build/alarm-pkgs/` is `linux-aurora-7.3.0.aurora1-36`.
- omacom/linux-aurora (the kernel Marcelo calls stable) has no T604x device trees on `integration/aurora` (`bed544bd`, unchanged since 2026-11-10) or on `aurora-wip`. aurora-silicon/linux `integration/aurora` (`5d112b1d`) has `t6041-j616c.dts` and the rest of the T604x set.
- No kernel has run on this Mac yet: every failure so far happened in iBoot, aura or U-Boot. Changing the kernel can't explain them.

### 9.7 Cause of the U-Boot `=>` stop: aura b13 Stage 2 (2026-11-14)
- aura `aaec599f` (2026-11-13, after b13): "payload: start a post-M4 ANS an earlier stage powered off before any payload". In an ESP Stage 2 that boots its embedded U-Boot, b13 never runs `nvme_init()`. It passes the SART entries and leaves ANS off, and U-Boot aurora11 can only adopt a running ANS (`Failed to probe 'nvme@…': err=-19`). This matches the `=>` stop. Neither b13 (`f0f180af`) nor the packaged `1.0.0b13.1` (`5dcf62d0`) contains the fix.
- Built Stage 2 on the Mac from aura `94d8e6e`, which is b13 plus 11 commits including `aaec599f`, with the PKGBUILD's flags `RELEASE=1 CHAINLOADING=1 ESP_STAGE2=1 USE_CLANG=1 BUILTIN_LOGO=aurora`. Source and log: `build/aura-stage2-94d8e6e/`, `build/stage2-94d8e6e-build.log`. `aura.bin` is 4,063,232 B, sha256 `46fd25ed…d068`.
- `boot-ctxr-ansfix.bin` = new Stage 2 + the payload's own J616c DTB and gzipped U-Boot aurora11, byte for byte. 4,518,605 B, sha256 `a0f493b4…f552`. Copies are in dev-machine-01 `~/aura-tools/` and the Mac's `build/aura-stage2-94d8e6e/`. It is sent over USB with `capture.sh`; nothing is written to the Mac.

### 9.8 ANS-fix run over USB (2026-11-14 13:17): reboot, and why the USB test can't show the fix
- `capture-1317.log`: Stage 1 as before; `chainload.py` sent `boot-ctxr-ansfix.bin` (0x44f2d1 bytes); Stage 2 printed `[9.553] Valid payload found`, then USB dropped. The owner saw a logo briefly, then a reboot back to macOS, the same as the PR #48 run.
- The USB path doesn't reproduce the real hand-off. With `aura-proxy` on the ESP, Stage 1 powers ANS off before waiting for the host (`chainload.c`). Only Stage 1's own ESP load adds `nvme.sart=` to Stage 2's config (`chainload.c:382`). `chainload.py` passes only iBoot's boot args. So both USB runs gave Stage 2 ANS off with no SART entries. The `aaec599f` restart only happens when `nvme.sart=` arrived (`nvme_post_m4_passed_off()`), and `nvme_init()` refuses "ANS is off and no earlier stage passed its SART entries".
- Still unexplained: why the USB runs reboot instead of stopping at `=>`. Not recorded: whether the 2026-11-13 23:27 USB run with the original file rebooted too.
- Next: the faithful test is the ESP path. Replace `m1n1/boot-ctxr.bin` on the Omarchy ESP (disk0s4, `272043E7…`) with `boot-ctxr-ansfix.bin`, keeping the original as a backup. That needs the owner's approval because it writes to the Mac's disk.

### 9.9 New Stage 2 written to the Omarchy ESP (2026-11-14, approved by the owner)
- macOS wouldn't mount disk0s4 ("supported but damaged"), even read-only and after restarting `com.apple.fskit.msdos` and `fskitd`. A fresh `newfs_msdos` FAT32 image wouldn't mount either, so the problem is FSKit on this Mac, not the ESP. `fsck_msdos -n /dev/rdisk0s4` is clean (exit 0, 163 files). The boot sector is a macOS `newfs_msdos` FAT32 with 4096-byte sectors, labelled `EFI - OMARC`.
- `tools/esp-overwrite-same-size.py` overwrites a same-size file's data clusters in place without mounting. It checks the label, the long-name lookup, the cluster chain in both FATs and the old and new sha256, then re-reads the file to verify. It was tested first on a full read-only copy of the ESP (`build/esp-test/esp-disk0s4-before.img`): only clusters 8–913 changed, and `fsck_msdos` gave the same result as on the original.
- Real run: `m1n1/boot-ctxr.bin` (first cluster 8, 4,518,605 B) went from `b6daef1f…` to `a0f493b4…`, written and verified. Backups: `build/esp-test/boot-ctxr.bin.b13` and the full ESP image. To undo, run the same command with the files and hashes swapped.

### 9.10 Result: boots past U-Boot (2026-11-14 13:44)
- Normal boot with the new Stage 2 on the ESP and no host program: aura appeared on USB at 13:44:47, waited its 15 s and handed over at 13:45:02. After that, the Mac didn't reboot or appear on USB again through 13:52. The owner reports that it booted through; how far (Limine, login, desktop) is still to be recorded.
- Team write-up: `j616c-boot-fix.html` (published as a claude.ai artifact).

### 9.11 Owner setup fails: wrong ESP mounted, Aurora key not trusted (2026-11-14)
- Linux 7.3.0 reached Omarchy's owner setup ("Press Return to Start Setup"). The built-in keyboard works. The root is LUKS2 (nvme0n1p6), unlocked at first boot with the staged key, so no password was asked.
- First attempt: a blank screen with an echoing cursor for 10+ minutes. Second attempt: "Setup hit an error". From the root shell, the log shows two problems:
  1. **Aurora's key is not in the keyring.** `pacman: aurora: key "A33623FB30665BEFAA0FFB6DE35EC749219B20F7" is unknown ... Import PGP key? [Y/n]`. omarchy-mac-boot's first boot builds the keyring from `archlinuxarm asahi-alarm omarchy` only, so the `[aurora]` repo our derivation adds has no trusted key. The Y/n prompt goes to the log while pacman waits on tty1, which is the likely cause of the first silent hang. This is a derivation bug.
  2. **The wrong ESP is mounted.** `omarchy-mac-esp: the system ESP (PARTUUID=272043e7-…) is not mounted at /boot/efi or /boot`. fstab mounts `/boot/efi` by `UUID=4F4D-5001`, a FAT serial every Omarchy ESP shares. The first attempt's leftover ESP (nvme0n1p8, `406a3e32-…`) has it too, and Linux mounted that one. First boot's deferred Limine step therefore wrote to p8, not to the ESP the Mac boots from (p4).
- Proposed fix in the root shell: mount `/boot/efi` by the PARTUUID the device tree names, then `pacman-key --populate aurora`, then rerun `omarchy-provision-owner`. Afterwards check that `m1n1/boot-ctxr.bin` is still `a0f493b4…`. Later: remove the first attempt's partitions (disk0s7–s10) from macOS, and report the shared FAT serial upstream.

### 9.12 Owner setup completes; all 14 CPU cores online (2026-11-14 14:37)
- In the root shell: mounted nvme0n1p4 at `/boot/efi`, populated the Aurora keyring (`pacman-key --populate aurora`), and reran `omarchy-provision-owner`. Setup ran to 100%: initramfs, UKI and `/boot/efi/limine.conf` were rebuilt on p4, and the log ends `oem-setup: first-boot setup complete` (14:37:09). Warnings only: possibly missing firmware for `aop_als` and `mt7932_fullmac`.
- Checked after setup: `/boot/efi` = `/dev/nvme0n1p4`, and `m1n1/boot-ctxr.bin` is still `a0f493b4…f552`, so setup didn't touch Stage 2. fstab still read `UUID=4F4D-5001` (the first sed didn't apply), so it was re-edited with the literal `PARTUUID=272043e7-ec24-4890-9346-545cfbb8329b`.
- **`nproc` = 14 and `/sys/devices/system/cpu/online` = `0-13`** with the unpadded Mach-O Stage 1. Every M4 Max core is online, contrary to the expectation (aura docs) that an OS outside the CTXR_D window gets the boot CPU only. Worth reporting to Aurora with the boot details; the padded object's silent loop may matter less than thought for J616c.

### 9.13 Omarchy desktop on the M4 Max (2026-11-14 ~15:00)
- After owner setup, SDDM's greeter died 2 s after start (black screen). Journal: `MESA-EGL: egl: failed to create dri2 screen`, then `ZINK: vkEnumeratePhysicalDevices failed (VK_ERROR_INITIALIZATION_FAILED)`. Hyprland (the greeter's compositor) aborted with signal 6, and `sddm-greeter-qt6` aborted with "Could not load the Qt platform plugin wayland".
- The kernel side was fine: `card0` = `aurora` GPU driver (`[drm] Initialized aurora 1.0.0 for 28a600000.gpu`; GPU firmware "Apple GFX 25G83 for T6041, 32-core J616C"), `card1` = `apple-drm` (DCP), plus `renderD128`.
- Cause: the edge image's Mesa (`mesa-aurora 26.3.0_devel.20261107`, from Omarchy's repo, built for its 7.2.11 kernel) can't drive the GPU under Aurora's 7.3 kernel. Wi-Fi works (`wlan0` with the BCM4388 firmware collected from macOS). After connecting, `pacman -Sy mesa-aurora vulkan-aurora` from `[aurora]` installed `26.3.0_devel.202611130318.8f013bf96bd-1`. After `systemctl restart sddm`, the greeter and the Hyprland desktop work.
- Confirmed in a desktop terminal: `linux-aurora 7.3.0.aurora1-36`, `uname -r` 7.3.0-1-36-ARCH, `nproc` 14. GPU vs software rendering not yet checked (`eglinfo` not installed).
- fstab still showed `UUID=4F4D-5001` at this point; the owner was asked to apply the PARTUUID edit again and check it.
- **Derivation bugs to fix in `tools/derive-j616c-image`:** (1) put `aurora` in the first-boot keyring, or don't leave `[aurora]` enabled; (2) install Aurora's `mesa-aurora` and `vulkan-aurora` with the kernel; (3) take Stage 2 from aura with `aaec599f`. **Installer bug to report:** every ESP gets FAT serial `4F4D-5001` and fstab mounts it by that, so leftover partitions from an earlier attempt take over `/boot/efi`.

### 9.14 First `omarchy update` on the M4 Max (2026-11-14 15:28)
- `pacman -Syu` completed. Among other packages it upgraded `aura` 1.0.0b13 → 1.0.0b13.1. The kernel (`linux-aurora 7.3.0.aurora1-36`) and Aurora's Nov 13 `mesa-aurora`/`vulkan-aurora` were unchanged. The update's last step, "Verify the Apple Silicon boot files", failed with `/usr/bin/update-m1n1 does not build m1n1/boot.bin the way this check rebuilds it`. That is expected on this image: `update-m1n1` is Aurora's (asahi-scripts 20261023-9, bootchain.py), and on this Mac it writes `m1n1/boot-ctxr.bin`, not `boot.bin`. The fix the check suggests (`mkinitcpio -P && update-m1n1 && omarchy-mac-boot-update`) was **not** run.
- Aurora's `95-m1n1-install.hook` armed a one-shot Stage 2 trial on p4: `m1n1/boot-ctxr.bin.next` (sha256 `f24b7091…3325`), with the marker `/aura-try` = `armed`. The live `boot-ctxr.bin` was kept. aura b13.1 is source commit `5dcf62d0` (release/1.0.0b13.1), which does **not** contain the ANS fix `aaec599f` or `94d8e6e`. So the trial would stop at U-Boot `=>`, and only a hard power-off would fall back to the live Stage 2. The plan is to disarm it before rebooting (rename `/boot/efi/aura-try`). The attempt record in `/var/lib/aurora-stage2/attempts/` stops the hook from re-arming the same candidate.
- **Correction to 9.11–9.13:** the ESP FAT serial is `4F4D-5801`, not `4F4D-5001`, and p4's PARTUUID is `272043e7-ec24-4890-93d6-545cfbb8329b` (`…93d6…`, not `…9346…`). Both p4 and p8 still have `4F4D-5801`. fstab was never changed: it still mounts `/boot/efi` by `UUID=4F4D-5801`. The earlier sed matched nothing, which was lucky, because the mistyped PARTUUID would have stopped `/boot/efi` from mounting at all.
- Access: the Mac's Linux is reachable as `clempe@dev-machine-macos` over Tailscale (no passwordless sudo, and the ESP is root-only with `umask=0077`).
- Applied by the owner before rebooting (2026-11-14): `/boot/efi/aura-try` renamed to `aura-try.disarmed` (checked), live `m1n1/boot-ctxr.bin` still `a0f493b4…f552` (checked), and fstab now mounts `/boot/efi` by `PARTUUID=272043e7-ec24-4890-93d6-545cfbb8329b` (it resolves to nvme0n1p4; `findmnt --verify` gives 0 errors).

### 9.15 Derivation fixes, and protecting the running Mac (2026-11-14)
- **Risk on the installed Mac:** Aurora's repo now has `aura 1.0.0b13.1-1`, which lacks `aaec599f`. asahi-scripts' `95-m1n1-install.hook` runs `update-m1n1` after any change to `usr/lib/modules/*/dtbs/*` or `usr/lib/asahi-boot/*`, so every kernel, U-Boot or aura update. That rebuilds `boot-ctxr.bin` from `/usr/lib/asahi-boot/m1n1.bin` (still b13 on the Mac), which would put back the U-Boot `=>` stop. (Superseded on the Mac by 9.14: aura is now b13.1 there, and the guards at the end of this section disable that rebuild.) `update-m1n1` sources `/etc/default/update-m1n1` and honours `M1N1=`, and omarchy-mac-boot marks every file under `etc/` as a backup file, so a local `M1N1=` line survives upgrades.
- **`tools/derive-j616c-image` updated** (previous version kept as `derive-j616c-image.pre-20261114`):
  1. A new `STAGE2` argument takes the aura `94d8e6e4` Stage 2, pinned by sha256 `46fd25ed…d068`. It is installed at `/usr/local/lib/aura/m1n1-94d8e6e4.bin` and named by `M1N1=` in `/etc/default/update-m1n1`. The script checks that `boot.bin` and `boot-ctxr-j616c.bin` both start with it.
  2. Installs `aurora/mesa-aurora` and `aurora/vulkan-aurora` (plus the `-fex-guest` and lavapipe variants when present), checks they are Aurora's builds, and records them in `versions.txt`.
  3. Adds `/etc/systemd/system/omarchy-provision-owner.service.d/30-aurora-keyring.conf` (`ExecStartPre=/usr/bin/pacman-key --populate aurora`). Owner setup already runs `After=omarchy-mac-first-boot.service`, so the keyring exists by then.
- Not yet rebuilt. The ESP-serial / fstab problem is the installer's and isn't addressed by the derivation.
- Guards for safe `omarchy update` (applied by the owner and checked over SSH, 2026-11-14 ~17:00): `/etc/omarchy-mac-boot/owner-boot-chain` (Omarchy's update-verify then only warns when the boot check fails; the check always fails on this image because `update-m1n1` is Aurora's), `M1N1_UPDATE_DISABLED=1` in `/etc/default/update-m1n1` (Aurora's hook no longer rebuilds Stage 2 or arms trials from the packaged aura b13.1, which lacks the ANS fix), and `IgnorePkg = m1n1-aurora linux-aurora mesa-aurora vulkan-aurora` (holds the kernel and its Mesa in step with the device trees inside the frozen Stage 2). Undo all three once an aura release contains `aaec599f`, or once the hook is pointed at a fixed Stage 2 payload.

### 9.16 Speakers: speakersafetyd has no J616 profile (OMS-1, 2026-11-15)
- Post-install report (https://omarchy-m-testing.org/reports/KkjcZekcyQ9BDAs9oYr7HoTn, omarchy-m-test 0.1.15): `speakersafetyd.service` failed, `speakerguardd` inactive, no speaker DSP sink, amps locked; the default sink is "Raw Speaker Device (do not use)". Installed: `speakersafetyd 2.0.1-1.2`, `aurora-audio 4.1.aurora3-3`, `alsa-ucm-conf-aurora 10.aurora3-1`.
- Likely cause, from source and packages, not yet confirmed on the Mac: speakersafetyd's `get_machine()` takes the first device-tree compatible and trims trailing letters (`trim_end_matches(is_ascii_alphabetic)`), so on a J616c it loads `apple/j616.conf` and opens `hw:AppleJ616`. Aurora's own build, `speakersafetyd 2.0.1-1.2` ("Aurora build"), ships configs up to j615 and none for j616, so it panics on "Failed to read config file", and the unit (`Restart=on-failure`, 10 starts per 60 s) gives up.
- Open: speakersafetyd's own udev rule has no `AppleJ616` line, so something else started the unit. Most likely the unit is enabled (`WantedBy=multi-user.target`); the confirm step below checks.
- Hypothesis for the rest of the report's audio gaps: with speakersafetyd down the amps stay locked, and the audio policy keeps the speaker DSP sink hidden. If the sink is still missing once speakersafetyd runs, look next at `aurora-audio` (J616 speaker graph) and `alsa-ucm-conf-aurora` (J616 UCM).
- Aurora's `[aurora]` repo has `speakersafetyd-aurora-profiles 1-2`: `apple/j616.conf` (J616s and J616c: speakersafetyd's j316.conf model values with the J616 V/I sense layout, six `[Speaker/...]` sections), a udev rule that starts the daemon for card `AppleJ616`, and a drop-in that keeps warm-restart state across daemon restarts.
- `tools/derive-j616c-image` installs it, then fails unless `apple/j616.conf` has speaker sections and the `AppleJ616` udev rule is live (not commented out). Checked with `bash -n` and against the real package files; the derivation hasn't been run since (as in 9.15).
- To confirm and fix on the installed Mac, read-only first, in one block:

  ```
  systemctl is-enabled speakersafetyd; pacman -Q speakersafetyd
  journalctl -b -u speakersafetyd --no-pager | grep -E 'Config file|Failed to read'
  ```

  Expected: `enabled`, `speakersafetyd 2.0.1-1.2`, then `Config file: "/usr/share/speakersafetyd/apple/j616.conf"` and `Failed to read config file`. If the log shows anything else, stop there. Otherwise `sudo pacman -S aurora/speakersafetyd-aurora-profiles` and reboot. Then `systemctl is-active speakersafetyd` should print `active`, and `wpctl status` should list a speaker sink other than the raw device. Play sound at low volume first, then re-run the `omarchy-m-test` checks `audio.speaker-dsp`, `audio.speaker-protection`, `audio.speaker-amps-unlocked` and `audio.speaker-tone`.
- **Confirmed and fixed on the Mac (2026-11-15).** This boot's journal (13:47) showed exactly the predicted failure: `Machine: apple,j616c`, `Config file: "/usr/share/speakersafetyd/apple/j616.conf"`, `Device: hw:AppleJ616`, then a panic because the file was missing. The unit was `enabled`. After `pacman -S aurora/speakersafetyd-aurora-profiles` (13:56), its udev rule started the daemon, which loaded all six J616 speakers and has run since with no restarts. `Speaker Volume Unlock` reads 1.
- **Second cause: no J616 DSP graph.** With speakersafetyd running there was still no speaker or mic DSP. The edge image installs Omarchy's `aurora-audio 4.1.aurora3-3` (from `omarchy-candidates`), which has graphs for j274 to j415 and j700 but none for J616. Aurora's `aurora-audio 4.1.aurora2-16` adds `asahi-audio/j614` and `j616` (`graph.json`, `mic.json`) and depends on `alsa-utils-aurora`. Its pkgrel sorts below Omarchy's, so `pacman -S aurora/aurora-audio` reports a downgrade; `[aurora]` is first in pacman.conf, so updates keep it. Omarchy's `alsa-ucm-conf-aurora 10.aurora3-1` already has the J616 UCM and stays.
- After installing Aurora's `aurora-audio` and rebooting, WirePlumber builds `audio_effect.j616-convolver` ("MacBook Speakers", priority 850), linked to all six channels of the hidden `RawSpeakers` node, and `effect_output.j616-mic` ("MacBook Microphone (Mono)") from `RawMics`, feeding Omarchy's `omarchy_asahi_mic`. The default sink didn't resolve at first: WirePlumber still had `default.configured.audio.sink=alsa_output.platform-sound.RawSpeakers` saved from before the fix, and that node is now hidden behind the filter. `wpctl set-default` on the convolver fixed it. Only this Mac is affected: a fresh install has no saved default, and the filter wins on priority.
- `speaker-test -D pipewire -c 2 -t wav` at 20 % and 50 %: the owner heard "Front Left" and "Front Right" on the right sides, cleanly. speakersafetyd logged no gain reduction. Still to run: the `omarchy-m-test` audio checks, which need consent at the Mac.
- `tools/derive-j616c-image` now also installs `aurora/aurora-audio`, and fails unless `asahi-audio/j616/graph.json` and `mic.json` are present. The mic DSP likely also bears on OMS-9 (the weak-mic reading predates this fix).
- **omarchy-m-test audio checks (2026-11-15).** First run, audio sections only, `--dry-run`: the four speaker checks and `system.failed-units` passed. Two were still gaps: `audio.microphone-signal` captured exact zeros (`peak 0, rms 0.0`) from `effect_output.j616-mic`, and `audio.headphone-detection` didn't switch to the jack.
- Both came from WirePlumber's saved state on this Mac, not the build. The raw mic route was saved as muted (`alsa_card.platform-audio.7.auto:input:[In] Mic` with `"mute":true` in `~/.local/state/wireplumber/default-routes`). It had been muted before this fix too, and with `hide-parent` nothing on the desktop can unmute it. The hand-set default sink (`wpctl set-default`) kept the speakers default even with headphones plugged in: Aurora's config gives the jack priority 1100 over the speakers' 850, "but a default chosen by hand still wins". With WirePlumber stopped, the route was unmuted and the `default.configured.audio.sink*` lines removed (backups `*.bak`). What muted the mic route in the first place is unknown; the clean reinstall (OMS-14) will show whether it happens on a fresh install.
- Second run: **all nine audio checks pass**. Default sink "MacBook Speakers"; mic `omarchy_asahi_mic` peak 202, rms 30.3; the tone was heard; plugging in headphones switched the output to `alsa_output.platform-sound-jack.HiFi__Headphones__sink`.

### 9.17 Installer: enrol the J616c Stage 1 unpadded (OMS-11, 2026-11-15)
- The installer's Recovery step padded aura's Mach-O boot object to the 128 MiB execute window (`macho-ctxr`). On the J616c that object loops silently ("Attempt 2" and the USB test, 2026-11-13). The same object unpadded boots the confined Stage 2 and Linux runs all 14 cores (9.12). That was measured with Stage 1 from aura 1.0.0b13 and Stage 2 from `94d8e6e4`. aura's `docs/macho-boot-object.md` says a current Stage 2 "refuses to start an OS under an unpadded Stage 1 on a confined machine". The working hypothesis is that it boots here because Stage 2 hands over to its embedded U-Boot rather than starting Linux itself; 9.12 found the 14 cores unexpected and didn't explain them. This is a deliberate deviation, to report to Aurora with the evidence. If a later aura Stage 2 refuses the U-Boot handover too, this needs revisiting.
- `patches/j616c-installer.patch` adds a `macho-unpadded` boot mode. Recovery stages the same filled object and `m1n1/boot-ctxr.bin`, enrols with `--compress`, and still checks the object's config block and `kmutil inspect` (`kcbz 0`, `kcrz` = load address to the end of `__TEXT_EXEC`; the hand-enrolled object read `kcrz 1769472`). The engine picks it for `j616cap`, the only board that enrols a Mach-O object, so nothing stages `macho-ctxr` today; it stays for chips whose padded object starts. The unpadded path also checks the object is aura's (entry point and `AURALOAD` header), as padding did. `tools/derive-j616c-image` now requires a Recovery app containing the literal `macho-unpadded/aura-boot.macho`.
- Checked on dev-machine-01: the engine's Recovery and asahi tests pass (35 and 162), and `test/all` passes except one script test that needs macOS's `shasum`. The engine lock's overlay digests and name were refreshed (`engine_pin.py name --write`: `v0.9.2-omarchy.20261115.f6112d89ebf1`); that engine archive is built on the Mac with the image rebuild (OMS-14). On the Mac (macOS 26.7.3, Swift 6.4.2, 2026-11-15), after the review fixes: `Recovery/test-all.sh` passes all 20 checks, and `swift test` runs 638 tests with 0 failures (1 skipped, as before). The engine `v0.9.2-omarchy.20261115.f6112d89ebf1` was built twice with `prepare-engine.py`'s own steps, byte-identical (17,911,927 bytes, sha256 `fd144c95…0978`), and pinned. The unmodified `prepare-engine.py` then reproduced it against that pin (two more identical repacks, `archive_modes=passed`). The archive is in the Mac's `build/engine/`. `test/all` on the Mac passes in full (77, 449, 303 and 36 tests) when `python3` is 3.12. With macOS's own Python 3.9 the engine tests fail on 3.10-only syntax, an environment issue, not this change.
- Other posts checked for clues: the J604 (base M4, T8132) bring-up also enrols Stage 1 by hand and uses `m1n1/boot-ctxr.bin` with Aurora's Stage 2 trials, and has nothing on padding. The M4 Max GPU post's `aurora-silicon/mesa#85` and `linux#525` ("T6041/J616c GPU, protected audio and HEVC") were merged on 2026-11-05 and are in the kernel and Mesa this Mac runs. Its open gaps include GPU "firmware reboots on concurrent calls", one to watch in the soak test, and #525's HEVC is a lead for OMS-4.

### 9.18 Mount /boot/efi from the ESP the Mac boots (OMS-12, 2026-11-15)
- Every Omarchy image carries fixed identifiers: `image-builder/bin/build-mac-image` sets `ROOT_UUID`, `BOOT_UUID` and `ESP_UUID=4F4D-5801`, `Engine/installer_data.json` formats the ESP with `volume_id 0x4f4d5801`, and `mac-image-check` requires the fstab line `UUID=4F4D-5801 /boot/efi vfat umask=0077 0 2` exactly. So the derivation can't change fstab, and any second Omarchy ESP has the same serial (9.11).
- Fix: `tools/image/omarchy-esp-generator`, a systemd generator the derivation installs at `/usr/local/lib/systemd/system-generators/`. At every boot (and every `daemon-reload`) it reads the PARTUUID aura names in `/proc/device-tree/chosen/asahi,efi-system-partition` and writes `boot-efi.mount` for `/dev/disk/by-partuuid/<it>`, with fstab's options and its fsck, into the early generator directory. That takes precedence over the unit systemd-fstab-generator makes from fstab. Without the property, or with anything but a canonical UUID, it writes nothing and fstab applies. The derivation fails if the fstab line it replaces is gone.
- What changes: if the device tree names a PARTUUID with no matching partition, boot now waits for that device and drops to emergency mode, as fstab's own line would for a missing ESP, rather than mounting some other `4F4D-5801` volume. Only systemd's mount unit changes: a plain `mount /boot/efi` outside systemd still reads fstab. The generator logs one line for each outcome (mounting PARTUUID X; no ESP named; malformed) to the kernel log, `journalctl -k`, as systemd.generator(7) asks of generators, so a bad boot shows which path it took. Like systemd's own unit for the fstab line, the unit sets `SourcePath=` and orders after the device's `blockdev@` target.
- `tools/tests/omarchy-esp-generator-test.sh` covers the property as read on the J616c (lower case, NUL-terminated) and in upper case, and the unit's mount options, fsck dependency and ordering. It checks the unit has the same name, mount point, type and options as the one systemd's own `systemd-fstab-generator` makes from the pinned fstab line, runs `systemd-analyze verify`, and checks refusals (no property, malformed or extra text) and the log line for each outcome. It skips when run as root, where the generator reads the live device tree. It passes on dev-machine-01, and a generator with wrong options or without the fsck ordering fails it. Not yet run: the generator on the Mac's own Linux, and the end-to-end check in OMS-14. Keeping the leftover ESP (disk0s8) during that reinstall would reproduce the original bug.
- Same risk, not covered here: `/boot` (ext4, shared `BOOT_UUID`) on a Mac with a second complete Omarchy install (OMS-15).
- Run on the Mac's own Linux (2026-11-15, as `clempe`, into a scratch directory, nothing installed): the generator read `272043e7-ec24-4890-93d6-545cfbb8329b` from `/proc/device-tree/chosen/asahi,efi-system-partition` and wrote `boot-efi.mount` for `/dev/disk/by-partuuid/272043e7-ec24-4890-93d6-545cfbb8329b` (`nvme0n1p4`, the mounted `/boot/efi`). Its `What=`, `Where=`, `Type=`, `Options=umask=0077` and `systemd-fsck@`/`blockdev@` ordering match field for field the unit `systemd-fstab-generator` makes today from the Mac's hand-edited fstab line (`PARTUUID=272043e7-… /boot/efi vfat umask=0077 0 2`), so with the generator the hand edit is no longer needed. `lsblk` still shows the first attempt's ESP `nvme0n1p8` (PARTUUID `406a9e32-2509-44d1-a557-7433956bef5c`) with the same serial `4F4D-5801`, the case the generator guards against. The test passes on dev-machine-01 after this run as well. What's left is the end-to-end check in OMS-14.

### 9.19 Updates without hand guards: pin + Aurora's trials (OMS-13, 2026-11-15)
- The installed Mac survives `omarchy update` only through hand guards (9.14): Stage 2 rebuilds off, kernel and Mesa held, and the `owner-boot-chain` marker. The owner chose this policy for the image: **pin + trials**. The kernel, Mesa, U-Boot and aura update from `[aurora]`. Every boot-chain change rebuilds Stage 2 from the pinned aura `94d8e6e4` Stage 2 (`M1N1=` in `/etc/default/update-m1n1`, 9.15). Aurora's trial boots each rebuild once: `update-m1n1` writes `m1n1/boot-ctxr.bin.next` and arms `aura-try`; `aurora-stage2-commit.service` commits it once `multi-user.target` is reached; `aurora-stage2-guard.timer` returns a trial that reached Linux but never committed after 12 minutes. A trial that never reaches Linux (stuck at U-Boot, for instance) falls back only after a reset. aura's 178 s boot watchdog is armed when no host is attached and should provide that, but it's unproven here; otherwise it takes a hard power-off.
- Omarchy's update check (`omarchy-mac-boot` `update-verify` → `omarchy-apple-silicon-boot-check --boot-chain`) rebuilds `m1n1/boot.bin` the stock way, so it can never verify Aurora's `boot-ctxr.bin`. As the owner chose, the image ships `/etc/omarchy-mac-boot/owner-boot-chain` naming the chain, the mechanism Omarchy's manual gives for this case: updates finish with a warning instead of refusing. The proper fix in the check is OMS-16.
- `tools/derive-j616c-image` now fails if `/etc/default/update-m1n1` sets `M1N1_UPDATE_DISABLED`, if Aurora's `95-m1n1-install.hook` is missing or overridden in `/etc/pacman.d/hooks` or any other `HookDir`, or if pacman's resolved configuration (`pacman-conf`, Include files and all) ignores anything but `m1n1-aurora` or any group. It enables `aurora-stage2-commit.service` and `aurora-stage2-guard.timer` and checks them with `systemctl is-enabled` (the asahi-scripts install script presets them too). As a defensive guard it removes any Stage 2 trial state before the image is sealed: `aura-try*` at the ESP root, `m1n1/*.next`, `*.next.json` receipts, `*.failed-*` candidates, and `/var/lib/aurora-stage2/attempts/*`. That way a fresh install can't commit a candidate built before the pin. In this build the hook can't arm a trial anyway: the chroot's device tree names no Apple board and no aura Stage 1, so `update-m1n1` refuses during package installs, and the two explicit Stage 2 builds write their targets directly. It writes the marker with a short chain name, `aurora-silicon aura-94d8e6e4`, as its first line. Checked with `bash -n`, and the cleanup on a fake image tree that had every kind of trial file.
- Aurora commits a trial only if `update-m1n1 --commit` passes its sanity check: `/sys/kernel/debug/devices_deferred` readable (debugfs mounted) with no device-tree device still deferred, root on NVMe, and the display controller bound. Otherwise the guard returns the trial at 12 minutes and that candidate is never re-armed, so the first real trial on the Mac should be watched. Risks: `[aurora]` is a testing channel, and a future kernel could want a newer aura Stage 2 than the pin. A bad Stage 2 is caught by the trial, but a bad kernel or Mesa isn't. The guard timer counts from boot, so a slow disk password could roll back a good trial (OMS-17; the J604 bring-up patched this). Remove the pin and the marker once an aura release has `aaec599f` and OMS-16 is done.
- Not yet proven: an `omarchy update` across a kernel or aura update on a Mac running this policy. The installed Mac still has the freeze guards from 9.14.

### 9.20 Aurora package audit (OMS-18, 2026-11-15)
- Compared Aurora's `[aurora]` repo (98 packages) with the installed J616c: 33 installed by name, plus `power-profiles-daemon` and `pipewire-session-manager` satisfied by Omarchy's `omarchy-power-profiles-daemon` and Arch's `wireplumber`. The full result is in `docs/aurora-package-audit.md`.
- Report gaps that Aurora packages probably cover, each handled in its own task: Touch ID / SEP (`aurora-sep`, `fprintd-aurora`, `libfprint-aurora`, `aurora-touchid-rearm`, `aurora-xart`; no fprintd or libfprint installed now; OMS-2), ambient light (`iio-sensor-proxy-aurora`, `aurora-kbd-light`, userspace only; the report classes the sensor as not yet supported by Aurora, so OMS-3 first checks the kernel exposes it), video decode (Aurora's `libva-v4l2-request-avd`, built 2026-11-12 and selected by a system driver alias in Aurora's image, against Omarchy's `libva-v4l2_request-avd` built 2026-10-14; OMS-4), and Wi-Fi first join (`aurora-wifi-firmware`, `networkmanager-aurora`; OMS-5).
- Omarchy has its own for `aurora-firmware` (`omarchy-aurora-firmware`; both ship the same modprobe file), `aurora-boot`/`aurora-firstboot` (Limine and Omarchy's owner setup), `plymouth-theme-aurora` and `mil-hwx-compiler`. With `[aurora]` first, pacman never updates a package from a later repo once `[aurora]` carries its name: `udisks2` is held at Aurora's 2.11.2 while Arch has 2.12.0, and Omarchy's `alsa-ucm-conf-aurora`, Arch's PipeWire and docker, and asahi-alarm's `bankstown` stop getting updates and switch to Aurora's builds when Aurora's versions overtake them. Aurora's `steam`, `gtk2`, `firefox` and `mil-hwx-compiler` would replace Omarchy's or Arch's if installed. Desktop (KDE, GNOME), Neo, preview, development and application packages don't apply here.
- Left out on purpose: `aurora-system-fixes`, `upower-aurora`, `aurora-power-budget`, `aurora-camera-denoise`. No report gap calls for them, and neither team has asked for them in Omarchy: three are Aurora's defaults for its own ALARM or Fedora installs, and Omarchy's edge image includes none. The owner asked where these came from; the answer is Aurora's repo, not the report or the M team.
- Main open dependency: the image runs Aurora's kernel (`linux-aurora 7.3.0.aurora1-36`, aurora-silicon/linux). omacom/linux-aurora, the M team's stable tree, is at `39d5f88` (Linux 7.2.11) with no T604x device trees. Ryan Murray ("Omarchy Borealis at Omacom") wrote on 2026-10-29 that the M4 Max work will go into Omarchy Mac's kernel trees after the M1–M3 and Neo release, so by his account the port is Omarchy's plan; timing and branch are open. The M team decides whether an official M4 Max release ships Aurora's kernel or waits for the port; that and the other two questions the audit raises are open with the M team.

### 9.21 Ambient light sensor: disabled in the kernel build we run (OMS-3, 2026-11-15)
- The keyboard backlight works: `/sys/class/leds/apple::kbd_backlight` (driver `leds_pwm`, 128/255), and the owner confirmed it lights. The J616c has no keyboard-brightness keys (F1/F2 are display brightness). What's missing is following the room light.
- The sensor hardware is found. The AOP (`apple_aop 510c10000.aop`) starts, and its firmware logs "[ALS1] VD6286 -- Found device with ID: 0x1c" and "AOP IS READY". The calibration file is present (`/lib/firmware/apple/aop-als-cal.bin`, 193 bytes, extracted from macOS). So the first-boot mkinitcpio warning about it (9.12) was likely from building the initramfs before extraction; the file carries no timestamp to confirm it.
- But the `aop_als` IIO driver never binds, so there's no `/sys/bus/iio` device. The ALS node (`aop@510600000/als`, `apple,t6041-aop-als`) is disabled in the tree the running kernel sees (`/proc/device-tree/aop@510600000/als/status` reads `disabled`), and so is `las` (lid angle). The kernel package's own `/usr/lib/modules/7.3.0-1-36-ARCH/dtbs/t6041-j616c.dtb` (`pacman -Qo`: `linux-aurora 7.3.0.aurora1-36`) has both disabled too, so the live tree matches what Aurora's kernel ships.
- Aurora's tree enabled it in `5b192f8d` (Jos Dehaes, "t6041-j614c-j616c: enable the AOP light and motion sensors": removes the `&aop_als`/`&aop_las` disables and adds the M4 Pro's accel, gyro, devmotion6 and als-temp nodes). PR #1466 was merged into `integration/aurora` at 2026-11-12 22:18 UTC, about ten hours after our package was built (`pacman -Qi` Build Date: 2026-11-12 22:20:57 +1000, 12:20 UTC). `pacman -Sl aurora` on 2026-11-15 still offers only 7.3.0.aurora1-36.
- So OMS-3 waits for Aurora's next kernel build. Linux gets its device tree from Stage 2 (`m1n1/boot-ctxr.bin`), so even a new kernel package doesn't change it until Stage 2 is rebuilt, and that rebuild must use the pinned aura `94d8e6e4` (`M1N1=`) for the ANS restart. On this Mac the guards block both steps: `IgnorePkg` holds `linux-aurora` back and `M1N1_UPDATE_DISABLED=1` stops the rebuild. They come off with the pin-and-trials policy (9.19, OMS-13, PR #4 pending) or once an aura release has `aaec599f` (Aurora question 1). This Mac has no `M1N1=` pin yet (`/etc/default/update-m1n1` has none, and there's no `/usr/local/lib/aura`), so lifting the guards also means installing the pinned Stage 2 and its `M1N1=` line first. On the reinstall, the image's kernel, and with it the device tree `tools/derive-j616c-image` puts into Stage 2, come from whatever `[aurora]` has when the script runs; the Stage 2 code itself stays the pinned aura `94d8e6e4`. So the image has to be rebuilt after Aurora's build lands (OMS-14), not installed from an older one. The script accepts only a 7.3 kernel (`[[ $kver == 7.3.* ]]`), so a 7.4 build needs that check relaxed. Then: install `iio-sensor-proxy-aurora` and `aurora-kbd-light`, check `monitor-sensor` reads lux and the keyboard light follows the room, and add them to the image build.

### 9.22 Mount /boot from the partition after the ESP (OMS-15, 2026-11-15)
- Same flaw as 9.18, one partition along: every Omarchy Boot partition is ext4 with `BOOT_UUID=4f4d5801-424f-4f54-8000-000000000001`, and fstab mounts `/boot` by it. A leftover Boot partition that an earlier attempt had already written could be mounted instead, along with its initramfs and, on encrypted installs, its `encrypt.state` and staged key. This Mac's leftover Boot partition (`nvme0n1p9`) has no filesystem, so it didn't happen here.
- What ties `/boot` to the booted install is the installer's layout. A complete install is always four partitions next to each other on the disk: APFS stub, ESP, Boot, Root (`omarchy_planner.collect_existing_installs`, which walks the partitions in disk order). Its Replace removes complete installs, but not a partial leftover. Partition numbers needn't follow position: this Mac's first attempt holds slots 7 to 10 and the current install slots 3 to 6. sysfs gives each partition's `PARTUUID` (`/sys/class/block/*/uevent`) and start sector (`start`), so the partition after aura's ESP can be found without probing devices.
- Root is already safe on encrypted installs: the command line's `rd.luks.name=79598f87-…` names this install's own LUKS volume. An unencrypted install would mount root by the fixed btrfs UUID too. That's the initramfs's job, outside this fix.
- Fix: `omarchy-esp-generator` also writes `boot.mount` for the partition on the ESP's disk that starts next after the ESP. It mounts by PARTUUID, with fstab's options (`defaults,noatime`) and fsck. It does this only when that partition's ext4 superblock has ext4's magic and the image's Boot UUID. In every other case it logs why and leaves `/boot` to fstab: no ESP in sysfs, the ESP's PARTUUID on two partitions, no next partition, an unreadable device, or another filesystem. The derivation checks that fstab's `/boot` line is the one it stands in for.
- The tests model the J616c's disk: stub p3, ESP p4, Boot p5, and the first attempt's ESP p8 and p9 after them. On this Mac p9 has no filesystem; the fixture gives it the Boot UUID, to stand for a leftover that does. A second disk carries a Boot-UUID partition 5 that starts just after the ESP's sector. The tests check that p5 is chosen, that a reused low slot loses to the partition that starts next, and that the unit matches `systemd-fstab-generator`'s for the image's `/boot` line, and they cover each refusal. Mutating the generator makes them fail: scanning every disk, picking by the wrong order, taking a partition before the ESP, no UUID check, no magic check, accepting an ambiguous ESP, or other options.
- On the Mac (2026-11-15, scratch output directories):
  - As `clempe`, the generator found `nvme0n1p5` through sysfs but couldn't read its superblock, so it left `/boot` to fstab.
  - As root (typed by Allan), it wrote `boot.mount` for `/dev/disk/by-partuuid/3c464bd8-909c-42fb-ac75-d47f02ff8504`, `Where=/boot`, `Type=ext4`, `Options=defaults,noatime`, matching the live mount (`nvme0n1p5`, udev `ID_FS_UUID=4f4d5801-424f-…0001`). It logged both mounts to the kernel log.
  - That run used the first version, which picked the partition numbered after the ESP's. Review changed it to pick by start sector, so it was repeated with the current generator (sha256 `1059c259…7716`, root, 2026-11-15). The result was the same `boot.mount`: `What=/dev/disk/by-partuuid/3c464bd8-909c-42fb-ac75-d47f02ff8504`, `Where=/boot`, `Type=ext4`, `Options=defaults,noatime`. sysfs start sectors confirm `nvme0n1p5` (1419596152) is the first partition after the ESP `nvme0n1p4` (1418572152). The first attempt's partitions come later (p7 at 1675288952, p8, p9).
  - End to end in OMS-14.

### 9.23 Count the Stage 2 trial guard from unlock (OMS-17, 2026-11-15)
- Aurora's trial units (asahi-scripts 20261023-9, read on the Mac):
  - `aurora-stage2-commit.service` runs `update-m1n1 --commit` `After=local-fs.target multi-user.target`.
  - `aurora-stage2-guard.timer` (`OnBootSec=12min`, `ConditionPathExists=/proc/device-tree/chosen/aurora,trial`) runs `update-m1n1 --guard`. If the trial's marker is still `spent`, the guard calls `systemctl --no-block reboot` back to the configured Stage 2 (`bootchain.py` `guard()`). That candidate's attempt record then keeps it from being armed again: `stage_trial()` prints "Stage 2 trial already attempted for candidate …" and arms nothing for a digest it has a record of.
- `OnBootSec` counts from kernel start. On an encrypted install, the disk password is asked in the initrd, before the root exists. On this boot the initrd stage, password included, took 7.8 s (`systemd-analyze`: "7.848s (initrd)"; the journal's monotonic clock has "Finished Cryptography Setup for root" at 7.81 s). Every second at the prompt adds to that, and `OnBootSec` counts all of it.
- If the owner leaves the prompt for over 12 minutes after an update, the guard timer is already due when the root comes up. A monotonic timer that is already due fires when it starts. The timer starts early, after `sysinit.target` and before `timers.target`, which can be before the commit service, ordered after `multi-user.target`. A good trial is then rolled back and not retried. That leaves the new kernel booting with the previous Stage 2's device tree until the next boot-chain change.
- Fix: a drop-in, `tools/image/aurora-stage2-guard-from-unlock.conf`, which the derivation installs at `/usr/local/lib/systemd/system/aurora-stage2-guard.timer.d/`. It clears `OnBootSec=` and sets `OnActiveSec=12min`. The timer is activated in the booted system, after unlock, so the trial gets its 12 minutes from there. The commit service has run by then, so a committed trial makes the guard a no-op, as before. Unencrypted installs change by seconds. This follows the J604 bring-up's fix ("the trial's guard timer counts from unlock instead of kernel start"), done as a drop-in instead of a patched asahi-scripts. The derivation stops if Aurora's timer no longer triggers on `OnBootSec=12min` alone, so an upstream change gets a fresh look.
- Checked:
  - `systemd-analyze --root=… cat-config` on an image-like tree finds the drop-in from `/usr/local/lib` next to the timer in `/usr/lib`.
  - `tools/tests/aurora-stage2-guard-test.sh` loads a copy of Aurora's timer into a user manager on dev-machine-01. It reads `TimersMonotonic`: `OnBootUSec=12min` without the drop-in, only `OnActiveUSec=12min` with it, `AccuracySec` kept. It fails if the reset line is removed.
  - In review, `tools/derive-j616c-image` gained two checks.
    - It checks every trigger line of Aurora's timer, `OnCalendar=` included, since the empty `OnBootSec=` resets them all.
    - After installing, it reads what systemd will merge (`systemd-analyze cat-config` in the image). That must be exactly `OnBootSec=12min OnBootSec= OnActiveSec=12min`, so an override in `/etc` or another drop-in stops the build.
  - The test also does three things:
    - it starts the throwaway timer, checks it comes due 720 s after starting, and stops it;
    - it runs the same `cat-config` check on an image-like tree;
    - it fails for a drop-in using `OnStartupSec` or missing the reset.
  - Whether aura's 178 s boot watchdog (9.19) would reset the Mac at the password prompt, before 12 minutes could pass:
    - `watchdog0` is the built-in `apple-watchdog` driver (`50836c000.watchdog`, `CONFIG_APPLE_WATCHDOG=y`).
    - The kernel has `CONFIG_WATCHDOG_HANDLE_BOOT_ENABLED=y` and `CONFIG_WATCHDOG_OPEN_TIMEOUT=0`. So a watchdog the driver reports as already running is pinged by the kernel until userspace opens it, with no time limit. Mainline `apple_wdt` reports it when aura left reset enabled; Aurora's 7.3 driver wasn't read.
    - Nothing in userspace opens it here. systemd doesn't (`RuntimeWatchdogUSec=0`), `aurora-system-fixes` (Aurora's reboot watchdog) isn't installed, and no watchdog daemon runs; the only `watchdog` processes are the kernel's `watchdogd` thread and unrelated ones (Hyprland's `--watchdog-fd`, `omarchy-audio-watchdog`).
    - The driver binds before the initrd asks for the password, so the prompt can last past 12 minutes and the case fixed here can happen. Aurora's own `guard()` comment expects this ("even if Linux feeds the hardware watchdog").
    - This build has no watchdog sysfs attributes (`CONFIG_WATCHDOG_SYSFS` not set), so whether aura left it running couldn't be read directly. The direct evidence is uptime: this boot has run for nearly two hours, far past 178 s, with nothing in userspace feeding the watchdog. So either aura left it off, or the kernel feeds it. The kernel feeds it the same way during the initrd's prompt as afterwards, so either way nothing resets the Mac at the prompt.
    - Read 2026-11-15: `/sys/class/watchdog/watchdog0`, `/proc/config.gz`.
  - Not yet run: a real trial with a slow password, which needs the image's update policy on the Mac (OMS-14). Aurora question 3 asks whether Aurora takes this upstream. 9.19's "counts from boot" describes Aurora's timer as shipped; this section changes it for the image.

### 9.24 Omarchy's boot check learns Aurora's Stage 2 (OMS-16, 2026-11-15)
- Why it always fails today: omarchy-mac-boot 20261104-1's `omarchy-apple-silicon-boot-check` greps `/usr/bin/update-m1n1` for the stock build lines (`cat "$M1N1" $DTBS >"${TARGET}.new"` and the rest) and rebuilds `m1n1/boot.bin` itself. Aurora's `update-m1n1` (asahi-scripts 20261023-9; sha256 `f5fab46d6c0abd20875f1f4f375eca9235d2e465944968755e366a049b097dc5`, read on the Mac) is a bash wrapper that sources `/etc/default/update-m1n1`, exits at once on `M1N1_UPDATE_DISABLED` (before `--commit` and `--guard` too), exports `M1N1`, `U_BOOT`, `CONFIG`, `AURORA_DEVICE_TREE_COMPATIBLE` and `AURORA_MONITOR_FREE_MARKER` with their defaults, and runs `python3 /usr/libexec/aurora/bootchain_arch.py` (`--check` first). So the grep fails on every Aurora Mac.
- How `bootchain.py` picks and builds Stage 2 (`Update.target()`, `ctxr_board()`, `plan()`):
  - The target is renamed from `boot.bin` to `boot-ctxr.bin` when `/usr/share/aura/monitor-free` exists and a live compatible matches `apple,t81[3-9a-f]?`, `apple,t8[2-9a-f]??`, `apple,t60[4-9a-f]?` or `apple,t6[1-9a-f]??` (M4 and later). The J616c's `apple,t6041` matches.
  - The image is M1N1 + device trees + `gzip.compress(U-Boot, mtime=0)` + the `m1n1.conf` lines starting `chosen.`, `display=` or `mitigations=`. The trees are the newest kernel's `dtbs/t6*.dtb` and `t81*.dtb` in file-name order; with the ctxr target only those whose compatible names the live board (`apple,j616c`). A ctxr image over 16 MiB is refused.
  - A changed image is staged as a trial where aura supports it: `boot-ctxr.bin.next`, a `.next.json` receipt, `/var/lib/aurora-stage2/attempts/<sha256>`, and `aura-try` = `armed\n<relative>\n` at the ESP root. aura marks it `spent` when it boots the candidate (and sets `/proc/device-tree/chosen/aurora,trial`); `--commit` moves it into place only if the receipt and attempt record match. A `spent` marker on a boot without `aurora,trial` means the trial fell back.
- How the check reproduces it: the package's own test forbids the check running `update-m1n1`, and `bootchain.py --check` runs `plan()` but doesn't output the image. So a small helper, `lib/aurora-stage2.py`, loads `bootchain_arch.py` and calls `ArchUpdate.plan()` and `target()` with the environment the wrapper would export (its defaults, read from the wrapper, filled from `/etc/default/update-m1n1`). It also asks `marker()` to parse a copy of `aura-try` and `attempt()` for the record of a candidate, legacy kernel-named records included. It runs as root, as `update-m1n1` does, and never calls apply, commit or guard. Nothing is re-implemented, but it depends on `ArchUpdate`'s Python interface, which isn't a documented API.
- Checked on the Mac, read-only and without root (helper copied to `/tmp/oms16`, image written there): with the Mac's defaults (no `M1N1=` pin on the installed Mac, so the packaged aura b13.1 `m1n1.bin`) it printed `target=boot-ctxr.bin`, `kernel=7.3.0-1-36-ARCH`, and an image with sha256 `f24b709128dea3660444ae3a24304ebad42f6ffe0d8faec6680c3b1b46bd3325`. That is byte for byte the candidate Aurora's hook staged on 2026-11-14 (9.14; the attempt record in `/var/lib/aurora-stage2/attempts/` has the same sha256).
- The change, as `patches/omarchy-mac-boot-aurora.patch` against omacom/omarchy-mac-pkgs `28abebee14de05c35a2caa8dd257d056d15a641e` (main; `patches/README.md` says how to apply and test it):
  - The check takes the Aurora path when `update-m1n1` mentions `AURORA_BOOTCHAIN`, and fails closed unless the wrapper has the lines it relies on. The stock path is unchanged; its ESP mount and Limine comparison moved into functions so both paths share them.
  - It compares the planned image with `m1n1/boot-ctxr.bin` (or `boot.bin`) on the system ESP, read through the same read-only mount, and requires bootchain to use the checked kernel's device trees.
  - Trials: an `armed` trial, or this boot's running trial, of exactly the planned image passes, with a matching receipt and attempt record. It fails a stale candidate, a missing candidate, receipt or attempt record, an `aura-try` arming another image, an unrecognised marker, a fallen-back trial while the live image is stale, and a candidate left with no marker beside a stale live image. Beside a current live image, the leftovers of a fallen-back or orphaned trial are a warning.
  - `M1N1_UPDATE_DISABLED` fails both the full check and `--boot-chain`. The stock `--boot-chain` instead leaves an owner's m1n1 unchecked; on Aurora the variable also stops the boot-time commit and guard, so a trial can't be committed or rolled back.
  - An `M1N1=` in `/etc/default/update-m1n1` naming a file no package installs (the image's `/usr/local/lib/aura/m1n1-94d8e6e4.bin`) is followed and reported. A default `M1N1` must be the bootloader package's.
  - The package README and the Mac manual's "Boot verification" section describe it.
- Tests: Aurora's `update-m1n1`, `bootchain.py` and `bootchain_arch.py` from asahi-scripts 20261023-9, unchanged, are test fixtures, so the tests run the real plan. Eight new groups cover a matching J616c Stage 2 and mismatching ones, `boot.bin` without the monitor-free marker, the pin, armed and running trials, stale, incomplete, foreign, fallen-back and orphaned trials, `M1N1_UPDATE_DISABLED`, refusals, a configured `DTBS` (set, edited, empty), and an orphaned trial `update-m1n1` already tried. `omarchy-mac-boot/test/all` passes in CI's Arch container (`archlinux:base-devel@sha256:8745817f…0a50`, non-root): 273 ok, none failing, none skipped with the pinned runtime `81fd2d23ca6e3462183a4dc8360de3113fa8d80c`. The same with the patch applied to a clean checkout of the base. A mutation (the live image always "matching") makes the tests fail. shellcheck is clean for the new files. The manual builds.
- The patch doesn't apply to `7e50e93`, the commit 20261104-1 was built from, because #110 later changed the moved mount code.
- On the installed Mac the patched check would stop at `M1N1_UPDATE_DISABLED` (the guard from 9.15), with the new message, instead of "does not build m1n1/boot.bin the way this check rebuilds it". Without that guard it would report the live `boot-ctxr.bin` (`a0f493b4…f552`) as stale against the b13.1 build and `boot-ctxr.bin.next` as an orphaned trial (`aura-try` was renamed to `aura-try.disarmed`). Since `update-m1n1` has an uncommitted attempt record for that candidate (`recorded=tried`, read on the Mac with the helper), it would not arm it again, and the check says so instead of advising `sudo update-m1n1`. Any other change to the boot chain would still arm a new trial from b13.1, which lacks the ANS fix, so on this Mac the guards stay.
- What's left:
  - The owner's root run of the patched check on the Mac, which only reads (expected result above).
  - Proving it on a real update: the clean reinstall with the pin (OMS-14), then an `omarchy update` that arms a trial, a reboot that commits it, and a check after each.
  - Sending the patch to omacom/omarchy-mac-pkgs, with the owner's go-ahead (M team question 4 asks whether they want it).
  - Asking Aurora for a documented way to print the planned Stage 2 (a dry-run that writes the image to a given file), so the check needn't load `ArchUpdate`.
  - Dropping `/etc/omarchy-mac-boot/owner-boot-chain` from `tools/derive-j616c-image` once the image installs an omarchy-mac-boot with this change. The image keeps the marker for now.

### 9.25 Realtek firmware for USB-C dongles (OMS-7, 2026-11-15)
- The post-install report's `hardware.firmware` check flagged "r8152 2-1.4:1.0: Direct firmware load for rtl_nic/rtl8153b-2.fw failed with error -2" with a USB Ethernet adapter plugged in. In the boot of 2026-11-14 15:57, the adapter enumerated as `enu1u4` at 16:14:32 without its firmware patch ("unable to load firmware patch rtl_nic/rtl8153b-2.fw (-2)"). It dropped off the bus three times, each with "Stop submitting intr, status -71" and a USB disconnect (16:17:16, 16:29:17, 17:22:03). It re-enumerated without the patch after the first two (16:17:22, and 17:17:04 after a 48-minute gap), and didn't return after the third. NetworkManager kept `enu1u4` `unavailable` (no carrier) the whole time, so no traffic ever ran over it. The drops may be hand unplugs (that log pattern is what an unplug looks like), the cable, or the missing patch. So the check with the firmware should have a link up and watch for drops.
- Cause: the Mac has no `linux-firmware*` package at all, so `/usr/lib/firmware/rtl_nic/` doesn't exist. The Mac's own firmware comes from macOS, and Omarchy's Mac images (`image-builder/bin/build-mac-image`, the Apple package list) don't add Arch's `linux-firmware` splits.
- `rtl_nic/rtl8153b-2.fw` is in `core/linux-firmware-realtek`. On the Mac's mirror (`arm-mirror.omarchy.org`) that's 20261019-1: 3.99 MiB to download, 46.22 MiB installed, depending only on `linux-firmware-whence`. It ships plain `.fw` files; x86 Arch's build compresses them as `.fw.zst`, and this kernel loads either (`CONFIG_FW_LOADER_COMPRESS_ZSTD=y`, `CONFIG_USB_RTL8152=m`). It also carries the RTL8153A/C and RTL8156A/B patches, and the Realtek USB Wi-Fi (`rtw88`, `rtw89`, `rtlwifi`) and Bluetooth (`rtl_bt`) firmware common in USB-C docks and dongles. `[aurora]` and `[omarchy]` don't shadow it: Aurora's `aurora-firmware` is Apple device firmware, and `[omarchy]` only has `linux-firmware-qcom`.
- Fix: the derivation installs `core/linux-firmware-realtek` and checks that the package owns `rtl_nic/rtl8153b-2.fw(.zst)`. The module loads after the root is up, from the root, so the initramfs doesn't need the firmware. Whether mkinitcpio puts it there anyway wasn't checked (the initramfs is root-only), and nothing depends on it. pacman's mkinitcpio hooks trigger on `usr/lib/firmware/*`, though, so installing or updating the package rebuilds the initramfs, the UKI and `limine.conf` on the ESP. That's one extra rebuild in the derivation, before its UKI check, and one on the Mac with each package update. Stage 2 isn't touched.
- On the Mac, Allan installed it by hand (2026-11-15 19:43, `pacman -S --needed core/linux-firmware-realtek`, 20261019-1 with `linux-firmware-whence`). The hooks rebuilt the initramfs and UKI, and `/usr/lib/firmware/rtl_nic/rtl8153b-2.fw` exists. Reloading `r8152` without the adapter plugged in only registered the driver.
- With the firmware installed (2026-11-15, same boot):
  - The adapter (Realtek `0bda:8153`, "USB 10/100/1000 LAN", bcdDevice 31.11, now on bus 4) enumerated at 19:55:43 and became `enu1u4` with no "Direct firmware load … failed" line, where every connect on 2026-11-14 had logged one. r8152 logs nothing when the patch loads.
  - A cable plugged in at 19:59:14 brought carrier up (one off/on blip at 19:59:16–18 while seating) and traffic arrived on `enu1u4` at 192.168.4.32. Carrier went off at 19:59:26 when Allan unplugged the cable.
  - No `status -71` or USB disconnect this time.
  - That closes the firmware gap. The earlier drops were most likely hand unplugs too.
- Not yet run: the derivation (OMS-14).

### 9.26 Wi-Fi rejoin after a driver reload: a race in the test's unload (OMS-5, 2026-11-15)
- The report's `network.wifi-first-join` failed: "Wi-Fi didn't associate within 45 s of the driver loading". The check unloads `brcmfmac` while connected (`modprobe -r brcmfmac_wcc brcmfmac`), loads it again and waits for an association.
- Joins outside the test are quick (BCM4388, firmware 23.50.20.2.41.51.209, iwd 3.12, NetworkManager 1.58.1, a home mesh network with six access points, regulatory domain AU):
  - After the four cold boots in the journal from 2026-11-14 15:57 to 2026-11-15 16:44, iwd reached `connected` 1.29–1.38 s after the firmware loaded. The final DHCP lease line came 0.16–2.3 s after that.
  - The earlier installer boot (2026-11-14 13:45) is left out: it had no known network yet and waited for a manual connect.
  - The report has an IPv4 address again 2.6 s after resume. The live link is 5180 MHz, 160 MHz HE, about −40 to −47 dBm.
- What happened in the test (boot of 2026-11-14 15:57, 17:14):
  - 13.654 `modprobe -r`. 13.666 iwd got the deauthentication (reason 1) and went to `autoconnect_quick`.
  - 14.172, 0.52 s after the unload began, the quick scan's trigger failed ("CMD_TRIGGER_SCAN: Input/output error"), and iwd moved to `autoconnect_full`. From its cached results it tried all six access points within 1.5 ms, and every one ended `connect-failed, status: 1` on a radio already going away.
  - 14.178 iwd dropped its scan context, 6 ms after the failed trigger. 14.270 the driver was gone.
  - 16.714 the firmware was back, and 17.398 iwd went from `autoconnect_quick` to `autoconnect_full` without a connect attempt.
  - At 17:15:00, 45 s after the load, the check's retry ran (`modprobe brcmfmac` again, then a NetworkManager activation from `nmcli`), and iwd connected in 0.3 s.
- Why iwd didn't reconnect by itself, from iwd 3.12's source:
  - A failed connect with status 1 goes through `station_retry_with_status`, which blocks that access point (`blacklist_add_bss`, `[Blacklist] InitialTimeout` 60 s by default; the Mac has no `/etc/iwd/main.conf`).
  - Autoconnect skips blocked access points, while an explicit connect, like the activation at 17:15:00, doesn't.
  - So the stall is consistent with all six being blocked, but not shown: iwd's debug log was off, and the check's retry ended the stall before the block would have expired (17:15:14). The first periodic scan after that would likely have come later still.
- Repeated on purpose (2026-11-15 21:18, `tools/wifi-reload-timing.sh`, run by Allan at the Mac):
  - A plain reload, as the check does it, rejoined in 2.6 s from the `modprobe` that loads the driver.
  - A clean reload, radio off first and on after, also rejoined in 2.6 s.
  - In the plain run, iwd dropped its scan context 0.52 s after the deauthentication with no failed scan trigger before it, so it never tried to connect on the dying radio, and nothing was blocked.
- So the failure is a race during the unload: whether the driver's error reply to iwd's quick scan arrives a few milliseconds before iwd drops its scan context. A reload that misses the race rejoins in 2.6 s. The failure itself wasn't reproduced (one plain run), so the race is narrowed, not proven, and how often it hits isn't known. The script now takes a number of plain runs and reports for each whether the race hit (failed connects before the load).
- Decision (owner): no change to the image for the test. The check should turn the Wi-Fi radio off before unloading (`nmcli radio wifi off`, reload, `nmcli radio wifi on`), so iwd makes no connect attempts on a radio that's going away; that's noted on OMS-8, the test-tool task. Whether radio-off avoids the race was also not shown, since the plain run missed it.
- Found in review: Omarchy's own `omarchy-wifi-resume-fix` (`omarchy-mac` 0.2.3-2) reloads `brcmfmac` the same plain way, after a resume where Wi-Fi didn't come back, and gives up after 30 s. It can meet the same race, possibly with access points already blocked from failed associations before the reload. Every run in these journals said "no reload needed", so there's no field data. Filed as OMS-20.

### 9.27 Camera: streaming without its sensor tuning (OMS-22, 2026-11-16)
- Allan found the camera picture soft and "a bit pixelated" during the 2026-11-15 report run, and much sharper in macOS. The report's `camera.image` was answered "yes", so the uploaded report shows the camera as a pass.
- Linux offers one format, NV12, at 1920x1080, 1280x960, 1280x720, 1080x1080 and 640x480, 30 fps at most (`v4l2-ctl --list-formats-ext` on `/dev/video3`, driver `apple-isp`, card "FaceTime HD Camera"). The test streamed 1920x1080, so it isn't a small mode scaled up.
- Compared on 2026-11-16, same seat, laptop position and room, minutes apart: two Photo Booth videos on macOS 26.7.3 (H.264, 1620x1080, Video Effects off) against a Linux still and two 4 s videos (ffmpeg from `/dev/video3`, 1920x1080). The face is about the same size in both, so the field of view is close. Measured with ffmpeg on whole frames:
  - Pixel noise, as PSNR between a frame and a median-filtered copy (higher is cleaner): macOS 46.5 and 47.3 dB, Linux 20.2, 20.4 and 21.6 dB. About 26 dB, roughly twenty times the noise amplitude on Linux.
  - Average brightness (YAVG): macOS 119 and 130, Linux 101, 103 and 117.
  - Colour: Linux has purple speckle in the shadows and orange highlights; macOS looks natural.
  - ffmpeg's `blurdetect` rated Linux sharper (2.7 against 8.3), because noise reads as fine edges. Not used.
  So "soft and pixelated" is colour noise and missing processing, not focus or resolution. The frames stay off the repo.
- Cause, from the kernel log when the camera opened: `apple-isp 580000000.isp: setfile 'apple/isp_2224_01XX.dat' missing, streaming without sensor tuning`. The Mac has setfiles for sensors 1820, 1822, 1921, 1922, 8720 and 8723 in `/usr/lib/firmware/apple/`. No package owns them (dated 1970): they come from the vendor firmware the installer collects from macOS.
- Why it's missing: omacom/omarchy-mac-installer's `Engine/overlay/src/omarchy_isp.py` (at `a576543`, this repo's installer base) extracts only setfiles in a fixed registry from macOS's `appleh13camerad` and `appleh16camerad`: the inherited list plus IMX558 `1925`. "Other unqualified sensor IDs are not" added, and 2224 is one of them.
- Who has this already:
  - Aurora's kernel (`drivers/media/platform/apple/isp/isp-cam.c` on `integration/aurora`) has the entry: `[ISP_IMX958_2224_01] = {0x958, 0x22240106, "apple/isp_2224_01XX.dat", 0x6ff4, 0, ISP_TEMPORAL_FILTER_BAND0}`. The IMX958 is the 16" M4 Pro's (J616s) sensor too, and it gets the ISP's temporal noise filter. The J616s camera work and its docs (`Documentation/driver-api/media/drivers/apple-isp-j616s.rst`) are by GitHub user RyanTheTide. Recent changes to the driver are by DjDeveloperr, axboe and satchlj.
  - Aurora's own installer collects it: aurora-silicon/aurora-installer `a88e1d16c` (RyanTheTide, 2026-10-31, "firmware: extract H17 camera tuning from current daemon locations"), documented in `macOS/docs/camera-tuning.md` as "IMX958 (J616s) `apple/isp_2224_01XX.dat`", 0x6ff4 bytes from the daemon and uploaded.
  - So the fix is a port, not new work: add IMX958 2224 to the omacom installer's registry, as `omarchy_isp.py` already does for IMX558 1925. The camera-tuning doc also notes that per-module calibration (`iCCl`) isn't uploaded by any kernel yet, so that stays out.
- Next (OMS-22): on macOS, check this Mac's `appleh16camerad` carries a 2224 setfile with that magic and size. Put it in place by hand on the Linux side, confirm the log line is gone and the picture is close to macOS, re-run `camera.image`. Then add the registry entry to `patches/j616c-installer.patch` with a test, so a fresh install collects it (OMS-14). Mention it to the Omarchy M team: J604, J704 and other M4 and M5 cameras likely need their own entries.
- Ported (2026-11-16): `patches/j616c-installer.patch` adds `IMX958_2224 = SetFile(0x958, 0x22240106, "2224_01XX", 0x6FF4)` to `omarchy_isp.py`, next to IMX558 1925, with the same values as Aurora's kernel and installer. Two new tests: the 2224 file extracted at its size rounded to 64 bytes (0x7000; the driver uploads the first 0x6ff4) and refused when truncated, and an `appleh16camerad` carrying both new sensors. Without the entry, three tests fail. The lock's two overlay digests are updated and the engine renamed `v0.9.2-omarchy.20261116.e5ff013ee6b2` (`engine_pin.py name --write`, `check` passes). Its archive size and digest still describe the previous engine until it's rebuilt on the Mac (OMS-14).
  - On dev-machine-01 the engine overlay suite runs 451 tests with none failing. `test/all` also has script and shell tests that need macOS's `shasum`; they fail the same way with and without the change, so the full run is part of the Mac build.
  - One difference from Aurora's extractor, left as it is: ours copies the padding up to 64 bytes from the daemon, Aurora's pads with zeros ("padding is never copied from the next object in the daemon"). For 2224 the driver uploads exactly 0x6ff4 bytes, so the padding is never read. For IMX558 1925 (the MacBook Neo), the registry size 0xcbc0 is what the driver uploads while the daemon's file is 0xcba6, so ours sends 0x1a bytes of whatever follows in the daemon as tuning. That's for the Neo's owners and omacom, not this Mac.

### 9.28 The clean reinstall: build inputs and plan (OMS-14, 2026-11-16)
- `tools/derive-j616c-image` now pins the exact `[aurora]` builds (`AURORA_PINS`) and stops before installing if the repo offers anything else, and again if anything else got installed. Aurora's repo keeps only its latest build, so a pin can't fetch an old one: it makes a moved repo a decision instead of a surprise. Checked with `bash -n` and a fake repo (matching versions pass; a newer kernel stops the build).
- Pinned, read from `[aurora]`'s package database on 2026-11-16:
  - `linux-aurora` and `-headers` `7.3.0.aurora1-40`, built 2026-11-15 05:59 UTC from aurora-silicon/linux `9125b314` (alarm-aurora `3fbe46d57`, "pin cand/7.3.0-40"). That source contains `5b192f8d` (1222 commits ahead, none behind), so the light sensor and motion nodes are enabled (OMS-3).
  - `mesa-aurora` and `vulkan-aurora` `1:26.3.0_devel.202611150611.d4ad4a4dce6-1`, built 2026-11-15 07:29 UTC, the Mesa built with that kernel.
  - `aura 1.0.0b13.1-1`, `uboot-aurora 2026.07.aurora11-1`, `asahi-scripts 20261023-9`, `aurora-audio 4.1.aurora2-16`, `speakersafetyd-aurora-profiles 1-2`.
- Untested on this Mac until the reinstall: kernel `-40` (it runs `-36`), that Mesa, and aura `b13.1`'s Stage 1. The live Stage 1 was enrolled from the `b13` object (9.17), and the repo no longer has `b13`. Stage 2 stays the pinned aura `94d8e6e4` build. If the new chain doesn't boot, macOS still starts from Startup Options. The fallback is the previous developer package on macOS (`build/Omarchy-J616c-Developer.pkg`, the 2026-11-13 build with kernel `-36`), so the new build must not overwrite it. The pacman cache can't serve as one: it has `aura 1.0.0b13.1-1` (the live install's package, updated on 2026-11-14), Mesa `202611130318`, `aurora-audio` and the speaker profiles, but no `linux-aurora`, since the kernel came with the image.
- The engine is `v0.9.2-omarchy.20261116.e5ff013ee6b2` once rebuilt: OMS-11's unpadded Stage 1 mode plus OMS-22's IMX958 camera tuning.
- Plan:
  1. Merge OMS-22 (the camera port) and this branch.
  2. On the Mac's Linux: back up the home folder (3.4 GB, about 1.5 GB without `.cache`) to dev-machine-01. On macOS, keep the previous build's package and app as the fallback.
  3. On macOS: make `~/aurora-m4` a clone of this repo, so the build uses main's scripts and patch, not hand copies. Then rebuild the engine (and run `test/all` there), the Recovery app, the edge image (or reuse 2026-11-13's), the derivation, the developer catalog, the app and the package. Check the camera daemon yields `isp_2224_01XX.dat`.
  4. Remove the first attempt's leftover partitions (disk0s7 to disk0s10), with the owner's approval and a listing first.
  5. Install with Replace, then first boot, owner setup and the first `omarchy update`, with no hand steps.
  6. Report with omarchy-m-test, compared with 2026-11-15's (7McWSfw9…). Check the camera log line is gone and `input.ambient-light` passes.

### 9.29 The OMS-14 build (2026-11-16)
- Built on the Mac's macOS from main (`a47b078`, cloned to `~/aurora-m4/omarchy-m4`) and a fresh installer checkout (`work/omi-oms14`: `a576543` plus `patches/j616c-installer.patch`). Outputs are in `build/oms14/`; the 2026-11-13 package in `build/` stays as the fallback.
- **Engine** `v0.9.2-omarchy.20261116.e5ff013ee6b2`: built twice with `prepare-engine.py`'s own steps, byte-identical (17,912,085 bytes, sha256 `45d55b29…154d`), pinned, then reproduced by the unmodified `prepare-engine.py` (`archive_modes=passed entries=1546`). `test/all` on the Mac with Python 3.12 passes in full: 77, 451, 303 and 36 tests.
- **Camera:** the new `omarchy_isp.py`, run on this Mac's `/usr/libexec/appleh16camerad` (and `/usr/sbin`'s copy), extracts `isp_2224_01XX.dat` (0x7000 bytes, sha256 `dce21e48ccd3…`) beside 1921, 1922 and 1925. The old registry skips it, which is why the installed Mac has none.
- **Recovery app** from `work/omi-oms14` (`Recovery/build-recovery.sh`), with the `macho-unpadded` mode. Stage 2 is `build/aura-stage2-94d8e6e/build/aura.bin`, matching `STAGE2_SHA256`.
- **Derivation** in the Lima VM, on the 2026-11-13 edge image and rootfs, Aurora's key from `build/alarm-pkgs/aurora-alarm.asc`:
  - First run stopped at the audio step, its first ever run: `alsa-utils-aurora-1.2.16-1 and alsa-utils-1.2.16-1 are in conflict. Remove alsa-utils? [y/N]`, and `--noconfirm` answers no. On the Mac this had been answered yes by hand. The derivation now removes `alsa-utils` and installs `alsa-utils-aurora` (which provides `alsa-utils=1.2.16`), pins it, and checks `pacman -Dk`. It also now copies its logs to `OUTPUT/failed-logs` on a failure; before, they went with the container's work volume.
  - Second run passed (228 s): kernel `7.3.0-1-40-ARCH`, every `AURORA_PINS` version, `aurora-audio 4.1.aurora2-16` over the image's `4.1.aurora3-3` (as intended, 9.16), Realtek firmware, the ESP generator, the update policy and trial-guard drop-in, the new Recovery app. Payload 4,017,381,908 bytes, sha256 `34f74fd3…dd1f`.
  - `mac-image-check payload edge`: "ok - the edge mac image payload meets the contract", run on the payload and metadata under the standard edge file name, since the checker refuses the `-j616c-dev` name.
- **Developer catalog:** inputs as on 2026-11-13 with evidence revision `j616c-dev.20261116`; the J616c metadata is the derivation's with `supported_fw` cut to `26.6.2`. `make-unsigned-catalog.py --developer` (36 models, sequence 1794801570, URLs on `https://j616c-dev.invalid/assets`), signed with the local key (`catalog-signing.swift sign`), verified against the trust root, 4 offline artifacts bundled. `build-app.sh` needs the engine copied into the checkout's `Engine/artifacts/`.
- **App and package:** `OMARCHY_DEVELOPER_BUILD=1 OMARCHY_OFFLINE_BUILD=1 Packaging/build-app.sh`, then `Packaging/build-developer-pkg.sh`: `build/oms14/Omarchy-J616c-Developer.pkg`, 4,043,608,952 bytes, sha256 `c98dfb12e8a49d28ea9d5c891d232c5f9c026316d19261f2d3043b4f225b75bd`.

### 9.30 The reinstall: installed, but Stage 2 refuses to start the OS (OMS-14, 2026-11-16)
- **Clearing the disk.** The first attempt's partitions (disk0s7 to s10: an empty stub container, ESP `406A9E32…`, and Boot and Root with no filesystem) were removed by the owner with `diskutil`, each partition found by its PARTUUID. Then the app (2.3.17) found the running install and offered only Installation → Remove Omarchy, which refused: "the boot object in its startup container isn't m1n1. It can't be confirmed as one installation, so nothing was changed." Its check looks for `##m1n1_ver##` in the stub's boot object, and aura's Mach-O object has none, so the app can't remove any M4 install (OMS-23). The running install (disk0s3 to s6, ESP `272043E7…`) was removed by hand the same way, after the home folder was backed up to dev-machine-01. The disk then held macOS, 274.9 GB free and macOS Recovery.
- **Packaging.** The first package (version 2.1.0, `build-app.sh`'s default) installed but left the 2026-11-13 app (2.3.16) in `/Applications`: macOS's installer doesn't replace an app with a lower version. Rebuilt with `OMARCHY_APP_VERSION=2.3.17` and the catalog's `latest_version` to match (package sha256 `3dfcda5d…05cb`). The build has to set the version above whatever is installed.
- **Install.** The fresh install made disk0s3 to s6 again: stub container, ESP `6A2FB892-AD59-47D7-811E-9E64269D36FB`, Boot, Root; volume group `D0250F82-1ADD-4E65-AA4D-95A9108F576D`, stub system volume `8213D71C-4BD0-400F-B2ED-ED1A4CABD0F1`, stub OS 25G83 (26.6.2).
- **1TR.** The Recovery app's gate ("Open Omarchy's paired Recovery … belongs to a different installation") was right twice: `bputil -d -v D0250F82…` read `OS Type: ordinary recoveryOS`, `OS Pairing Status: Not Paired`. A press before the hold gives ordinary recoveryOS. Shutting down from the Apple menu, then holding the power button continuously from off until "Loading startup options", gave One True Recovery, and the app enrolled the packaged aura `1.0.0b13.1` object unpadded (`macho-unpadded`). After that, choosing Omarchy boots its Stage 1, so hand enrolment goes through Options (macOS's 1TR), where `kmutil` needs `one true recoveryOS` too ("could not change boot policy" otherwise).
- **First boot: Stage 2 refuses.** aura's Stage 2 (`94d8e6e4`) restarts ANS ("ANS started from off"), starts all 14 CPUs, measures the device tree and U-Boot, then:
  `CTXR exec: CPU 0 could not run the heap probe (ESR 0x8600000c): secondaries are confined at EL2` / `CTXR exec: armed [0x10005d74000, 0x10006020000)` / "the secondary CPUs can only run code in a window, and there is none for the OS: this Stage 1 did not arm a large enough window. Not starting the OS." It then runs the proxy.
  aura's `src/ctxr_exec.c` at `94d8e6e4` says the installer pads the boot object (16 MiB for aura, then a 128 MiB window) and the OS gets that window; an unpadded object arms about 2.7 MB, so whenever the probe finds the secondaries confined, Stage 2 must refuse.
- **What was ruled out, one change at a time, each with the same refusal:**
  1. Stage 1: aura's `1.0.0b13-gf0f180af` dev object, the one hand-enrolled on 2026-11-13 and booted daily since, refilled for the new ESP with the installer's `fill_aurora_stage1` (only the 32-byte config block changed, CRC recomputed; `build/oms14/stage1-b13dev-unpadded.macho`, sha256 `e6e2c4ca…a9dc`) and enrolled by hand from Options (`go-oms14.sh`). Armed window `[0x100063d4000, 0x10006680000)`.
  2. Stage 2 image: the exact 2026-11-14 image (`a0f493b4…f552`, kernel `-36`'s device tree) in place of the new one (`1a0b3993…`, `-40`'s, 4,288 bytes larger). Armed `[0x10005ce8000, 0x10005f94000)`.
  3. `aura-proxy` at the ESP root, as the old ESP had during 9.8–9.10, with the new image back.
- So the objects that booted this Mac daily refuse under this installation. Not compared yet: the old installation's boot policy (never recorded) against the new one (`Security Mode: Permissive`, `Kernel CTRR Status: Disabled`, a custom kernel hash set). Left as is on the Mac: the new install, the b13 dev Stage 1 enrolled, the new Stage 2 image at `m1n1/boot-ctxr.bin`, a copy of it as `m1n1/boot-ctxr.bin.oms14`, `aura-proxy` at the ESP root, and the two files from step 1 (`go-oms14.sh`, `stage1-b13dev-unpadded.macho`). macOS is unaffected. This is Aurora question 2 with a new fact: the unpadded path isn't just undocumented, its success depends on something beyond the two objects.

### 9.31 The fix: a raw Stage 1 after `bputil -nc` (OMS-14, 2026-11-16)
- **What Aurora's docs say** (aurora-silicon/aura main, `docs/macho-boot-object.md`, `docs/recovery-enroll.md`; aurora-installer `macOS/Recovery/README.md`): with `kcbz` zero, iBoot leaves the CTXR windows armed and locked on the secondary CPUs for *every* Mach-O boot object. An unpadded object "arms only about 5 MiB … To boot an OS it has to be padded", and "a Stage 2 from this tree refuses to start an OS under an unpadded Stage 1 on a confined machine". That is the 9.30 refusal, as designed. The padded object is Aurora's path on M4-class chips, qualified on the J616s (T6040) release after release ("`m1n1/boot-ctxr.bin` …, padded Stage 1: boots to gdm"), with the OS running at EL2 inside the 128 MiB window on a kernel built with `CONFIG_ARM64_CTXR_EXECMEM` (ours is). So the unpadded boots of 2026-11-13 to 11-16 were the anomaly, never the path; the engine's own comment in `patches/j616c-installer.patch` called it "a working hypothesis".
- **For a raw boot object the rule differs:** "For a raw image, Kernel CTRR is not enabled. Enrolling a Mach-O object turns it back on, and a raw Stage 1 then gets no secondary CPUs." A raw Stage 1 enrolled with Kernel CTRR *off* boots with the secondaries free, "seen on a J616s". The recipe is `bputil -nc -v <group>` first, then `kmutil configure-boot --raw --entry-point 2048 --lowest-virtual-address 0`, which is exactly Omarchy's stock `raw` Recovery mode for M1 to M3.
- **The padded loop isn't our port's fault.** Aurora's own padding tool (`macOS/Recovery/Tools/ExecuteWindowTool.swift` with `AuraStage1.swift`, aurora-installer `832788c85`), compiled on the Mac and run on the refilled b13 object, produced an object of 153,190,400 bytes with `kcrz 153141248`, `kcbz 0`, `kcwf 153141248` (`kmutil inspect`), the same figures as our port on 2026-11-13 (8.4) and as aura's J713 notes (`kcrz 0x920c000`). The padding function in our `MachOStage1.swift` is Aurora's line for line (one `public` differs). So the object that reboots this J616c silently every ~10 s is the one Aurora's tool makes: a report for Aurora, with the object attached.
- **Test (2026-11-16, by Allan):** `stage1-b13dev-raw.bin` is the raw image inside the refilled b13 object (ESP `6a2fb892-…`, Stage 2 `;m1n1/boot-ctxr.bin`, proxy window 0; 1,703,936 bytes, sha256 `78268eb7817f2ee35f20a6f1edbd08b872ce984d537e4d1cd3b49f7845d1034f`), with `aura-proxy` removed from the ESP. From One True Recovery (Options, continuous hold from off), `go-oms14-raw.sh` ran `bputil -nc -v D0250F82-…` then `kmutil configure-boot -c stage1-b13dev-raw.bin -v /Volumes/Omarchy --raw --entry-point 2048 --lowest-virtual-address 0`. **The Mac booted to Omarchy**: aura, no CTXR refusal, U-Boot, Limine, Linux, owner setup, with no typed command on the Linux side. Evidence from the running system (cores, the device tree's `/chosen`, the ESP generator, the camera setfile, the light sensor) follows once Tailscale is signed in.
- **What this means for the build:** the J616c should enrol aura's *raw* Stage 1 in Omarchy's existing `raw` mode, not the `macho-unpadded` object OMS-11 added. The engine already stages `esp/aurora/stage1-j616c.bin` (`BOARD_STAGE1`); dropping `j616cap` from `BOARD_MACHO_STAGE1` and pointing the raw fill at `m1n1/boot-ctxr.bin` is the change (OMS-24). Aurora's `update-m1n1` keeps writing `boot-ctxr.bin` on T6041 regardless of how Stage 1 was enrolled. What a raw Stage 1 gives up: the execute window, so no hibernation layout (`hib=1`) and none of aura's EL2 features that need the window; Linux runs as on M1 to M3.
- **Side finding, from aura's history:** `1.0.0b13.1` is a maintenance branch (`v1.0.0b13..v1.0.0b13.1`: the release commit, a CI change, and `564efba5 payload: start a post-M4 ANS an earlier stage powered off before any payload`), and `564efba5` is the identical diff to `aaec599f`. So the packaged aura `1.0.0b13.1-1` has the ANS restart, and 9.14's "no aura release has it" was wrong: the Stage 2 pin (`M1N1=` to `94d8e6e4`) and the m1n1 guards exist for a fix the package already carries (OMS-25). This install's Stage 2 (`1a0b3993…`, built from the pin) and the package's would differ only in the commits between them.
- **Also seen today:** the `kmutil`/`bputil` policy changes need `one true recoveryOS`; a press-and-release before the hold gives ordinary recoveryOS, which `bputil -d -v <group>` shows as `OS Type`. The scripts now check it before doing anything.

### 9.32 The new install, checked; the camera tuning never reached the J616c (OMS-14, OMS-22, 2026-11-16)
- Read over Tailscale (`dev-machine-mac`) 28 minutes after the raw-Stage-1 boot, nothing changed:
  - Kernel `7.3.0-1-40-ARCH`, 14 CPUs online. `/proc/device-tree/chosen` has no `aurora,ctxr-exec-window`: an unconfined boot, as a raw Stage 1 with Kernel CTRR off should give.
  - `omarchy-esp-generator` mounted `/boot/efi` from PARTUUID `6a2fb892-…` (the ESP in `chosen/asahi,efi-system-partition`) and `/boot` from `b7377d7f-…` (`nvme0n1p5`, the partition after the ESP). OMS-12 and OMS-15 work on a fresh install.
  - The update policy as built: `M1N1=/usr/local/lib/aura/m1n1-94d8e6e4.bin`, `IgnorePkg = m1n1-aurora`, `/etc/omarchy-mac-boot/owner-boot-chain`, `aurora-stage2-commit.service` and `aurora-stage2-guard.timer` enabled. No hand guard anywhere (OMS-13, OMS-17).
  - Aurora's key in pacman's keyring with ultimate trust and the `30-aurora-keyring.conf` drop-in in place, so owner setup needed no `pacman-key` (OMS-14). The journal notes a left-over `gpg-agent` in the unit's cgroup from that run; harmless.
  - **Light sensor works** with kernel `-40`: `aop-sensors-als` (`iio:device0`) reads 115.7 lux, beside `las`, `devmotion6`, `als-temp`, `accel` and `gyro`. OMS-3's kernel half is done; `iio-sensor-proxy-aurora` and `aurora-kbd-light` aren't installed yet, as planned.
  - `speakersafetyd` active, no failed units, `alsa-utils-aurora 1.2.16-1`, `linux-firmware-realtek` installed, packages exactly the pins.
- **Camera: still untuned, and now for a known reason.** The kernel names `apple/isp_2224_01XX.dat` at probe, and a 5-frame stream on `/dev/video0` (the ISP is `video0` on this boot) logged `setfile 'apple/isp_2224_01XX.dat' missing, streaming without sensor tuning`. `/usr/lib/firmware/apple/` has the six old setfiles only, and `/usr/lib/firmware/vendor/.vendorfw.manifest` lists the same six: that is what first boot unpacked from the installer's `firmware.tar` (`omarchy-vendorfw.service`: "vendor firmware changed: extracted /boot/efi/vendorfw/firmware.tar"). So the engine on macOS never collected the IMX958 file. Cause, in our own patch: upstream's `stub.py` collects camera setfiles with `ISPFWCollection("recovery/usr/sbin/")`, its stock class, and the engine swaps our upgraded class (`omarchy_isp.collection_class`) into `stub.ISPFWCollection` only inside `_neo_peripheral_collectors`, which does nothing unless the board is `j700ap`. OMS-22's registry entry was right and never used on this board. (The Linux-side `asahi-fwextract 0.9.2` has no 2224 either, 48 entries, but it didn't run here: first boot took the ready-made tar.)
- Fix, in `patches/j616c-installer.patch`: `_camera_tuning_collector(installer)`, entered for every firmware collection, swaps the upgraded class in on every Mac but the Neo (which keeps its own), and requires `isp_2224_01XX.dat` on `j616cap` (`BOARD_CAMERA_SETFILES`), as the Neo's collector requires its sensors. It steps aside when the engine's `asahi_firmware` has no `isp` or `stub` no `ISPFWCollection`, like the Wi-Fi collector beside it: without that guard seven existing tests broke on their minimal mocks. Six new tests: the J616c collects the file and the hook is restored; a J616c without it stops; other Macs get the upgraded registry with no requirement; the Neo keeps its collector; a registry error becomes an adapter error; and `collect_firmware` runs under the collector (fails if the wiring is removed). Overlay suite: OK, 31 skipped. Engine renamed `v0.9.2-omarchy.20261116.f5386904f65a`; the archive is built with OMS-24's rebuild, and the lock's `validation_artifact` describes the previous engine until then.
- Not yet: the first `omarchy update` on this install, the report, and a hand copy of the setfile onto this Mac for the soak test (it comes from macOS's `appleh16camerad`; the next time the Mac is in macOS).

### 9.33 The first `omarchy update` on the fresh install (OMS-14, 2026-11-16)
- Run by Allan at 18:36 (local). 84 package changes, all userland (dbus, git, Qt 6, KDE frameworks 6.32, Docker tools, cmake and others), no prompt and no typed command. `update-verify` ran twice (18:37, 19:09) and didn't refuse: the `owner-boot-chain` marker turns the boot check's known false failure (OMS-16) into a warning.
- No boot-chain package changed: `[aurora]` still offered exactly the `AURORA_PINS` builds, so `95-m1n1-install.hook` didn't run, no Stage 2 was rebuilt, and `/var/lib/aurora-stage2/attempts/` is empty. The pin-and-trial update policy (OMS-13, OMS-17) is therefore still unexercised on hardware; its first real run comes with Aurora's next kernel.
- As the package audit (9.20) predicted for `[aurora]` first: `avd-fw` (0.1-1 → 0.1.aurora3-1) and `aurora-bless` (0.4.4.aurora2-1 → 0.4.4.aurora5-1) switched to Aurora's builds.
- Running kernel = installed kernel (`7.3.0-1-40-ARCH`), so no reboot needed; no failed units.
- OMS-14 status: install, first boot, owner setup and first update needed no hand step on the Linux side. Two hand steps remain, both before Linux: enrolling the raw Stage 1 (OMS-24), and the camera setfile the engine didn't collect (OMS-22, fixed in the patch, needs the rebuild).

### 9.34 The installer enrols the J616c's raw Stage 1 (`raw-ctxr`) (OMS-24, 2026-11-16)
- `patches/j616c-installer.patch` adds a boot mode, `raw-ctxr`: aura's raw Stage 1, enrolled exactly as Omarchy's stock `raw` mode (`bputil -nc`, then `kmutil configure-boot --raw --entry-point 2048 --lowest-virtual-address 0`), but chainloading the confined Stage 2 at `m1n1/boot-ctxr.bin`, the file Aurora's `update-m1n1` writes on T6041. That is what booted the reinstall by hand (9.31).
  - Engine (`omarchy_asahi.py`): `j616cap` leaves `BOARD_MACHO_STAGE1` (now empty; the Mach-O modes stay for other chips) for a new `BOARD_CONFINED_RAW_STAGE1`. The raw image is filled with the ESP and `;m1n1/boot-ctxr.bin`, `boot-ctxr-j616c.bin` still lands at `m1n1/boot-ctxr.bin`, and Recovery is told `raw-ctxr` with no Mach-O object. Ordinary Macs call Recovery exactly as before. `esp/aurora/stage1-j616c.macho` in older payloads is dropped from the ESP (`RETIRED_ESP_MEMBERS`).
  - Recovery staging (`omarchy_recovery.py`): `raw-ctxr` stages `raw-ctxr/aura-raw.bin` and `raw-ctxr/boot-ctxr.bin`, with its ESP path `m1n1/boot-ctxr.bin`; a Mach-O object is required exactly for the two Mach-O modes.
  - Recovery app (Swift): `AuraBootMode.rawCtxr`, with raw enrolment arguments and the confined Stage 2 path, accepted by the configuration decoder, the enrolment guard and the old-payload inventory. The macho-unpadded doc comment no longer claims it boots the J616c.
  - `tools/derive-j616c-image` stages only the raw Stage 1 for the J616c and requires a Recovery app that knows `raw-ctxr/aura-raw.bin`.
- Tests: engine overlay 461 OK (31 skipped), with the seven J616c tests rewritten for the new behaviour (a payload without the Mach-O object is admitted; any Mach-O object is ignored; the raw image is refused when missing; only the confined Stage 2 is required) and new ones for `raw-ctxr` staging and for only `j616cap` using it. Flipping the J616c back to plain `raw` fails three tests. On the Mac: `Recovery/test-all.sh` 20 PASS (with `rawCtxr` assertions in the boot-selection check), `swift test` 638 tests, 0 failures, 1 skipped, as before. Engine renamed `v0.9.2-omarchy.20261116.87a727c96a25`.
- **Build (2026-11-16, on the Mac, `work/omi-oms24`, outputs in `build/oms24/`):** `test/all` with Python 3.12 passes in full (77, 461, 303, 36). Engine `v0.9.2-omarchy.20261116.87a727c96a25` built twice, byte-identical (17,913,054 bytes, sha256 `f6d62c20d71fda705f9fea85c7c62dc67ecf0c67c1c12c858d0598796a72613a`), pinned and reproduced by `prepare-engine.py`. Recovery app built with `raw-ctxr`. The derivation ran with `AURORA_PINS` still matching `[aurora]` (236 s); payload 4,019,118,998 bytes, sha256 `df0ed3994bd2…e377`, passes `mac-image-check payload edge`. Catalog sequence 1794828697, evidence `j616c-dev.20261116b`, `latest_version` 2.3.18, signed and verified, 4 offline artifacts. App 2.3.18 (build 2611161131) with that engine. Package `build/oms24/Omarchy-J616c-Developer.pkg`, 4,045,313,521 bytes, sha256 `14a298efa59c4373426765678f62842510cfcfc6b084cdc77bc93f1ddc4dc766`.
- The Mac slept mid-build once and the SSH session's build died with it. Long Mac builds now run detached (`nohup`) with `caffeinate -dims` held in a Terminal; a package left by the interrupted run (`.first-run`) was set aside, since it carried the earlier catalog.

### 9.35 Acceptance: a clean install with no hand step (OMS-14, OMS-24, OMS-22, 2026-11-16)
- The install from 9.30–9.32 was removed by hand with `diskutil`, partitions found by PARTUUID (the app still can't remove an M4 install, OMS-23), and the package from 9.34 (2.3.18, sha256 `14a298ef…c766`) installed.
- **End to end by Allan, with no typed command, no edit and no extra package:** install from the app; in One True Recovery (continuous hold from off, Omarchy) the installer's own Recovery step enrolled aura's raw Stage 1 in the new `raw-ctxr` mode; first boot; owner setup; the first `omarchy update`. The only command run afterwards was `sudo tailscale set --ssh`, Allan's own remote-access setting, not part of the install (the fresh install joined Tailscale as `dev-machine-mac-1`).
- Read over Tailscale SSH, 9 minutes after boot:
  - Kernel `7.3.0-1-40-ARCH`, 14 CPUs; no `aurora,ctxr-exec-window` in `/chosen`, so the boot is unconfined, as `raw-ctxr` should give.
  - ESP PARTUUID `b2e659a5-fd54-454e-a7bf-75a3fa15d04a`; `omarchy-esp-generator` mounted `/boot/efi` from it and `/boot` from `9d4a6c2a-2925-4563-ad03-c63c37147581` (`nvme0n1p5`).
  - **Camera tuned:** `/usr/lib/firmware/apple/isp_2224_01XX.dat` (28,672 bytes), listed in the firmware manifest with sha256 `dce21e48ccd35f54…`, the same bytes as the hand extraction from macOS. A 5-frame stream logged no "setfile … missing, streaming without sensor tuning" (9.27, 9.32). `isp_1925_03XX.dat` arrived too, with the upgraded registry.
  - **Light sensor:** `aop-sensors-als` reads 50 lux.
  - Packages are the pins (`linux-aurora 7.3.0.aurora1-40`, `aura 1.0.0b13.1-1`, Mesa `202611150611`); `M1N1=` pin, `IgnorePkg = m1n1-aurora`, both Stage 2 trial units enabled; no failed units.
- So the build meets the bar this repo set: a fresh install boots to a working desktop with zero hand steps through install, first boot and the first `omarchy update`. What stays outside it: removing an earlier install (OMS-23), the app version passed by hand at build time, the Stage 2 pin (OMS-25), and the trial path, still unexercised because no boot-chain update has come yet.

### 9.36 The boot check goes upstream, with a cold boot on the acceptance install (OMS-16, 2026-11-16)
- **Sent upstream:** [omacom/omarchy-mac-pkgs#150](https://github.com/omacom/omarchy-mac-pkgs/pull/150), "omarchy-mac-boot: check Aurora's Stage 2 against what its bootchain.py plans", one commit on their main `76d8b72` from the fork `allanclempe/omarchy-mac-pkgs`, branch `oms-16-aurora-stage2-boot-check`. The M team asked for it as a PR there. `patches/omarchy-mac-boot-aurora.patch` applies to `76d8b72` unchanged; none of the five commits since `28abebee` touch `omarchy-mac-boot`.
- **Their CI, reproduced locally** the way `.github/workflows/tests.yml` runs it (non-root, `archlinux:base-devel@sha256:8745817f…0a50`, runtime omacom/omarchy `81fd2d23`): `check-scope` and `check-architecture-gates` pass; `check-fixture-drift` warns about `92-omarchy-mac-kbd-backlight.conf` and `92-omarchy-mac-pmp.conf`, the same on their main without the patch; `omarchy-mac-boot/test/all` 273 ok, none failing (main: 265); `omarchy-mac/test/all`, `test/integration/all` and the four tooling suites exit 0. `shellcheck -S warning` reports the three warnings their main already has in the check, none new. Making the live image always match (line 217 of `lib/aurora-stage2.sh`) fails the tests at "a Stage 2 with every board's device trees fails the check". The three Aurora fixtures carry `SPDX-License-Identifier: MIT`.
- **The owner's root run, left open in 9.24, done on the acceptance install** (9.35: pin `M1N1=/usr/local/lib/aura/m1n1-94d8e6e4.bin`, no `M1N1_UPDATE_DISABLED`, no trial ever armed, no `/var/lib/aurora-stage2/attempts`). The patched package tree was copied to `~/oms16-check` and run as the owner, which calls sudo itself. After the first `omarchy update`, then a power-off (`journalctl -b -1` ends "System is powering down" at 22:16:39; the next boot starts 22:17:08):
  - patched, full check: exit 0, `Stage 2 is built from M1N1=/usr/local/lib/aura/m1n1-94d8e6e4.bin, which /etc/default/update-m1n1 names and aura does not install; it is checked as configured`, then `running linux-aurora 7.3.0-1-40-ARCH; installed boot files match`;
  - patched, `--boot-chain` with `OMARCHY_BOOT_CHECK_ALLOW_PENDING_REBOOT=1`, as `update-verify` runs it: exit 0, the same two lines;
  - the installed omarchy-mac-boot 20261104-1's check: exit 1, `/usr/bin/update-m1n1 does not build m1n1/boot.bin the way this check rebuilds it`.
  The same results came from a run before the power-off.
- **Their CI hasn't run yet:** the three workflows on the PR's commit wait for a maintainer to approve them (`action_required`), as GitHub does for a first PR from a fork.
- **Still open:** a real Stage 2 trial checked on hardware (an update that arms one, the reboot that commits it, a check after each); Aurora's documented dry-run for the planned image, so the check needn't load `ArchUpdate`; and dropping `/etc/omarchy-mac-boot/owner-boot-chain` from the derivation once an omarchy-mac-boot with this change is released.

### 9.37 Soak test: the tuned camera looks no better (OMS-22, OMS-26, 2026-11-16)
- Allan, using the acceptance install (9.35) after the first `omarchy update`: the camera picture looks no better than before the fix. The setfile `isp_2224_01XX.dat` is installed and loads, and the kernel no longer logs "streaming without sensor tuning". So the missing setfile wasn't the cause, or not the whole cause, of the noise measured against macOS in 9.27 (about 26 dB lower PSNR, purple speckle in shadows).
- Not measured yet: the 9.27 comparison repeated with the tuning loaded. Candidates from 9.27, none checked: per-module calibration (`iCCl`), which Aurora's camera-tuning doc says no kernel uploads yet; and the noise reduction and processing macOS applies that the Linux path may not. OMS-26 tracks it.
- OMS-22's collection fix stays: it is still what the kernel asks for. The README no longer calls the camera's picture a comparison still to make, and AGENTS.md no longer implies the tuning fixed the picture.

### 9.39 No hardware video decode: libva looks for `aurora_drv_video.so` (OMS-4, 2026-11-19)
- **The gap** (baseline report, `video.h264-on-screen`, `video.hevc-on-screen`): colours are right, but mpv decodes in software. VA-API fails to start: "Failed to initialise VAAPI connection: -1 (unknown libva error)".
- **Cause, from the two packages' recipes** (confirmed on the Mac below): libva picks its driver from the DRM driver name of the render node, `<name>_drv_video.so`. Under Aurora's kernel the GPU driver is `aurora` (9.13: `[drm] Initialized aurora 1.0.0`), so libva looks for `/usr/lib/dri/aurora_drv_video.so`. The image has Omarchy's `libva-v4l2_request-avd` (omacom/omarchy-pkgs, `1.3.r11.r169.gc653eaa-1`), which installs the AVD bridge as `v4l2_request_drv_video.so` and aliases it only as `asahi_drv_video.so`. No driver is found.
- **Aurora's package has the alias:** `libva-v4l2-request-avd 1.3.r11-1` (alarm-aurora `packages/libva-v4l2-request-avd`) adds `aurora_drv_video.so` ("Aurora kernels name the AGX render node driver 'aurora'"). Its source, omacom/libva-v4l2_request `4f60c51`, is the merge of Omarchy's `c653eaa` and nothing else (`compare` reports `c653eaa` one commit behind, with no file changed), so the source tree is the same. The recipe differs: Aurora's builds with `arch-meson` and every codec (H.264, HEVC, VP9, AV1) enabled explicitly, carries its own test patch (`0001-offline-test-portability.patch`, where Omarchy's has `package-tests.patch`), and depends only on `glibc libdrm libva`, where Omarchy's pins `libva>=2.24 libva<3` and rebuilds on a libva driver-ABI change. A libva major bump would not hold Aurora's back. The two packages have different names, declare no conflict, and both ship `v4l2_request_drv_video.so` and `asahi_drv_video.so`.
- **mpv needs nothing else:** omarchy-mac's `/usr/share/omarchy-mac/mpv/mpv.conf` already sets `hwdec=vaapi-copy` for H.264, HEVC and VP9.
- **In the build:** `tools/derive-j616c-image` removes Omarchy's `libva-v4l2_request-avd` (`pacman -Rdd`, as with `alsa-utils`), installs `aurora/libva-v4l2-request-avd`, pinned at `1.3.r11-1`, and fails unless `aurora_drv_video.so` links to `v4l2_request_drv_video.so`. The final `pacman -Dk` catches anything that needed Omarchy's package by name.
- **Upstream already has the fix** for Omarchy's package, so this repo carries no patch: [omacom/omarchy-pkgs#2375](https://github.com/omacom/omarchy-pkgs/pull/2375) (open since 2026-11-09, unreviewed) adds the same alias, found on an M5 Max; [#3025](https://github.com/omacom/omarchy-pkgs/pull/3025) (draft, the edge move to 7.3) ships it as `libva-v4l2_request-avd -2`. Once Omarchy ships the alias, the swap can go and the image keeps Omarchy's package.
- **Known limitation, until Omarchy ships the alias:** Aurora's package doesn't provide `libva-v4l2_request-avd`, which Omarchy's Apple package list (`install/omarchy-aarch64-apple.packages`) names. `omarchy-reinstall` (via `omarchy-reinstall-pkgs`) ends with `pacman -Syu --needed` over that list, so it would pull Omarchy's package back, hit the files Aurora's owns (`v4l2_request_drv_video.so`, `asahi_drv_video.so`) and stop the whole transaction: `--ask 4` answers declared conflicts (`ALPM_QUESTION_CONFLICT_PKG`), not file conflicts. But `omarchy-reinstall` is unsafe on this image regardless: it first runs `omarchy-refresh-pacman edge`, which copies Omarchy's template over `/etc/pacman.conf` (keeping `pacman.conf.bak`) and runs `pacman -Syyuu`. The template (`default/pacman/aarch64-apple/pacman-edge.conf`) has no `[aurora]` and no `IgnorePkg = m1n1-aurora`, and the derivation installs no `pre-refresh-pacman` hook, so the image's boot chain and Mesa would be synced to Omarchy's. That hazard is OMS-29. A plain `omarchy update` runs neither script, and there `[aurora]` stays first. Not seen on the Mac.
- **Confirmed on the acceptance install, read-only** (2026-11-19, over SSH, nothing installed): `linux-aurora` `7.3.0-1-40-ARCH`, `libva 2.24.1-1`, Omarchy's `libva-v4l2_request-avd 1.3.r11.r169.gc653eaa-1`, `mpv 1:0.41.0-7`. `/sys/class/drm/renderD128/device/uevent` has `DRIVER=aurora`; `/usr/lib/dri` holds only `v4l2_request_drv_video.so` and `asahi_drv_video.so`. The decoder is `/dev/video12` (`avd`), and the logged-in owner has an ACL on it. On 10 s 1080p30 test clips made with ffmpeg (`testsrc2`, libx264 and libx265), `mpv --no-config --hwdec=vaapi-copy --vo=null --frames=300`:
  - as installed: `libva: Trying to open /usr/lib/dri/aurora_drv_video.so`, `va_openDriver() returns -1`, `Failed to initialize VAAPI: unknown libva error`, `Using software decoding`. CPU time 1.16 s user (H.264) and 1.31 s (HEVC);
  - with `LIBVA_DRIVER_NAME=v4l2_request`: `va_openDriver() returns 0`, `Using hardware decoding (vaapi-copy)`, frames in `nv12`. CPU time 0.12 s user (H.264) and 0.13 s (HEVC), about a tenth.
- **The swap, by hand on the acceptance install** (Allan, 2026-11-19 16:02, the same two commands as the derivation): `pacman -Rdd libva-v4l2_request-avd` then `pacman -S aurora/libva-v4l2-request-avd`, which installed `1.3.r11-1`. `/usr/lib/dri` now has `aurora_drv_video.so` and `asahi_drv_video.so`, both linking to `v4l2_request_drv_video.so`, all three owned by Aurora's package; `pacman -Dk` reports no errors. With no `LIBVA_DRIVER_NAME` and the system `mpv.conf`, on 1080p30 clips: H.264, HEVC and VP9 each `Trying to open /usr/lib/dri/aurora_drv_video.so`, `va_openDriver() returns 0`, `Using hardware decoding (vaapi-copy)`, at 0.11 s CPU user for 300 frames. `ffmpeg -hwaccel vaapi` on the H.264 clip: `decoding h264 via /dev/video12 [avd]`, NV12 capture, completes. Undo: `pacman -Rdd libva-v4l2-request-avd`, then `pacman -U` Omarchy's package from the cache.
- **The derivation with this change** (2026-11-19, on the Mac's macOS side, Lima VM `omarchy-builder`, the branch at `29e31a2` copied to `work/oms4-src-29e31a2`, the same inputs as 9.34: the 2026-11-13 edge payload, the OMS-24 Recovery app, the pinned Stage 2 `46fd25ed…`; output `~/work/j616c-out-oms4`): every `AURORA_PINS` entry still matched `[aurora]`. `pacman.log` shows `removing libva-v4l2_request-avd` then `installing libva-v4l2-request-avd`; the alias check and `pacman -Dk` passed; `versions.txt` lists `libva-v4l2-request-avd 1.3.r11-1` and is otherwise the same as OMS-24's, as is `pacnew.txt`. Done in 228 s; payload 4,018,132,381 bytes, sha256 `041a381b6f04ecc9655e6d7cfa497026997c8d875383a120eaec49c66b68fa02`. Not packaged into an installer: nothing else changed, so OMS-24's package stays the one to install from.
- **On screen** (Allan, 2026-11-20, back in Omarchy after the build): Big Buck Bunny from YouTube, H.264 at up to 1080p and VP9 at up to 2160p (YouTube serves both in mp4), with audio merged in, played in mpv with the system `mpv.conf`, checking mpv's stats (`i`) for `hwdec: vaapi-copy`, the picture, seeking and sync. Allan's verdict: "working perfectly". Not covered: a 10-bit HEVC clip.
- **Still to do:** re-run `omarchy-m-test`'s `video.*` checks and decode benchmarks when the tool is next installed (it isn't on the acceptance install). Browsers stay on software decode by Omarchy's choice: omarchy-mac-setup-user turns off Chromium's `AcceleratedVideoDecoder` (green frames on some streams).

### 9.48 The lock screen shows Touch ID matching (OMS-36, 2026-11-20)
- **The observation** (Allan, 2026-11-20, soak test): on the lock screen, a touch of the sensor unlocks after a pause, and nothing on screen says the touch was taken. "It would be a nice touch for UX" to animate it.
- **Where the lock screen is.** Omarchy 4 (`4.0.0.alpha` on dev-machine-01; the Mac has the same `omarchy-lock-fingerprint` and `omarchy-lock-password` PAM stacks and `quickshell`, and no hyprlock) locks with omarchy-shell's Quickshell lock plugin, `shell/plugins/lock` in omacom/omarchy. Its fingerprint path is a PAM context on `omarchy-lock-fingerprint`, which is `pam_fprintd`, and pam_fprintd sends only the opening prompt and the verdict: nothing when the finger lands. The lock view draws a static fingerprint icon, and only the password path has a "Checking…" state.
- **The signal exists.** Aurora's libfprint driver (`aurora-apple-sep.patch` in omacom/omarchy-pkgs at #2737's `2f4d1968`, the build on the Mac) reports `FP_FINGER_STATUS_PRESENT` from every verify poll while the enclave's guidance is "hold still", and `NONE` when the operation ends. fprintd publishes that as the `finger-present` property of its device, and hyprlock already switches its prompt to "Scanning fingerprint" on exactly that property. Quickshell has no D-Bus module (only `DBusMenu`, PAM, Polkit and the like), so the shell reads it through `gdbus monitor --system --dest net.reactivated.Fprint`, from GLib, which Quickshell depends on. Checked here on the session bus with a name of my own: a `PropertiesChanged` with `{'finger-present': <true>}` reached the pipe within 1 ms of being emitted (gdbus flushes each line), and a monitor started before the name had an owner kept running and printed the signal once the name was owned, which is what fprintd's 30 s idle exit needs.
- **The change** is `patches/omarchy-lock-fingerprint-scanning.patch`, on omacom/omarchy `b20d787` (quattro, 2026-11-19); `patches/README.md` has its base, how to test it, and the hand trial. The service runs the monitor while locked with a reader enrolled and the displays on (`fingerprintMonitoring`), and sets `fingerprintScanning` on a finger reported during the lock's own attempt; the finger leaving, the attempt settling, an unlock, a blank or a 5 s bound clears it. The view shows the existing "Checking…" string (no new key across the 54 translations) and pulses the icon's opacity between 1 and 0.3 at 420 ms a leg, off under `omarchy toggle animations` (`Style.reduceMotion`), where the icon's brighter colour stands alone. The preview lock never scans.
- **Tests**, run here on dev-machine-01 under Hyprland, grow the area's three existing files, as omarchy's AGENTS.md asks (a first version added a file of its own; omarchy's review bot pointed at the rule): `lock-fingerprint-retry-test.sh` gets the node checks on the line parser and the bound; `lock-fingerprint-service-test.sh` runs a second fixture, `lock-fingerprint-scan`, on the service and its monitor process, with a `printf` standing in for gdbus so the line travels through the process's own parser; `lock-fingerprint-indicator-test.sh`'s fixture checks the view, with animations on and off, with the reader crossed out, and the icon's reset after the pulse has run a few frames. All three and `motion-test.sh` pass. Three things the fixture learned: Quickshell reports a `Process` stopped only once the child has exited, so the fixture reads the stop from the service's rule; an `on opacity` animation isn't in its item's `data` list, so the pulse is a plain child animation with explicit targets; and a new lock service asks `fprintd-list` about enrolment on creation, whose answer lands in the event loop and settles any attempt, so the stand-in line is sent only once that has landed.
- **What the feedback covers** is the driver's call, not the shell's: the scan lasts while fprintd reports the finger. Aurora's driver reports `PRESENT` only while the enclave's guidance is "hold still" and the operation is pending or in progress, so if the guidance changes once the capture is in and before the match returns, the pulse ends before the verdict and covers only part of the pause. The terminal poll reports `NONE` just before the verdict, so the `<false>` line and `VerifyStatus` land together when the guidance held through the match: the measurement below shows the coverage as the gap between those two lines, near zero when the pulse ran to the verdict. Two limits by design: the watch reports changes, so a finger that lands while the displays are off (the watch is stopped then) shows no scan on the wake, though its verdict still comes; and if gdbus dies mid-lock nothing restarts it, the lock works as before, and the service logs `fingerprint-monitor-exited`.
- **Not yet on the Mac.** It was unreachable over Tailscale through the afternoon (every SSH attempt timed out), so nothing was copied and the real delay is unmeasured. First the measurement, read-only, at the Mac's own seat, unlocked (`fprintd-verify` needs polkit, so not over SSH); the monitor ends itself after 20 s:
  ```
  timeout 20 gdbus monitor --system --dest net.reactivated.Fprint | while IFS= read -r l; do printf '%s %s\n' "$(date +%T.%3N)" "$l"; done &
  sleep 1; fprintd-verify; wait
  ```
  Expected: a `PropertiesChanged` line with `'finger-present': <true>` when the finger lands, then `VerifyStatus ('verify-match', true)` and a `'finger-present': <false>` line within the same millisecond, in either order. The gap from `<true>` to the verdict is the enclave's match time; the gap from `<false>` to the verdict is what the pulse misses, near zero when the guidance held through the match. While the Mac is locked, `pgrep -af 'gdbus monitor'` over SSH should list exactly one `gdbus monitor --system --dest net.reactivated.Fprint`.
- **Measured** (Allan, 2026-11-20 08:49 at the Mac's seat, unlocked, `fprintd-verify` on the enrolled right index finger): `finger-needed: true` at the verify start (08:48:59.095), then at 08:49:00.606 one change carrying both `'finger-needed': <false>, 'finger-present': <true>` as the finger landed, then `VerifyStatus ('verify-match', true)` and `'finger-present': <false>` both at 08:49:01.446. So the enclave's match takes **840 ms** on this Mac, the pause Allan feels, and the driver holds the finger reported until the verdict: the pulse covers all of it. The bundled line is the shape the parser sees on Touch ID; it is now a case in the test. Next: steps 2 and 3 of the trial above.
- **Where Omarchy is on the Mac.** Not `~/.local/share/omarchy` as on dev-machine-01 (a `omarchy dev link` checkout): the image installs the `omarchy-dev` package, `4.0.0.r8083.gb20d787-1` on the Mac, at `/usr/share/omarchy` (`OMARCHY_PATH` in the user manager's environment), root-owned. That package is built from omacom/omarchy `b20d787`, the patch's own base, and the three lock plugin files there hash as that commit's (read over SSH, 2026-11-20; the Mac is `dev-machine-mac-2` now):
  ```
  6684762de3e3b88445a165344a9093e8faedb0647137199f16ffd1861db6f87c  FingerprintModel.js
  e5ec598e4dfafc0c6acb3ab8de1c3be810437ae943f6888fdcf1f92a6400876a  LockView.qml
  cf9da581ab749194d44d5f7f73dc028704373f59dd6b131a90b9c07419fed7c9  Service.qml
  ```
  The next `omarchy-dev` upgrade puts the package's files back.
- **The trial** writes three package-owned files under `/usr/share/omarchy` (no disk, ESP or boot policy), so with Allan's approval: the backup, the patch's `shell/plugins/lock` part applied over the installed copy (`git apply` works outside a repository; rehearsed here on a copy of the installed files), and the shell restarted, from an unlocked session at the Mac's seat. Both `git apply` calls print nothing when it applies; `omarchy-restart-shell` prints nothing and the bar goes and comes back:
  ```
  mkdir -p ~/oms36-lock-backup && sudo cp -a /usr/share/omarchy/shell/plugins/lock/{FingerprintModel.js,LockView.qml,Service.qml} ~/oms36-lock-backup/
  curl -fsSLo /tmp/oms36.patch https://raw.githubusercontent.com/allanclempe/omarchy-m4/main/patches/omarchy-lock-fingerprint-scanning.patch
  cd /usr/share/omarchy && sudo git apply --check --include='shell/plugins/lock/*' /tmp/oms36.patch && sudo git apply --include='shell/plugins/lock/*' /tmp/oms36.patch && omarchy-restart-shell
  ```
  (Before the pull request merges, the branch's copy is at `.../omarchy-m4/oms-36-lock-fingerprint-scanning/patches/...`.) Then lock (Super + Ctrl + L) and touch the sensor: the field should say "Checking…" and the icon breathe until the unlock. The way back, from an unlocked session, either the backup or the package:
  ```
  sudo cp -a ~/oms36-lock-backup/* /usr/share/omarchy/shell/plugins/lock/ && omarchy-restart-shell
  sudo pacman -S omarchy-dev && omarchy-restart-shell
  ```
- **Tried on the Mac** (Allan, 2026-11-20, about 10:37): the trial block above applied as written (`sudo git apply` over the package's files, `omarchy-restart-shell`), then lock and touch. Allan: "looking fantastic." Read over SSH afterwards, unlocked: `Service.qml` on the Mac hashes as the patched file in the checkout (`66abe2e3…`); the user journal for the session has the lock's `secure=false` and `unlocked` lines and no `fingerprint-monitor-exited` or `fingerprint-scan-timeout`, so the watch lived through the lock and every scan ended with its verdict; no `gdbus monitor` runs while unlocked. The hand copy stays on the Mac until the next `omarchy-dev` upgrade puts the package's files back; it isn't a build fix (the table in AGENTS.md doesn't list it), since the shell comes from Omarchy.
- **Sent upstream** (Allan's go-ahead, 2026-11-20): [omacom/omarchy#19537](https://github.com/omacom/omarchy/pull/19537), "Show the lock screen reacting the moment the fingerprint reader is touched", one commit from the fork `allanclempe/omarchy`, branch `lock-fingerprint-scanning`, against `quattro`. It's framed as Allan asked: Touch ID on the lock screen feels unresponsive, and this is a proposal to react the moment the sensor is touched. The body follows omarchy's template (what changes, verification, screenshots); `test/shell.d/motion-test.sh` passes, as the motion rules (`agents/skills/motion.md`) ask. Its Screenshots section waits on a short recording of the Mac's lock screen, which omarchy's CI flags when missing. omarchy's review bot (Greptile) raised three points within minutes: the pulse's 420 ms legs against the motion guide's 300 ms (answered: that limit is for transitions, and the Tailscale panel's connecting pulse loops at the same 420 ms with the same easing; kept), a new test file against AGENTS.md's rule to extend the area's files (right; folded in, as a second commit on the pull request), and an opacity-reset check that stopped the pulse before a frame could fade the icon (right; the check now waits 160 ms with animations on). No human review yet. This isn't a J616c build change: the shell comes from Omarchy, and the pulse serves every reader whose libfprint driver reports finger status.

### 9.49 A rejected finger shows red on the lock screen (OMS-36, 2026-11-21)
- **Upstream review** of omacom/omarchy#19537 (9.48): Scott Jones approved it on 2026-11-20 after running the lock tests and breaking each piece in turn, then tried it by hand on his 14-inch M4 Pro (J616s, Omarchy's 7.3 edge kernel): "Checking..." shows the moment the finger touches, the pulse "makes it feel like something is actually happening". He flagged one coordination point: omacom/omarchy#19336 (satchlj, "Resume lock fingerprint on compositor input activity", open, unreviewed) rewrites `lock-fingerprint-service-test.sh` into a node harness that lifts seven functions out of `Service.qml` by name, and since `pauseFingerprint` now calls `clearFingerprintScan`, the two merged throw `ReferenceError: clearFingerprintScan is not defined`. The fix is two lines in that harness (`clearFingerprintScan` in its function list, `fingerprintScanTimer: timer()` in its state), for whichever lands second; answered on the pull request. With this section's change the harness would also need `clearFingerprintReject` and `fingerprintRejectTimer: timer()`.
- **Scott's idea**, optional and not a blocker: show red on a failure. The icon already goes red once the reader is unreachable, but a single wrong finger goes quietly back to waiting, since `pam_fprintd` retries on its own (three tries by default) and only its final failure reaches the lock. Allan: "I thought about that but I think would be good to implement." Done here first, for the Mac trial, before it goes to the pull request.
- **How a rejection is known.** fprintd announces every verdict as the `VerifyStatus (result, done)` signal on the device, which the same gdbus watch already prints (9.48's trace has `VerifyStatus ('verify-match', true)`); a wrong finger is `'verify-no-match'`, `done` true on pam_fprintd's last try and false before. The PAM conversation can't tell it apart: pam_fprintd sends "Failed to match fingerprint" as an error message, but so are "retry scan", "finger not centred" and "swipe too short", all translated. So `FingerprintModel.parseVerifyStatus(line)` reads the result's name off the line, and the service sets `fingerprintRejected` on `verify-no-match`, whatever the attempt's state (the last try's PAM failure can settle the attempt before its verdict's line is read), bounded by `fingerprintRejectTimer` at `REJECT_SHOW_MS` 1200 ms. The next finger landing, an unlock's reset, a blank, or the timer ends it; the finger leaving doesn't, since it leaves in the same millisecond as the verdict.
- **In the view** the icon turns `lock.text-error` red for that moment (the colour already used for an unreachable reader) and dips once, opacity 1 → 0.3 in 120 ms and back in 240 ms, `Easing.OutCubic`, through `Style.duration`, so under `omarchy toggle animations` the red alone shows. A new scan cuts the dip short and the breath takes over, drawn whole. The field's prompt is left alone: the icon is the reader's, the field the password's.
- **Tests**, in the same three files: `lock-fingerprint-retry-test.sh` parses the match, no-match (done and retrying), retry-scan and finger-selected lines and bounds `REJECT_SHOW_MS` under the scan bound; the `lock-fingerprint-scan` fixture checks a match and a retry show nothing, a rejection shows under its bound whether or not the attempt is still running, the finger leaving keeps it, and the moment passing, the next finger, a reset and a blank end it; the indicator fixture checks the red with animations off and no dip, the prompt untouched, and with animations on, after the breath's own check, a rejection dips the icon, a new scan cuts the dip short, and both end with the icon whole. All pass here, with `motion-test.sh`. The patch is regenerated from three commits on the `lock-fingerprint-scanning` branch of the fork; the third is local until the Mac trial passes.
- **The trial on the Mac**, from an unlocked session at its seat, with Allan's approval as in 9.48 (the same three package-owned files; the backup from 9.48 is still the way back). The Mac runs 9.48's version of the files, so the backup goes back first, then the branch's patch:
  ```
  sudo cp -a ~/oms36-lock-backup/* /usr/share/omarchy/shell/plugins/lock/
  curl -fsSLo /tmp/oms36.patch https://raw.githubusercontent.com/allanclempe/omarchy-m4/oms-36-lock-fingerprint-scanning/patches/omarchy-lock-fingerprint-scanning.patch
  cd /usr/share/omarchy && sudo git apply --check --include='shell/plugins/lock/*' /tmp/oms36.patch && sudo git apply --include='shell/plugins/lock/*' /tmp/oms36.patch && omarchy-restart-shell
  ```
  Both `git apply` calls print nothing; the bar goes and comes back. Then Super + Ctrl + L and a finger that isn't enrolled: the icon should breathe while the enclave matches, then turn red and dip once, and rest again after about a second; the enrolled finger then breathes and unlocks. Three wrong fingers in a row end pam_fprintd's attempt, which the lock retries after 250 ms as before; the third rejection should show like the first two.
- **First trial on the Mac** (Allan, 2026-11-21, about 15:06): "couldn't see the red icon, potentially too fast flashing", and after several wrong fingers "omarchy says the reader is not available anymore". The user journal shows each lock going `fingerprint-unreached` to `fingerprint-unavailable: streak=3` within three seconds; the kernel journal shows why. Two separate things:
  - **The red was never seen** because pam_fprintd retries at once after a no-match, and a finger left on the reader is matched again within milliseconds: the new verify reported the finger present, and the service cleared the rejection for the new scan. Fixed: a rejection now holds its 1.2 s whatever lands next, and holds the breath with it (the breath's `running` also needs `!fingerprintRejected`); the breath resumes once the moment passes. The service fixture now checks a finger landing keeps the rejection showing, and the indicator fixture that a new scan leaves the dip to finish and the breath waits for the rejection's moment. Not yet tried again on the Mac.
  - **"Reader unavailable" is the Secure Enclave's own lockout.** `apple_sep` at 15:06:57: "lock state of user 1000 is 0x0044 (lockout set: biometry-lockout identification-lockout)", "the enclave stopped matching after 5 failed attempts (MATCH_RESULT answered status 0x1); Touch ID is locked until a password authentication", "lockout record saved (SAVE_LOCKOUT)", and `/var/lib/aurora-sep-touchid-lockout.bin` (16 bytes) written then. Every verify since fails at once (`fprintd: Device reported an error during verify: verification failed, driver status 0x8`), pam_fprintd returns an error, the lock's unreached streak climbs, and the notice says the reader is unavailable. Typing the password doesn't clear it: on macOS the password re-arms Touch ID, and on this Mac nothing hands the password to the enclave. That is **OMS-40**: Aurora's `aurora-touchid-rearm 1-5` (a `pam_aurora_touchid.so` after `pam_unix`, a root helper on `/run/aurora-touchid-rearm.sock` that checks the caller and the password and calls `SEP_BIO_REARM` on `/dev/sep-bio-rearm`, which the Mac's kernel has) does exactly that, and Omarchy's Touch ID path doesn't install it; Omarchy's `libfprint-git` build also reports the lockout as a generic error where Aurora's reports `FP_DEVICE_ERROR_LOCKED_OUT`, so pam_fprintd never says "use your password". The lockout record persists across reboots by design, so the Mac's Touch ID stays locked until the re-arm is in place and Allan authenticates with his password through a stack that has the module. Read-only on the Mac: the package downloaded to `/tmp/oms36-rearm`, nothing installed.
  - The hand trial itself drove the lockout: five rejections come quickly when the finger stays on the reader through pam_fprintd's three tries and the lock's 250 ms retry. On macOS the same five misses lock Touch ID too; the difference is only the way back.
- **The re-arm, by hand on the Mac** (Allan, 2026-11-21, 16:02, the block from OMS-40's first step): `aurora-touchid-rearm 1-5` installed from `[aurora]`, `-auth optional pam_aurora_touchid.so` added after the last auth line of `/etc/pam.d/system-auth` and `/etc/pam.d/omarchy-lock-password` (backups in `~/oms40-pam-backup`), the socket active, then `sudo -k && sudo true` with the password. The helper's journal: "Touch ID re-armed after the password of clempe (5 failed matches before it)". At 16:36 a lock-screen password unlock logged "noted a password authentication of clempe for Touch ID", so the lock's own stack reaches the helper too. Touch ID matched again after that. Two reboots since (19:26 and 20:29) each logged, from `aurora-touchid-boot.service`, "no Touch ID re-arm node (/dev/sep-bio-rearm); nothing to require": on Omarchy's path `apple_sep` isn't up when that unit runs (it orders after Aurora's `aurora-sep-ready.service`, which Omarchy's path doesn't have), so the "password after boot" default never applies and Touch ID works from the first login. Harmless; for OMS-40 to settle (order the unit after whatever loads `apple_sep` on Omarchy's path, or set `require_password_after_boot = no` and say so).
- **The red retest** (2026-11-22): the three lock plugin files on the Mac hash as the checkout at `1749b5e` (`d844064b…`, `2174f73a…`, `0e7ccb14…`), so the hold fix is on; a second run of the apply line failed on files already patched, which is that line working, not failing. Result pending.

### 9.50 The lock's display blanks under the finger; a finger now holds it (OMS-36, 2026-11-22)
- **The rejection's red, retested** (Allan, 2026-11-22 18:22 and 18:24): the icon dips on a wrong finger but stays white. A read-only capture on the Mac showed both `verify-no-match` lines reaching the bus and the lock's watch running while locked, so the rejected flag was set. The colour is the theme's: Tokyo Night, the only one of Omarchy's 23 themes with its own lock palette (`themes/tokyo-night/shell.lock.toml`), sets every lock colour, `text-error` included, to `#a9b1d6`, a monochrome lock on purpose; every other theme gets `{{ red }}` from `default/themed/shell.toml.tpl`. The same is true of the existing "reader unavailable" icon there. Allan: leave it.
- **The display turns off while unlocking** (Allan, same day). The lock's idle blank (`idleBlankTimer`, 5 s) restarts on every key, click and pointer move, and stops only for a password check. A finger on the reader restarted nothing: pam_fprintd tells the shell nothing when it lands, and the scan state wasn't wired to the countdown. So a touch near the end of the 5 s blanked the panel during the 840 ms match, and nothing held it for the retry after a miss.
- **The fix**, a fifth commit on the fork branch (local until the Mac trial): `fingerprintHoldsDisplay` (scanning or the rejection's moment) stops the countdown as a password check does; when it ends, a fresh 5 s run-up starts, unless the lock is gone, the displays are already off, or a password check holds them. The blank's own trigger also refuses while it holds. The `lock-fingerprint-scan` fixture checks the hold, its end on lift and after a rejection's moment, and that nothing arms on a blank or an unlock, without letting the blank fire (it would drive the test machine's displays). The three fingerprint tests and `motion-test.sh` pass.
- **Not done: a touch on a dark panel doesn't wake it.** Blanking stops the gdbus watch (`fingerprintMonitoring` needs `!fingerprintPaused`), so a finger on a dark panel is never seen; a key or the pointer wakes it. Keeping the watch running while blank is a separate change.
- **The trial on the Mac**, as 9.49's: the backup back, the branch's patch on, the shell restarted (the block in 9.49 applies unchanged, since the patch is regenerated at the same URL). Then lock, wait about 4 s, and rest a finger on the sensor: the panel should stay on through the match and for 5 s after a lift.
- **Tried on the Mac** (Allan, 2026-11-22): the patch with all five commits applied as above; the panel stays on through a touch. Allan: "looking good." Next, the review of this work, then the three new commits go to omacom/omarchy#19537.
- **The review of the three new commits** found no bug in the blank hold and six things fixed in a sixth commit on the fork branch, `051e958`, local like the three before it:
  - a rejection landing while the last one's red was still up changed no property, so it got no dip: with the finger left on the reader the rejections come about 0.9 s apart, inside the 1.2 s window. A `fingerprintRejectCount` now starts each dip; the flag still drives the red and both holds;
  - the breath stopping for a rejection could draw the icon whole before the dip started, a one-frame flash; the breath's reset now waits while a rejection shows;
  - the blank trigger's refusal under a finger was untested, since nothing let the countdown fire; the fixture now swaps the blank's command for `true` first, fires it under a finger and with nothing holding it, and checks a hold ending during a password check arms nothing. Two checks that passed with their code removed are reordered, and three comments that still said the next scan ends a rejection are reworded. Removing the trigger's gate or the dip's handler now fails the tests (tried);
  - the README row, its paragraph and the AGENTS.md bullet now mention the blank hold, and AGENTS.md's hand-fix table has a row for 9.49's OMS-40 re-arm, not in the build yet.
  Left for Allan: a hold ending inside a resume's 15 s grace re-arms the 5 s idle run-up; a finger on the reader means the panel is lit and someone is at it.
- **The Mac block, whole, read-only first** (the review: 9.50 pointed at 9.49's, which started with a write). From an unlocked session at the Mac's seat:
  ```
  sha256sum ~/oms36-lock-backup/{FingerprintModel.js,LockView.qml,Service.qml} | cut -c1-16
  ```
  Expected `6684762de3e3b884`, `e5ec598e4dfafc0c`, `cf9da581ab749194`, upstream `b20d787`'s files, so the backup is a clean base. Then:
  ```
  sudo cp -a ~/oms36-lock-backup/* /usr/share/omarchy/shell/plugins/lock/
  curl -fsSLo /tmp/oms36.patch https://raw.githubusercontent.com/allanclempe/omarchy-m4/oms-36-lock-fingerprint-scanning/patches/omarchy-lock-fingerprint-scanning.patch
  cd /usr/share/omarchy && sudo git apply --check --include='shell/plugins/lock/*' /tmp/oms36.patch && sudo git apply --include='shell/plugins/lock/*' /tmp/oms36.patch && sha256sum shell/plugins/lock/{FingerprintModel.js,LockView.qml,Service.qml} | cut -c1-16 && omarchy-restart-shell
  ```
  Expected: nothing from either `git apply`, then `ed629671f8c89cd8`, `92059f570c21d4b4`, `7869fa4225bf5bda`, and the bar goes and comes back. The way back is the first `cp` alone, then `omarchy-restart-shell`.

### 9.51 Marcelo's review of #19537: the rejection from the lock's own PAM, and late monitor lines gated (OMS-36, 2026-11-23)
- **The review** (maralcbr, 2026-11-22, on `e2a7b4c`, no blockers): (1) a no-match can leave "Checking…" up on a reader that keeps `finger-present` true while the finger rests; end the scan on pam_fprintd's error message in `fingerprintPam.onPamMessage` rather than parsing `VerifyStatus`, since the monitor sees every claimant's signals; (2) a `true` line already in gdbus's pipe when a blank stops the watch can restart the scan, so gate it on `fingerprintMonitoring` too; and two test nits: stub `gdbus` so the scan fixture stays off the host's system bus, and move the wiring check on events, not two fixed 400 ms waits.
- **What pam_fprintd sends** (fprintd `v1.94.4`, `pam/pam_fprintd.c`): a no-match as `send_err_msg("Failed to match fingerprint")` before `VerifyStop` and the next try, the last try included, so it lands before the attempt completes. The reader's asks to scan again (`verify-retry-scan`, swipe too short, not centred, remove and retry) are error messages too; the timeout is an info message. The text is translated, so the lock doesn't read it: any error message in the fingerprint conversation ends the scan and shows the red. A retry showing red is taken as right: the touch didn't take.
- **The change**, a seventh commit on the fork branch, `bf51c2a` `Show a rejection from the lock's own PAM conversation, and gate late monitor lines` (local, not on the PR yet): `noteFingerprintRejected()` from `onPamMessage` on `messageIsError`, logged as `fingerprint-rejected`, clears the scan and shows the rejection unless the lock is gone or the displays are off; the monitor now reads only `finger-present`, and `parseVerifyStatus` with its tests is gone. The race 13cf167 worked around (the last try's verdict line read after the attempt ended) can't happen on this path. The scan fixture checks a rejection ending the scan with the finger still reported, a finger line after a blank starting nothing, and a rejection while dark or unlocked showing nothing. The runner stubs `gdbus` (prints the monitor's header, then waits for the shell), and the wiring check starts on the enrolment probe's exit and passes on `fingerprintScanningChanged`, with a 5 s timeout as the failure path. The three fingerprint tests pass on dev-machine-01; removing the gate, the scan clear, the dark-panel guard or the parser's hookup each fails them (tried). The `onPamMessage` hookup itself has no fixture (`messageIsError` can't be faked from QML), so the Mac trial checks it.
- **The trial on the Mac**, read-only first, from an unlocked session at the Mac's seat:
  ```
  sha256sum ~/oms36-lock-backup/{FingerprintModel.js,LockView.qml,Service.qml} | cut -c1-16
  ```
  Expected `6684762de3e3b884`, `e5ec598e4dfafc0c`, `cf9da581ab749194`. Then:
  ```
  sudo cp -a ~/oms36-lock-backup/* /usr/share/omarchy/shell/plugins/lock/
  curl -fsSLo /tmp/oms36.patch https://raw.githubusercontent.com/allanclempe/omarchy-m4/oms-36-lock-fingerprint-scanning/patches/omarchy-lock-fingerprint-scanning.patch
  cd /usr/share/omarchy && sudo git apply --check --include='shell/plugins/lock/*' /tmp/oms36.patch && sudo git apply --include='shell/plugins/lock/*' /tmp/oms36.patch && sha256sum shell/plugins/lock/{FingerprintModel.js,LockView.qml,Service.qml} | cut -c1-16 && omarchy-restart-shell
  ```
  Expected: nothing from either `git apply`, then `62c2c61c83edd20f`, `92059f570c21d4b4`, `50c1f1430cff89d3`, and the bar goes and comes back. The way back is the first `cp` alone, then `omarchy-restart-shell`.
  Then lock and: a wrong finger, lifted; a wrong finger left on the reader for two rejections; the right finger. Each rejection should turn the icon red and dip it, and the pulse should stop at the rejection though the finger is still down. With the wrong finger left down, watch whether the panel stays lit: the rejection now ends the scan, so the display hold lasts the rejection's 1.2 s, and only a new `finger-present: true` (Touch ID sends one per match) starts the next scan and hold. Afterwards, unlocked (read-only, works over SSH too):
  ```
  journalctl --user -b --since "-10 min" --no-pager | grep "omarchy lock" | grep -E "fingerprint|unlocked"
  ```
  Expected: at least one `fingerprint-rejected` line per wrong finger (a reader's ask to scan again logs one too), then `unlocked`.
- **The review of this round** found nothing blocking. Fixed in an eighth commit on the fork branch, `4861571`: the rejection is set before the scan ends, so the display hold and the pulse's reset never see a moment with neither; a fixture that throws after the wiring check started ends it once, through its own path; and the `gdbus` stub's comment says it is insurance, since no fixture runs a locked service long enough to spawn it (tried: a stub that leaves a mark never ran, and neither did the real `gdbus` before). Also the trial's expected log (at least one line per wrong finger) and AGENTS.md's range. Left for Allan: a wrong finger left resting ends its scan and its display hold at the rejection, which is what the review asked for; the trial above watches whether the panel blanks under it.
- **Tried on the Mac** (Allan, 2026-11-23, now `dev-machine-mac-2`): the backup's hashes as expected, the patch applied, the installed files `62c2c61c83edd20f`, `92059f570c21d4b4`, `50c1f1430cff89d3`, and the shell restarted at 09:24:59. Two locks: one wrong finger then the right one (`fingerprint-rejected` 09:25:08, `unlocked` 09:25:11), and two wrong fingers then the right one (`fingerprint-rejected` 09:25:22 and 09:25:25, `unlocked` 09:25:36). Quickshell's PAM subprocess logs each no-match as `Relaying pam message: "Failed to match fingerprint" echo: 1 error: 1`, followed by pam_fprintd's prompt as a non-error (`error: 0`), so on Touch ID one wrong finger gives one rejection and the retry prompt shows no red. No new warning from the lock: the two `contentItem` binding warnings at `Service.qml:575-576` are upstream's own lines (503-504 at `b20d787`), 50 of them this boot. Allan: "looks like is working well." The resting-finger case (the hold ending at the rejection) is kept, as the review recommended.

### 9.52 `sudo` over SSH waits on Touch ID no one can touch (OMS-35, 2026-11-20)
- Merged as 9.50 in #25, while OMS-36's 9.48 to 9.51 were on their unmerged branch; renumbered 9.52 when the two met, since OMS-36's numbers were already cited in AGENTS.md, `patches/README.md` and its PR.
- **The ask** (Allan, 2026-11-20): with Touch ID on (OMS-28), `sudo` over SSH sits on the fingerprint prompt, and nobody is at the Mac to touch the sensor. The prompt should say how to skip to the password, something like "[Enter to type password]".
- **Where the prompt comes from:** Omarchy's own fingerprint setup, not omarchy-mac. `omarchy-setup-security-fingerprint` (Omarchy 4.5.0 on dev-machine-01; the same script on basecamp/omarchy master `b20d7876`) puts `auth sufficient pam_fprintd.so` at the top of `/etc/pam.d/sudo` and `/etc/pam.d/polkit-1`, behind a `pam_exec` gate, `/usr/bin/omarchy-hw-laptop-closed` with `[success=1 default=ignore]`, that skips it while the lid is shut (migration `1784818437.sh` added the gate to older setups). omarchy-mac's four Touch ID scripts touch no PAM file. The lock screen has its own stack (`omarchy-lock-fingerprint`), not involved.
- **Why Enter can't skip it:** pam_fprintd (fprintd master, `pam/pam_fprintd.c`) takes two options, `timeout=` (default 30 s, minimum 1) and `max-tries=` (default 3). It only sends PAM text messages ("Place your finger on …", "Verification timed out", "Failed to match fingerprint") and never reads the keyboard. A newline typed while it waits stays in the tty's input and is read as an empty password once the password prompt comes, costing a try. A real "press Enter to type your password" means a helper in place of pam_fprintd that races `fprintd-verify` against the tty. Allan chose the simpler fix (2026-11-20): skip the fingerprint when the session authenticating is remote, which is what macOS's `pam_tid` does for `sudo` over SSH.
- **The signal is logind.** Checked on dev-machine-01 (Omarchy, Hyprland): every SSH session, OpenSSH's (`Service=remote`, `Type=tty`) and Tailscale's (`Service=tailscaled`), shows `Remote=yes`; the seat's Wayland session (`seat0`, `sddm-autologin`) `Remote=no`. A terminal opened under Hyprland runs in the user manager (`user@1000.service/app.slice/app-Hyprland-…scope`), in no logind session: `GetSessionByPID` answers "does not belong to any known session" for it, as for PID 1. From `pam_exec` the gate's parent is the program authenticating (`sudo`), so the gate asks `GetSessionByPID $PPID`, then the session's `Remote` property, both with `--timeout=2` as the lid gate does. Any failure counts as local: the reader stays on where it can be reached, and a stalled logind holds up no `sudo`. Edge cases, both safe: a tmux server started over SSH and later used at the seat counts as remote (password); one started at the seat and attached over SSH counts as local (the prompt, until pam_fprintd's timeout).
- **polkit stays as it is.** The first draft put the gate in `polkit-1` too; the review (2026-11-20) caught that it can't work there. Since polkit 124, libpolkit-agent connects to `/run/polkit/agent-helper.socket`, and `polkit-agent-helper-1`, which runs polkit's PAM stack, is started by `polkit-agent-helper@.service` in `system.slice`: on dev-machine-01 (polkit 128-1) the socket unit is active with `Accept=yes`. That helper is in no user session, so the gate would answer local and change nothing for a `pkexec` over SSH, which still waits out pam_fprintd. Covering it would mean learning the agent's PID from the helper's socket peer (`SO_PEERCRED`), beyond this task; `pkexec` over SSH is rare, and polkit's prompts on the desktop come through the shell's agent at the seat.
- **PAM arithmetic:** `success=N` skips the next N modules. The lid gate sits immediately before pam_fprintd with `success=1`, so the remote gate goes in front of the lid gate with `success=2`, skipping both; the lid gate's `success=1` goes on skipping exactly pam_fprintd. Inserting between them would have broken the lid gate.
- **The change** is `patches/omarchy-fingerprint-remote-gate.patch`, on basecamp/omarchy `b20d7876` (`patches/README.md` has the base and how to apply and test it): `bin/omarchy-session-remote` (hidden); setup's new `gate_pam_stack` adds pam_fprintd and the lid gate to a stack where missing (`sudo` and `polkit-1`, as before), then `sudo` alone gets the remote gate in front of the lid gate; removal deletes all three lines from `sudo`; migration `1795113315.sh` (named as `omarchy-dev-add-migration` names one, from the base commit's date) adds the gate to an existing `sudo` stack that has pam_fprintd and the lid gate, and leaves any other alone (an administrator's, where `success=2` could skip something else); the manual's hardware authentication page says what `sudo` does over SSH. Tests: `test/shell.d/session-remote-test.sh` (new: SSH remote, seat local, no session local with logind asked once, three non-answers local, the 2 s timeout, the parent PID by default), `fingerprint-package-test.sh` (the stacks as setup leaves them, with real `sed` and `tee` on a scratch `pam.d`: order and controls in `sudo`, no remote gate in `polkit-1`, a rerun changes nothing, a `sudo` stack with only the lid gate gains the remote gate in front) and `security-fingerprint-remove-test.sh` (all three lines go from `sudo`, nothing else). On dev-machine-01: those three, `privileged-heredoc-test.sh`, `polkit-test.sh`, `security-polkit-faillock-test.sh` and `test/cli` all pass; shellcheck 0.10.0 (container) reports only info-level notes.
- **Not yet on the Mac:** it didn't answer over SSH on 2026-11-20 (in macOS or asleep). The hand fix, for Allan's approval, keeps the script outside `/usr/bin` so the `omarchy` package can later own that path without a file conflict; Omarchy's migration then sees the name in the stack and adds nothing, and its removal deletes the line by name whatever the path. From dev-machine-01, get the script to the Mac:

  ```
  git clone -q https://github.com/basecamp/omarchy /tmp/omarchy && git -C /tmp/omarchy checkout -q b20d7876
  git -C /tmp/omarchy apply ~/aurora-m4/patches/omarchy-fingerprint-remote-gate.patch
  scp /tmp/omarchy/bin/omarchy-session-remote clempe@dev-machine-mac-1:
  ```

  At the Mac, read-only first (expected: the lid gate then pam_fprintd at the top of the file, and `0` for the count):

  ```
  head -3 /etc/pam.d/sudo
  grep -c omarchy-session-remote /etc/pam.d/sudo
  ~/omarchy-session-remote; echo "rc=$?"
  ```

  The last line, run from an SSH shell, prints `rc=0` (remote); from a terminal at the seat, `rc=1`. Then the writes, in one root shell kept open until the test passes:

  ```
  sudo -s
  cp -a /etc/pam.d/sudo /etc/pam.d/sudo.oms35-bak
  install -o root -g root -m 755 ~clempe/omarchy-session-remote /usr/local/bin/omarchy-session-remote
  gate='auth      [success=2 default=ignore] pam_exec.so quiet /usr/local/bin/omarchy-session-remote'
  grep -q omarchy-session-remote /etc/pam.d/sudo || sed -i "/omarchy-hw-laptop-closed/i $gate" /etc/pam.d/sudo
  head -3 /etc/pam.d/sudo
  ```

  Expected: the file starts with the remote gate, the lid gate, pam_fprintd. Test from a new SSH session: `sudo -k; sudo true` asks for the password at once, no fingerprint wait; at the seat, `sudo -k; sudo true` asks for Touch ID as before. Undo: `cp -a /etc/pam.d/sudo.oms35-bak /etc/pam.d/sudo; rm /usr/local/bin/omarchy-session-remote`. Once an `omarchy` package ships `/usr/bin/omarchy-session-remote`, the hand line still points at the local copy and keeps working, but nothing repoints it: then change the line's path to `/usr/bin` and remove the copy, so the stack matches what Omarchy's setup and removal expect.
- **Applied on the Mac** (Allan, 2026-11-20 10:43, the block above). The install answers as `dev-machine-mac-2` now (J616c, `omarchy-dev 4.0.0.r8083.gb20d787-1`, built from the same commit the patch is based on; `omarchy-mac 0.2.3-2.1`, `fprintd 1.94.5-2`, `polkit 128-1` with the agent helper's socket active). Before: the stack's top was the lid gate then pam_fprintd, no `omarchy-session-remote` anywhere, and the copied script answered `rc=0` from the Tailscale SSH shell (logind session `c58`). After, read-only over SSH: the stack starts with the remote gate (`/usr/local/bin`), the lid gate, pam_fprintd; `/etc/pam.d/sudo.oms35-bak` differs from it by that one line only; the installed script's sha256 starts `87aa35fc`, the same as the patch's. `sudo -k; sudo -n true` over SSH fails in 0.004 s with "a password is required". `sudo true` given a pseudo-terminal over SSH (`script -qec`) printed `[sudo] password for clempe:` straight away, with no fingerprint message, and was killed after 6 s. At the seat the Touch ID prompt is as before. The migration's own `sudo` runs before the gate is in place, so an `omarchy update` over SSH on a Mac without the hand fix waits out pam_fprintd one last time unless sudo's credential is cached; the fix isn't broken, it just isn't there yet.
- **In the build:** nothing to derive. The fix is Omarchy's code, so the image gets it with the `omarchy` package once upstream ships it, and an installed Mac by the migration on `omarchy update`. Sending the patch to basecamp/omarchy needs Allan's go-ahead.
- **Correction (2026-11-20, later the same day): the gate was redundant. pam_fprintd already skips a remote session.** Looking for prior work before sending anything upstream: Omarchy (now omacom/omarchy; basecamp/omarchy redirects) has no PR or issue for `sudo` over SSH; the nearest are issue 16458 and PR 16459, "sudo without a terminal waits on an invisible fingerprint prompt", for agents and launchers, whose fix leaves remote sessions alone. fprintd's own issue 3 (2013, "Should not ask for fingerprint for non local sessions / seats") was closed in 2020 by commits `3274a311` ("pam: Don't ask for fingerprints for remote logins", 2019-08-07) and `18d4aa6d` ("pam: Use systemd to check whether a session is remote", 2020-02-04). `pam_fprintd.c` has `is_remote()`: PAM's `RHOST` item, which sudo sets only when its `pam_rhost` default is on (off on Linux), then `sd_session_is_remote(NULL)`, libsystemd's question about the calling process's own session. The check is in `v1.94.5`, the Mac's fprintd, and `/usr/lib/security/pam_fprintd.so` there links `libsystemd.so.0`. From a child process in the Tailscale SSH session on the Mac (`session-c67.scope`), `sd_session_is_remote(NULL)` returns 1 (Python ctypes); for the seat's session 3 it returns 0. The journal has the before state: at 08:27:29, before the gate existed, Tailscale opened a pty session (`c26`), `sudo` ran its auth stack (the lid gate exited 1) and the command started 2 s later with no fprintd start. And the after state, with the gate reverted: Allan's `sudo` over SSH at 12:47 asked for the password at once, no fprintd start in the journal. The `sudo -s` that asked for his finger at 11:58 ran in a foot terminal under Hyprland at the seat (pts/0, `app-Hyprland-xdg-terminal-exec` scope, no logind session), as designed.
- **What was undone:** the hand fix on the Mac (Allan, 12:0x: `sudo.oms35-bak` copied back, the local script removed; verified read-only: the stack's top is the lid gate then pam_fprintd, and the script is gone). The patch, its `patches/README.md` entry and the AGENTS.md row are dropped from this branch; this section stays as the record. The Omarchy clone with the change is not kept.
- **What still waits on the sensor,** and isn't this task: `sudo` from a process in no logind session (an agent under the user manager on the Mac, a launcher), where neither pam_fprintd's check nor a logind-based gate can tell anything: omacom/omarchy issue 16458, PR 16459. And `pkexec` over SSH, whose PAM runs in polkit's helper, a system service outside any session. If Allan's original wait came from an agent session on the Mac, that is the task to open, pointing at PR 16459.

### 9.53 x86-64 containers: SQL Server 2022 runs under a patched qemu-user (OMS-41, 2026-11-23 to 2026-11-25)

Allan's work compose stack on `dev-machine-mac-2` didn't come up: its Service Bus emulator needs
`mcr.microsoft.com/mssql/server:2022-latest`, which exists for amd64 only, and every container that
depends on it waited. The image's Docker runs amd64 images under Debian's `qemu-user-static` 11.1.2
through binfmt (flags `PF`). Four separate failures, each found with a throwaway container:

1. **16 KiB kernel pages.** `libcrypto.so.3: failed to map segment from shared object`, exit 127:
   x86 libraries are linked for 4 KiB pages. Reproduced outside Docker with the image's `openssl`
   under `qemu-x86_64-static -L`, and fixed by Aurora's per-process 4 KiB user pages: under
   `userpages 4k` the same command prints `OpenSSL 3.0.2 15 Mar 2022`. `user4k=on` was already on
   the acceptance install's command line (`/etc/default/limine`), `aurora-userpages` already
   installed with the kernel. The fix for Docker: containerd under `userpages 4k`, so every
   container inherits it (drop-in `/etc/systemd/system/containerd.service.d/50-user4k.conf`,
   applied by Allan 2026-11-25). Native arm64 containers keep working.
2. **Addresses above 2^47.** Then exit 139: qemu placed guest mappings top-down near 2^48 (with
   equal page sizes `mmap_h_eq_g()` passes the host a NULL hint, and without `-R` `guest_addr_max`
   is `~0`), and SQL Server's PAL sign-extends pointers from bit 47 (fault address
   `0xffffffff2d616d00` for a mapping at `0x0000ffff2d...`). `QEMU_RESERVED_VA` can't help: the
   x86-64 vsyscall page then can't be placed. Once inside 47 bits, the PAL refused the legacy
   layout too ("Invalid mapping of address 0x2aaaad750000 in reserved address space below
   0x400000000000"), so mappings must start high, as x86-64's default top-down layout puts them.
3. **No Linux AIO.** qemu-user implements no `io_*` syscall: `io_setup(1024, …) = -1 errno=38`,
   then "Unable to create a new asynchronous I/O context". x86-64 and arm64 share `iocb`,
   `io_event`, `timespec` and `aio_context_t` byte for byte, so with `guest_base` 0 the calls can
   go to the host kernel as they are.
4. **`sigcontext.trapno` is -1.** With 1 to 3 fixed, SQL Server printed its banner (16.0.4325.4)
   and died with `c0000005` (stack signature `0x9A90642B`). A delegated investigation found it,
   on dev-machine-01 while the Mac was off the network: a `__chkstk` probe for a 132,416-byte
   frame touches the guard page under a 128 KiB thread stack. Natively the PAL grows the stack 18
   times during startup (each SIGSEGV is followed by `mprotect(RW)` and a new `PROT_NONE` guard
   lower down); it does so only when `trapno` is 14, and qemu reports -1 because `cpu_exec()`
   resets `exception_index` before the signal frame is built. Upstream fixed it in qemu
   `586284af4c2c` (2026-09-10, in 11.2.0-rc1, not in 11.1.x; Launchpad #1913913, the same bug in
   Wine). The error code's present bit also differs from the kernel's for a `PROT_NONE` page
   (`0x7` against `0x6`); SQL Server doesn't care, and it stays as qemu has it.

`tools/qemu-user/apply-oms41.py` makes all three qemu changes on a pristine 11.1.2 tree (diff in
`qemu-11.1-oms41.patch`, the backport alone in `qemu-586284af4c2c-trapno.patch`), and
`tools/qemu-user/build-qemu-x86_64` builds the static binary in a Debian trixie arm64 container.
The binary tested on the Mac has sha256 `2ad7fe7f489ebcdb8bdc9c9bdfcb578965dc340bfc2cd290c2dfb5c081ca1810`.

- **On the Mac, 2026-11-25:** as a container entrypoint, SQL Server reached "ready for client
  connections" in 40 s, and `sqlcmd` created a database and a table, inserted, checkpointed and
  read back 4 rows. Allan then installed the binary as `/usr/local/bin/qemu-x86_64-oms41` and an
  `/etc/binfmt.d/qemu-x86_64-static.conf` override of the package's rule naming it (`PF` kept),
  and restarted `systemd-binfmt`. A plain `docker run` of the image with its own entrypoint was
  ready in 30 s, and Allan's stack came up.
- **In the build:** `tools/derive-j616c-image` takes the binary as a new `QEMU_X86_64` input pinned
  by `QEMU_X86_64_SHA256`, installs it, writes the binfmt override from the image's own rule (and
  checks it names the binary with `F`), installs the containerd drop-in
  (`tools/image/containerd-user4k.conf`), and warns if `user4k=on` isn't visible in the image's
  command-line defaults. Not yet run; OMS-14's next acceptance run covers it.
- **Ruled out on the way:** a VM. A KVM guest doesn't boot on this Mac (9.54), and inside one SQL
  Server would still run under qemu-user, so failures 2 to 4 would remain. FEX handles AIO and
  keeps guests in 47 bits, but `/usr/bin/FEX` is dynamically linked, so binfmt can't use it inside
  an x86 container.
- **Left open:** the AIO ring the kernel maps for `io_setup` sits above 2^47 and outside qemu's page
  tracking; nothing has failed on it. Moving to qemu 11.2 drops the backport block from the script.
- **Soak-test note:** `dev-machine-mac-2` dropped off the network around 12:05 AEST on 2026-11-25
  and came back before 13:00 without rebooting (uptime 4 h 14 min at 13:03). Cause not looked at.

### 9.54 KVM guests livelock: the guest timer FIQ is unmasked while its interrupt is still pending (OMS-42, 2026-11-23 to 2026-11-25)

On the way to 9.53, a Lima VM (Ubuntu arm64, KVM) never reached SSH on `dev-machine-mac-2`
(linux-aurora 7.3.0.aurora1-40). Host KVM comes up normally ("Non-architectural vgic", "VHE mode
initialized successfully", `/dev/kvm` present).

- An Ubuntu 24.04 kernel booted straight under QEMU/KVM with `earlycon` boots with one vCPU, and
  hangs with two or four, on E-cores, P-cores or mixed: `rcu: Possible timer handling issue on
  cpu=1`, no answer to the NMI backtrace. A 1-vCPU Lima VM hangs too, 0.12 s into PCI setup.
- `/proc/interrupts`: `kvm guest vtimer` 897,668,668 after a few minutes of VMs (the host's own
  timer 75 M since boot), and the vGIC maintenance interrupt 0.
- `VM_TMR_FIQ_ENA_EL2` writes take on all 14 cores (`tools/vm-timer-probe`, a module that refuses
  to stay loaded): set `0xf`, clear `0xc`, restored. Bits 2 and 3 are set on every core and
  unknown to the AIC driver. The Mac's AIC is `apple,t6041-aic3`, which falls back to the generic
  `t8122-aic3` entry.
- tracefs (`tools/vm-timer-probe/trace-kvm-timer.sh`) over 3 s of a hung 2-vCPU guest: 2.5 M
  vtimer FIQs, all on vCPU 1, each FIQ → `kvm_timer_update_irq` level 1 → `vgic_update_irq_pending`
  → exit (IRQ) → entry at the same guest PC, with no vCPU put or load in between. QMP: vCPU 1 has
  PSTATE `…c5` (IRQ and FIQ masked) just after a device register store; vCPU 0 spins in `wfe`
  waiting for it.
- Reading of the code (arch/arm64/kvm/vgic/vgic.c, `vgic_irq_handle_resampling()`): without
  hardware deactivation (Apple), KVM unmasks the timer FIQ when `!(irq->active ||
  irq->pending_latch)`. A level timer interrupt still pending in the list register is neither, so
  KVM unmasks while the line is high; the guest, with interrupts masked, never takes it, and the
  M4 takes the physical FIQ before the guest's next instruction. Proposed fix: while the list
  register shows it pending, unmask only when `vgic_get_phys_line_level()` reports the line low.
  Not built or tested; installing a kernel needs Allan's approval.

### 9.55 x86-64 containers: the qemu-user fix moves into the package, and the image takes it (OMS-41, 2026-11-25)

- **Upstream:** the three linux-user fixes from 9.53 went to omacom/omarchy-pkgs as #3505 (head
  `c61ca8b`, open): `qemu-user-static` and `qemu-user-static-binfmt` built from the QEMU 11.1.3
  release with patches `1000` (64-bit guest mappings inside 47 bits), `1001` (Linux AIO passthrough)
  and `1002` (upstream `586284af4c2c`, `trapno`), in place of the Debian repackage
  (`1:1.11.1.2+ds.3-1`). The same patches, plus the containerd drop-in, also went to
  aurora-silicon/alarm-aurora as #457 (open). `[aurora]` publishes no `qemu-user-static` yet; if #457
  lands, `[aurora]`'s build wins, being first in `pacman.conf`.
- **On `dev-machine-mac-2`:** the PR's recipe was built on the Mac (`bin/build --arch aarch64
  --package qemu-user-static`; its `pkgbuilds/qemu-user-static/` files hash the same as `c61ca8b`'s)
  and installed with `pacman -U` at 20:48 AEST: `qemu-user-static 1:11.1.3-1`, sha256 `6b31a898…dc23`,
  and `qemu-user-static-binfmt 1:11.1.3-1`, sha256 `41834906…df3b`. The `/etc/binfmt.d` override from
  9.53 was removed at 15:02, so the kernel's rule is the package's own
  (`interpreter /usr/bin/qemu-x86_64-static`, `flags: PF`). The containerd drop-in and `user4k=on`
  stay. `/usr/local/bin/qemu-x86_64-oms41` is still on disk, unused. The PR's own test record:
  SQL Server 2022 ready in 35 s from a plain `docker run`, `sqlcmd` round trip, a Compose stack with
  the Service Bus emulator healthy, x86-64, armv7 and arm64 Alpine containers, all 33 rules registered.
- **Updates:** `vercmp 1:11.1.3-1 1:1.11.1.2+ds.3-1` is 1, so `omarchy update` keeps the PR's build
  without an `IgnorePkg`, and takes omarchy's own once it publishes a higher version.
- **In the build:** `tools/derive-j616c-image` drops the static binary and the override. Its
  `QEMU_X86_64` input becomes `QEMU_PKGS`, a directory with the two packages above, each pinned by
  sha256 (a directory, as the file names carry a colon that `docker -v` can't take). It installs them
  with `pacman -U` over the image's Debian build, checks both are `1:11.1.3-1`, that the package's
  rule names `/usr/bin/qemu-x86_64-static` with `F`, and that no `/etc/binfmt.d` override shadows it,
  and lists them in `versions.txt`. The containerd drop-in and the `user4k=on` warning are unchanged.
  `tools/qemu-user/` stays as the patches' source and the record of 9.53. Not yet run; the next
  derivation (the OMS-30 reinstall's image) covers it. Drop the input once #3505 is published.
- **Left open:** mac-2's `/etc/docker/daemon.json` also has `"containerd-snapshotter": false` added by
  hand, not recorded in 9.53 and not in the PR. Whether containers need it is checked on the next
  install, which won't carry it.

### 9.56 x86-64 containers: patch `1000` reworked after review (OMS-41, 2026-11-26)

- **Review:** Marcelo requested changes on omacom/omarchy-pkgs#3505 at `c61ca8b`. On a 4 KiB-page
  arm64 kernel, amd64 `node:22-slim` started 10/10 times on stock QEMU 11.1.3 and 0/10 with `1000`.
  V8 asks for its code range with a hint that's already taken. `mmap_find_vma()` relies on
  accepting whatever address the host returns, arm64 returns one near 2^48, and `1000`'s cap
  rejected it. The search then retried once at `mmap_min_addr` and gave up with ENOMEM. The same
  cause blocked larger maps behind a small one, stopped freed space being reused (64 GiB
  map/unmap failed after 511 rounds; `mremap` growth failed at about 512 MiB), and leaked the
  `PROT_NONE` reservation when the final `mmap` failed. Placed mappings carried `MAP_FIXED`, which
  sends a writable shared file mapping not ending on a 16 KiB boundary to `mmap_frag()` (EINVAL).
  `MAP_HUGETLB` holes weren't aligned, and in-place `mremap` growth could cross 2^47. He suggested
  landing `1002` alone and bringing `1000` and `1001` back separately (done, below).
- **`1000` rework:** with no `reserved_va` and a 64-bit guest of at most
  47 bits, QEMU chooses the address itself. It searches its own page table for a hole below 2^47
  with `page_find_range_empty()`, as `reserved_va` does, and claims the hole with
  `MAP_FIXED_NOREPLACE`. If one of QEMU's own host mappings is in the way, it skips past it using
  `/proc/self/maps`. The search runs from the hint (or `mmap_next_start`) to the top, then from
  `task_unmapped_base` (3/4 of 2^47), then from the bottom: bounded, and every hole is reachable.
  `target_mmap()` releases the hole and maps into it with `MAP_FIXED_NOREPLACE`, retrying if
  another thread took it, so a failed mapping leaves nothing behind. `mmap_h_gt_g()` maps a placed
  hole through its direct path (no `mmap_frag()`). `MAP_HUGETLB` holes follow the host's huge page
  size. `mremap(MREMAP_MAYMOVE)` resizes in place first, and in-place growth stops at 2^47.
  `tools/qemu-user/apply-oms41.py` makes the same change and now targets 11.1.3. Applied to a
  pristine 11.1.3 tree it gives the same tree as the PR's three patches (`diff -r`).
  `qemu-11.1-oms41.patch` is regenerated from it.
- **Tests on `dev-machine-mac-2`:** static `qemu-x86_64` builds of stock 11.1.3, the PR's `c61ca8b`
  build (installed), the new `1000` alone, and all three patches. Each ran `tools/qemu-user/mmaptest.c`
  (Marcelo's cases plus the layout SQL Server needs) and `node -e` from `node:22-slim` 10 times,
  under `userpages 4k` and plain 16 KiB pages:

  | Build | mmaptest, 4 KiB pages | mmaptest, 16 KiB pages | node, 4 KiB pages |
  | --- | --- | --- | --- |
  | stock 11.1.3 | addresses above 2^47 (by design) | same | 10/10 |
  | `c61ca8b` | 8 cases fail | 8 cases fail, including the shared file map | 0/10 |
  | new `1000` | all pass but `hugetlb` | all pass | 10/10 |
  | all three | all pass but `hugetlb` | all pass | 10/10 |

  `hugetlb` returns EINVAL under `userpages 4k` on stock QEMU too: the 4 KiB view, not the patch.
  Under plain 16 KiB pages, `node` dumps core on every build, stock included: an existing limit,
  and the reason containerd runs under `userpages 4k`.
  SQL Server 2022 (RTM-CU28) ran with the all-three build as the container's entrypoint (both
  `sqlservr` processes ran under it, checked with `ps`). It was ready in 33 s and passed 20,000
  inserts, a `CHECKPOINT` and `DBCC CHECKDB`.
- **`1001` reworked too:** guest pointers are now checked against guest memory before the host
  kernel sees them: the iocb array, each iocb, its buffers or iovec array (writable for reads,
  readable for writes), and the event buffers. `io_submit` submits up to the first iocb that fails
  and returns EFAULT if that is the first. A native kernel reports a bad buffer in the completion
  event instead; QEMU can't make that event, so this one difference stays, and the commit says so.
  Checking a buffer writable unprotects a page QEMU protected for translated code. A read that
  still completes with EFAULT into valid buffers (the page was protected again in between) is
  unprotected and redone with `preadv2()` in `io_getevents`. `io_event.res` errnos are translated
  for the guest (mips64el, alpha; checked by reading only). `tools/qemu-user/aiotest.c` passes
  natively on x86-64. On the Mac, `aioharness.sh` hands it an address in QEMU's own data segment:

  | Case | stock | `1001` as reviewed | new `1001` (alone, and with all three, 4K and 16K pages) |
  | --- | --- | --- | --- |
  | `pread` | ENOSYS | pass | pass |
  | `pread`/`preadv` into a page with translated code | ENOSYS | EFAULT | pass |
  | error in an event, unmapped pointers, partial submit | ENOSYS | pass | pass |
  | buffer and event array in QEMU's data | ENOSYS | written by the kernel | EFAULT |

  The redo path itself is not forced by a test. SQL Server 2022 under all three new patches: both
  `sqlservr` processes on the build, ready in 33 s, 20,000 inserts, `CHECKPOINT`, `DBCC CHECKDB` and
  the error log all clean.
- **Split, as review asked:** #3505 (head `caddc5c`) now carries only the source build and `1002`,
  retitled "Build ARM's static QEMU from source, with the upstream trapno fix". `1000` is #3602
  (`0c929fe`) and `1001` is #3603 (`43e4f8c`), each a commit on top of #3505's branch. Both edit the
  same PKGBUILD lines, so whichever lands second needs a rebase. The earlier combined rework
  (`94065c5`) was never pushed; it stays as the local branch `local/rework-1000-combined`.
  `bin/build` builds #3505 alone (`qemu-user-static` sha256 `d158896e…61d7`).
- **The image's input:** branch `oms-41/qemu-user-static-image` on the fork merges #3602 and #3603
  (`10cb154`). Its `bin/build` packages are `qemu-user-static 1:11.1.3-1` sha256 `544e83b4…6fca`
  and `qemu-user-static-binfmt` sha256 `693bd474…ab43`. The packaged binary passed `mmaptest` (all
  cases bar `hugetlb` under 4K pages), `aiotest` (6/6) and `node` 10/10 under 4K pages. The
  derivation's `QEMU_PR_COMMIT` and `QEMU_PKG_SHA256` now pin them, and the `QEMU_PKGS` directory
  holds them (the `c61ca8b` packages kept in a subdirectory as the undo path). The derivation is not
  yet run with them.
- **Installed on mac-2:** Allan installed the `10cb154` packages with `pacman -U` at 17:06 AEST
  (pacman.log: "reinstalled", same version) and restarted `systemd-binfmt`.
  `/usr/bin/qemu-x86_64-static` now hashes `e6d9b051…8f0e`, and the rule is `enabled`, interpreter
  `/usr/bin/qemu-x86_64-static`, `flags: PF`. Through binfmt: `docker run` of amd64 `node:22-slim`
  printed `hi` 5/5. A plain `docker run` of SQL Server 2022 with its own entrypoint was ready in 30 s,
  with both `sqlservr` processes under the installed emulator, and passed 20,000 inserts,
  `CHECKPOINT` and `DBCC CHECKDB` with no severe errors in its log. With the image's entrypoint,
  `sa`'s password is set some seconds after "ready for client connections", so a login straight
  after that line fails (error 18456); wait for "Password policy update was successful". No
  failed units. Undo: `pacman -U` the `c61ca8b` packages in `~/build/oms-41/pkgs-c61ca8b/`
  (sha256 `6b31a898…dc23`, `41834906…df3b`), then restart `systemd-binfmt`.
- **Left open:** review of #3505, #3602 and #3603; a run on an ARM machine with 4 KiB kernel pages.

### 9.57 The 27.2 image moves to omacom's edge stack (OMS-30, 2026-11-27)
- **Upstream state:** aura#265 (merge `7680e35a`) and aurora-silicon/linux#1954 (merge `7f01c9e1`)
  merged on 2026-11-19, #2233 (merge `51b75cb5`) on 2026-11-20. Aurora's newest kernel,
  `linux-aurora 7.3.0.aurora1-41` (the repo database read 2026-11-27), has neither #1954 nor #2233:
  its `ane_t6021.ko` has no `26B123` string, and its `apple-isp.ko` has 136 `isp_` symbols, none of
  them #2233's `isp_setfile_snf_radial`. omacom's edge `linux-aurora 7.3.0.aurora1-1` (omacom/linux-aurora
  `3058cc5c`, built 2026-11-23) has both, and `t6041-j616c.dtb`, `user4k` and the CTXR execute
  window. A correction to OMS-45's note that Aurora's `-41` is `9125b314`: whatever its commit, it
  lacks #2233, which is what matters here.
- **The stacks don't mix:** pacman on mac-2 refuses edge's kernel next to Aurora's `aura 1.0.0b14.1`
  ("breaks dependency 'aurora-ctxr-execmem' required by aura"). Edge's `aura` and `omarchy-mac-boot`
  need omacom's `aurora-scripts`. So the OMS-30 image takes its platform from `[omarchy]` edge, as
  omarchy-mac-installer#224's image builder does.
- **aura:** edge's `aura 1.0.0b13.r20261118` is built from omacom/m1n1 `703a0a92` (2026-11-18),
  without #265's commits. `v1.0.0b17` (`5a244b5b`) has #265 and 205 commits past `b14.1`, among them
  "kboot: gpu: hand the M4 GPU to Linux on the 27.2 firmware" and "kboot: M4 internal DCP on 27.2:
  publish its firmware clocks and the display maps". Stage 1 and Stage 2 come from that build.
- **27.2.1:** Apple has released 27.2.1 (26B131). aura#265's display hand-off refuses its DCP
  firmware UUID (its test `wrong-uuid-26b131`), so the stub must be 27.2 (26B123). From the 27.2
  IPSW's `BuildManifest.plist` and `iBoot.j616c.RELEASE.im4p`, read by range requests and checked
  against 26.6.2 (which gives the patch's `mBoot-18000.161.10`): `mBoot-20457.41.3`.
- **Edge packages checked against mac-2's working set:** `aurora-audio 4.1.aurora3-6`'s J616
  `graph.json` and `mic.json` and the `j616.conf` speaker profile hash the same as on mac-2 (`2e23da89`,
  `41282b54`, `a410bfd1`). `libva-v4l2_request-avd 1.3.r11.r169.gc653eaa-2` now ships
  `aurora_drv_video.so`, so OMS-4's swap is no longer needed. speakersafetyd 2.0.1-2's
  `95-speakersafetyd.rules` lists no `AppleJ616`; mac-2's daemon runs because Aurora's profiles
  package adds that line, so the image now carries it (`tools/image/96-speakersafetyd-j616.rules`).
  `user4k=on` on mac-2 came from omarchy-mac-boot's `grub-console.sh` (on `linux-aurora`) and
  aurora-userpages' GRUB drop-in, not from this repo.
- **Stage 2 updates on edge:** omarchy-mac-boot `20261123-1` ships `omarchy-mac-boot-ctxr`, a pacman
  hook that rebuilds `m1n1/boot-ctxr.bin` with the stock `update-m1n1` after a kernel, U-Boot or
  overlay change, held to 16 MiB, unless `update-m1n1` is Aurora's or `/etc/default/update-m1n1` sets
  `TARGET`. The stock `update-m1n1` and the boot check both read `M1N1=`, so the pinned Stage 2
  survives updates and stays verified without the `owner-boot-chain` marker. There is no Stage 2
  trial on this stack.
- **In the build:** `tools/derive-j616c-image` rewritten for the edge stack: `EDGE_PINS` in place of
  `AURORA_PINS`, kernel checks for #1954 and #2233, no `[aurora]` repository or key, the speaker rule,
  Stage 1 and 2 inputs from `v1.0.0b17` (hashes to record after the build), a `PKGS` input holding
  the QEMU packages and `aurora-userpages`, `27.2` added to the payload's `supported_fw`. The OMS-17
  guard drop-in and its test are removed with the trial. `docs/oms-30-image-plan.md` has the list
  and the open questions. Not yet run.
- **Installer patch rebased** onto omarchy-mac-installer `e0aa53fd` (main, 2026-11-22); `a576543`
  is gone from GitHub (PR #212 was force-pushed), so it came from a local clone. Upstream #238 merged
  a chip-based `macho` mode, so the patch's `macho-ctxr` and `macho-unpadded` modes are dropped;
  `raw-ctxr` is re-added on upstream's design (`BOARD_CONFINED_RAW_STAGE1`, Stage 2 staged as
  `raw/boot.bin`, the 16 MiB check, and a new check that the raw Stage 1's configuration names this
  ESP and `boot-ctxr.bin`). The Wi-Fi `chflags` fix is dropped (upstream's `copy_contents` covers
  it). The J616c leaves the 26.6.2 entry for a new `IPSW("27.2", "27.0", "mBoot-20457.41.3",
  "26.2.123.0.0,0", ...)` row naming only `j616cap`, and its minimum becomes 27.2; tests assert no
  27.2.1 (26B131) row lists it. Upstream tests that sent the J616c down the Mach-O path on 26.6.2 now
  use `j614cap`. `test/all` and `image-builder/test/all` pass on Linux; the Swift and Recovery
  parts, including the new configuration check, are not yet built. The engine archive and
  `source-lock.json`'s `validation_artifact` must be rebuilt on the Mac. Unverified: whether a 27.x
  stub fits the macOS 26 stub size (6 GB) the installer gives it.

### 9.58 aura v1.0.0b17 Stage 1 and Stage 2 built for the 27.2 image (OMS-30, 2026-11-27)
- Built on the Mac in macOS 26.7.3 from aura `v1.0.0b17` (`5a244b5b`, cloned with submodules into
  `build/aura-b17/aura`), with the toolchain under `toolchain/llvm` and the flags of
  alarm-aurora's aura PKGBUILD. Logs: `build/aura-b17/stage1-build.log`, `stage2-build.log`.
  - Stage 1: `RELEASE=1 CHAINLOADING=1 USE_CLANG=1 BUILTIN_LOGO=aurora`, `build/aura.bin` kept as
    `out/aura-raw.bin`: 1,638,400 B, sha256 `93457a37…40be`.
  - Stage 2: the same plus `ESP_STAGE2=1`, kept as `out/aura-stage2.bin`: 3,997,696 B, sha256
    `aef08d29…a985`; it carries `chosen.asahi,m1n1-stage1-version=1.0.0b17`.
- `tools/derive-j616c-image` pins both hashes. The derivation's header named Stage 1's flags
  without `BUILTIN_LOGO=aurora`, which the PKGBUILD passes for both; corrected.
- **Installer on the Mac** (Xcode 27.2, Swift 6.4.2; clone of omarchy-mac-installer `e0aa53fd` with
  the patch in `build/oms30/omarchy-mac-installer`): `swift test` (debug) 648 tests, 0 failures,
  1 skipped, plus the app's 16; `Recovery/test-all.sh` 21 PASS, among them "raw-ctxr enrolls
  --raw ... for m1n1/boot-ctxr.bin" and the per-install configuration with `raw-ctxr`. No check
  exercises the new raw Stage 1 configuration check in `RecoveryActions`; it compiles. Recovery app
  built (`build/oms30/recovery-app`, knows `raw-ctxr/aura-raw.bin`; manifest sha256
  `c580897c…b55c`). Building it into `../recovery` from `Recovery/` lands in `Recovery/` itself on
  macOS's case-insensitive disk; build to an absolute path.
- **Engine** `v0.9.2-omarchy.20261127.8dd397e9708f`: two rebuilds with `prepare-engine.py`'s own
  steps were byte-identical (17,917,929 bytes, sha256 `161e3f45…a3e8`, `archive_modes=passed
  entries=1548`); pinned in `source-lock.json`, `engine_pin.py check` passes, and the unmodified
  `prepare-engine.py` reproduced it into `Engine/artifacts/`. The patch carries the new pin.
- **Edge inputs** resolved in the Lima VM: `channel_set=omarchy-edge-4853c75f5f99`; its database
  lists every `EDGE_PINS` version.
- **Edge payload** built in the VM from that record (`build-mac-image`, about 9 minutes; the Mac
  slept afterwards, so long runs need `caffeinate -dims` held in a Terminal, as in 9.34):
  `omarchy-2026.11.27-aarch64-apple-silicon-mac-edge-os-package.zip`, 3,696,347,639 bytes. It already
  carries every `EDGE_PINS` build.
- **Correction to 9.57: the payload's `supported_fw` stays as built.** The first derivation run
  added `27.2` to the payload's `installer_data.json`, and `mac-image-check payload edge` refused
  it ("is not the installer_data for"): the check compares the metadata with the builder's own,
  firmware list included. The J616c's 27.2 stub comes from the developer catalog's per-model
  `installer_data-j616c.json` (`supported_fw: ["27.2"]`), as the 26.6.2 one did for OMS-24 and
  OMS-28. The derivation no longer touches the metadata beyond the payload's name.
- **Derivation run** (first run, 211 s): `[omarchy]` first and no `[aurora]`; every pin already
  installed (pacman: "is up to date -- skipping") apart from `libfprint-git`, a clean install with
  no conflict; kernel `7.3.0-1-1-ARCH` with both markers; `update-m1n1` wrote `boot.bin` and
  `boot-ctxr-j616c.bin` from the pinned Stage 2; no `.pacnew`; root free space 7.3 GB.
- **Two more refusals from `mac-image-check payload edge`, both fixed:**
  - "the J700 Stage 2 differs from the common bundle": the builder stages `m1n1/boot-j700.bin` as a
    byte-identical copy of `m1n1/boot.bin`, and the derivation rebuilds `boot.bin` from the pin. The
    old derivation re-copied it; the rewrite had dropped that step. Restored.
  - Upstream's `check_confined_boot_payloads` (from #238) knows only the Mach-O path: any
    `boot-ctxr*.bin` needs `esp/aurora/stage1.macho`, and a per-board copy is refused. The J616c's
    `raw-ctxr` pair, `esp/aurora/stage1-j616c.bin` with `esp/m1n1/boot-ctxr-j616c.bin`, is what the
    patched engine stages from. The patch now teaches the check that one pair (`RAW_CTXR_STAGE2`):
    the raw Stage 1 must end in `STACKBOT` with one `AURORA-S1-CFG01` block (the `v1.0.0b17` build
    has both), and the Stage 2 must fit 16 MiB. Two new tests; other per-board copies, such as
    `boot-ctxr-j713.bin`, are still refused. `image-builder/test/all` and `test/all` pass. The
    OMS-24 and OMS-28 builds passed only because their checker predates #238.
  - "esp/aurora/stage1.macho needs esp/m1n1/boot-ctxr.bin": the edge payload carries upstream's
    Mach-O Stage 1 for other M4 Macs with a shared `m1n1/boot-ctxr.bin`, and in it `boot.bin`,
    `boot-ctxr.bin` and `boot-j700.bin` are one byte-identical image (14,187,519 bytes, every device
    tree). The derivation deleted `boot-ctxr.bin`, a step carried over from the Aurora-stack
    version. It now builds `boot.bin` once from the pin and copies it to `boot-ctxr.bin`,
    `boot-j700.bin` and `boot-ctxr-j616c.bin`.
- **Built (2026-11-28, on the Mac's macOS side, outputs in `build/oms30/`):** derivation in 193 s,
  payload `omarchy-2026.11.27-aarch64-apple-silicon-mac-edge-j616c-dev-os-package.zip`,
  3,975,489,275 bytes, sha256 `6048bf28…d2a0`, passes `mac-image-check payload edge`. Developer
  catalog: evidence `j616c-dev.20261128`, `downstream_revision` `e0aa53fd`, `latest_version`
  2.3.20, 36 models, the J616c's `installer_data-j616c.json` with `supported_fw: ["27.2"]`, signed
  and verified. App 2.3.20 with engine `v0.9.2-omarchy.20261127.8dd397e9708f`. Package
  `build/oms30/Omarchy-J616c-Developer.pkg`, 4,003,108,961 bytes, sha256
  `8a214c77ce0e30972b3f7086c04658e54706bc006a4f693523e938c58d59630c`. The catalog, app and package
  steps are `build/oms30/build-installer.sh` on the Mac (outside git: it names the developer
  catalog's signing key path), adapted from OMS-28's.
- **The OMS-28 install removed** (2026-11-28, by Allan with `diskutil`, OMS-23): read-only checks
  first, each partition by PARTUUID (stub container `96204E68…`, ESP `4B4FF638…`, Boot `65B9941D…`,
  Root `5E0C27BE…`), then `diskutil apfs deleteContainer` and `eraseVolume free none` on each. The
  disk now holds `disk0s1` (ISC), `disk0s2` (macOS), 274.9 GB free and `disk0s7` (Recovery).
- **macOS 27.2 on the Mac** (2026-11-28): Software Update offered 27.2.1 (`26B131`), which aura#265
  refuses, so 27.2 came from the full installer (`softwareupdate --fetch-full-installer
  --full-installer-version 27.2`; its `SharedSupport.dmg` names `OSVersion 27.2`, `Build 26B123`),
  upgraded in place. Before it, System Firmware already read `20457.41.3` (27.2's iBoot) under
  macOS 26.7.3, with OS Loader `18000.161.10.702.4`; `install.log` has a failed install on
  2026-11-25 at 21:52, which may have flashed it. After: macOS 27.2 (26B123), System Firmware and OS
  Loader both `20457.41.3`. The free space (274.9 GB) is unchanged; diskutil renumbered the
  Recovery container's partition from `disk0s7` to `disk0s3`.

### 9.59 On 27.2, kmutil wraps a raw Stage 1 as Mach-O, and Stage 2 refuses to start the OS (OMS-30, 2026-11-28)
- **Install:** package 2.3.20 (`8a214c77…`) on macOS 27.2 (26B123). New stub, ESP and Linux
  partitions (`disk0s3` to `s6`, volume group `506F22D4-D8D5-4865-8F8C-2315BBC2D53B`), stub OS
  `26.2.123.0.0,0`. The Recovery app's log (`Aurora/Recovery/State/operation-2C50C120-…/installer.log`
  on the stub) shows the `raw-ctxr` enrolment as designed: `bputil -nc -v <group>` (after it:
  Permissive, `Kernel CTRR Status: Disabled`), then `kmutil configure-boot -c …/stage1 -v
  /Volumes/Omarchy --raw --entry-point 2048 --lowest-virtual-address 0`, "kmutil: completed".
- **First boot (photo):** aura `v1.0.0b17` Stage 2 finds the `apple,j616c` tree, U-Boot and the
  kernel, starts all 14 CPUs, measures the tree and kernel, then: "CTXR exec: CTXR_D is armed at
  [0x10005cfc000, 0x10005e0c000): secondaries are confined at EL2" / "the secondary CPUs can only run
  code in a window, and there is none for the OS: this Stage 1 did not arm a large enough window.
  Not starting the OS." It runs the proxy. The same refusal as 9.30.
- **Policy afterwards** (`bputil -d`, from macOS): Permissive, custom kernel hash set (`coih`),
  `Kernel CTRR Status: Disabled` (`sip2: 1`). So it is not CTRR.
- **The cause, from kmutil's own output:** "found raw boot object, deriving Mach-O boot
  properties... wrapping boot object payload...". kmutil 27.2 wraps a raw image in a Mach-O boot
  object; iBoot then arms `CTXR_D` over the object alone (about 1 MiB here), as for any unpadded
  Mach-O Stage 1 (aura `docs/macho-boot-object.md` at `v1.0.0b17`: "To boot an OS it has to be
  padded… A Stage 2 from this tree refuses to start an OS under an unpadded Stage 1 on a confined
  machine"). The raw path of 9.31 depended on 26.x kmutil enrolling the raw image as is.
- **What this means:** `raw-ctxr` is a 26.6.2-only workaround. On 27.2 the J616c needs a padded
  Mach-O Stage 1 (128 MiB window, `kmutil configure-boot --compress`), with Linux at EL2 in the
  window (the kernel has `CONFIG_ARM64_CTXR_EXECMEM`): Aurora's M4 path and upstream's `macho` mode
  (#238). On 26.6.2 with aura b13 the padded object looped silently on this Mac (9.29, 9.31); it
  hasn't been tried with aura `v1.0.0b17` on 27.2 firmware.
- **Fix tested by hand: a padded Mach-O Stage 1 boots** (2026-11-28). The installer's enrolled raw
  image (`operation-2C50C120-…/stage1`: aura `v1.0.0b17` raw, its configuration block filled for this
  ESP and `;m1n1/boot-ctxr.bin`, 59 bytes from the build) was wrapped and padded with aura's own
  `tools/macho_boot_object.py --execute-window` (128 MiB window, 16 MiB slot, upstream's
  `ExecuteWindow` sizes): 153,190,400 bytes (151,437,312 a hole), MD5 `13e78b27…`, sha256
  `9e6dce03…06d1`; `kmutil inspect`: `kcbz 0`, `kcrz 153141248`, `kcwf 153141248`, the figures of
  9.31's padding. Enrolled by Allan from One True Recovery with `go-oms30-macho.sh` (on the stub's
  Data volume, `oms30/`; it checks the OS type, the volume and that Kernel CTRR is disabled, then runs
  `kmutil configure-boot -c … --compress`; `--undo` re-enrolls the raw image). **The Mac booted past
  Stage 2 into Omarchy's first boot** (disk encryption setup), where the raw object had been refused.
  On 26.6.2 with aura b13 the padded object had looped silently (9.29, 9.31); on 27.2 with
  `v1.0.0b17` it boots.
- **What this means for the build:** the J616c leaves `raw-ctxr` for upstream's `macho` mode on
  27.2, with aura `v1.0.0b17`'s Mach-O Stage 1. Not yet in the build: the installed Mac carries a
  hand-enrolled boot object.

### 9.60 The desktop stays black: the kernel refuses the 32-core J616c's 27.2 GPU firmware (OMS-30, 2026-11-28)
- **Symptom:** after the disk encryption step of owner setup the panel stays black with the
  backlight on; Caps Lock toggles, a text console (Ctrl+Option+fn+F7) shows a login prompt, and a
  normal boot stops on the console after "Started Locale Service". The Limine menu (`timeout: 1`)
  took no input from the built-in keyboard.
- **Getting a shell:** a one-time `systemd.unit=rescue.target SYSTEMD_SULOGIN_FORCE=1` boot line, in
  place of Omarchy's quiet options, written into the ESP's `limine.conf` from macOS with
  `tools/esp-overwrite-same-size.py` (same 1,564 bytes, the difference padded into the first comment
  line; Limine's config checksum is not enrolled, `++CONFIG_B2SUM_SIGNATURE++` all zeros). macOS 27.2
  still cannot mount the FAT ESP, so it was read with `dd` and the tool's FAT reader. The install
  unlocks its disk with a key file on Boot (`rd.luks.key=…:UUID=4f4d5801-424f-…-0001`), so no
  password prompt appears.
- **What the rescue shell showed:** the GPU node (`/proc/device-tree/gpu@288000000`, no `status`, so
  enabled) reaches Linux, so aura `v1.0.0b17` (with aura#450's T6041 calibration hand-off) did not
  switch it off. `aurora` is loaded, but `/sys/class/drm` has only the display (`card1`, eDP, DP,
  HDMI), no render node. The driver logs, per probe:
  `unsupported GPU firmware build: TEXT 0x64000 DATA 0xcc000 entropy 0x5d88c/0x5d96f sha256
  c65e9d34de7fa3301a7e2244e55a96ba7950840c1f38db7c2fa5008e916e29dd`, then its admitted images
  (`Apple GFX 26B123 for T6041 (normalized loaded image)`, the 25G83 ones, 25F84) and `GPU firmware
  image not admitted: EINVAL` / `Unsupported GPU firmware image (reported macOS version
  Some([27, 2, 0]))`. Hyprland then has no GPU to start on.
- **Why:** `drivers/gpu/drm/asahi/hw/t6041.rs` (omacom/linux-aurora `3058cc5c`, and aurora-silicon/linux
  main as of `6b6b1e6a`) admits the 26B123 image twice, with the 40-core and the 32-core
  configuration ("a 32-core part runs `t6041_25g83::CONFIG` on both 25G83 and 26B123"), but lists only
  one measured image, the 40-core J616C's (`cc4cb828…903b`). iBoot fills part of the loaded TEXT per
  Mac, which is why 25G83 lists a separate 32-core J616C measurement; 26B123 has none. The measured
  digest was the same on all 10 probes over two boots (the previous boot's journal and this one),
  read as text from the logs saved to the ESP; it was misread off a photo first (`1f30` for `1f38`).
- **Fix under test:** add the 32-core J616C's measurement to `BUILD_26B123`'s images
  (`patches/linux-t6041-26b123-32core.patch`, on omacom/linux-aurora `3058cc5c`). Built as edge's
  `linux-aurora 7.3.0.aurora1-1.1` (omarchy-pkgs' PKGBUILD with the patch in `source`, `pkgrel=1.1`,
  so it sorts above edge's `-1` and below a future `-2`) with `bin/build` in the Lima VM. Not yet
  installed. Upstream, this belongs in aurora-silicon/linux (AGENTS.md's routing table).
- Also seen in the rescue boot: `snd-soc-macaudio sound: Speaker volumes unlocked`, so the new
  `96-speakersafetyd-j616.rules` starts speakersafetyd; and `[drm] format XR24 … not supported` /
  `No compatible format found` from apple-drm on the console framebuffer, harmless for fbcon.
- **The patched kernel admits the GPU** (2026-11-28): `linux-aurora 7.3.0.aurora1-1.1` (sha256
  `005928fe…b954`, `aurora.ko` carrying the new entry) fetched over the LAN in the rescue shell
  (Wi-Fi by `iwctl`, DHCP from a runtime `/run/systemd/network` file, since rescue mode starts
  neither) and installed with `pacman -U`; its hooks rebuilt the UKI, Stage 2 and `limine.conf`.
  With `systemd.debug_shell` in place of the quiet options (same-size ESP write again, the new
  `limine.conf` being 1,644 bytes), a root shell on tty9 during the normal boot showed:
  `GPU firmware build: Apple GFX 26B123 for T6041 (normalized loaded image, 32-core J616C)`,
  `GPU firmware: macOS 27.2 (26B123, iBoot mBoot-20457.41.3), 32 cores`, RTKit up,
  `[drm] Initialized aurora 1.0.0 for 28a600000.gpu on minor 1`, and `renderD128`.
- **Still black: owner setup draws nothing.** No unit failed; `omarchy-provision-owner.service` was
  running, with `sddm` and `graphical.target` waiting behind it. It runs the setup under
  `kmscon --vt=/dev/tty1 …` (Omarchy's `install/provisioning/kmscon.sh`, `omarchy_kmscon`).
  apple-drm offers the T6041 primary plane only formats with alpha on firmware 27
  (`drivers/gpu/drm/apple/plane.c`: `xrgb_is_alpha` → `dcp_overlay_formats`, "The firmware blends
  the X byte as alpha and ignores the opaque-X property", from linux#2492), and logs
  `format XR24 little-endian (0x34325258) not supported` / `No compatible format found`; the
  kernel console falls back to AR24 (`plane-0 … format=AR24`). kmscon's DRM backend asks for
  XRGB8888, so tty1 stays black. The same rule covers T8142 (M5) on firmware 27.
- **Fix tested by hand:** `exec kmscon --no-drm \` in `omarchy_kmscon` (backup `.oms30-bak`), then
  `systemctl restart omarchy-provision-owner`: the owner setup appeared on tty1. kmscon then draws
  through `appledrmfb`, as omacom/omarchy#20512 (open) does for Snapdragon's `msmdrmfb`.
- **Also from the debug shell, for later tasks:** `apple-ave … unexpected firmware segment sizes`
  (no hardware video decode on 27.2, OMS-4) and `ane_t6021 … H16 preload matches none of 6
  firmware profiles` (the Neural Engine refuses this Mac's 27.2 profile, the GPU's pattern).

### 9.61 Hyprland needs the alpha-format fallback too, and then the desktop runs on 27.2 (OMS-30, 2026-11-28)
- **After owner setup, a console again.** Setup finished (`useradd` for the owner at 15:10:39,
  `omarchy-provision-owner` exited 0); SDDM autologged in and ran `uwsm start … Hyprland`, which
  crash-looped (hundreds of `hyprlandCrashReport*.txt` in the owner's cache; the greeter's own
  Hyprland too, then `sddm-greeter-qt6` aborted in `createPlatformIntegration`). The crash reports:
  `ERR from aquamarine ]: GBM: Failed to allocate a GBM buffer: format XR24 isn't supported by primary
  backend` / `Couldn't allocate a gbm buffer with size [3456, 2234] and format XR24` / `Swapchain:
  Failed acquiring a buffer`. The same cause as kmscon's (9.60): the T6041 primary plane offers only
  alpha formats on firmware 27.
- **Prior work:** omacom/omarchy-pkgs#2739 (open, `aquamarine 0.16.0-1.2`, patch 0005 from
  hyprwm/aquamarine#496, which hyprwm auto-closed) allocates the alpha variant when the scanout plane
  lacks the opaque format, for the M5 Max. #2956 (open) proposes dropping it: the M5's driver was
  fixed to offer XRGB8888 ("since the a3l driver fix"), and the fallback made Hyprland 0.57.2 show
  frames two behind there. For T6041, linux#2492 chose alpha-only instead, the firmware ignoring the
  opaque-X property, and kernel PR #1873 (alpha-only on T6050) was closed unmerged. Edge now
  publishes its own `aquamarine 0.16.0-1.2` without 0005 (its library lacks the patch's
  `not offered by the scanout plane` message).
- **Built and installed by hand:** #2739's PKGBUILD (head `e285c152`) as `pkgrel=1.3`, built for
  aarch64 under QEMU on dev-machine-01 in omarchy-pkgs' builder image (`bin/build` fails there:
  `sudo` inside the emulated container has no effective uid 0, so the dependencies went in as root
  and `makepkg` ran under `runuser`). `aquamarine-0.16.0-1.3-aarch64.pkg.tar.zst`, sha256
  `35383b0b5af7a01973c8b70b8c60358bfb4474adc9cfc9e0aa554224b397ed60`, carrying the fallback message;
  fetched over the LAN from the F9 debug shell and installed with `pacman -U`, then `systemctl restart
  sddm`. **Hyprland started and the Omarchy desktop came up** on the internal panel at 3456x2234, with
  Omarchy offering "Setup Fingerprint Reader".
- **State of this install:** macOS 27.2 (26B123) system and stub; aura `v1.0.0b17` padded Mach-O
  Stage 1 (hand-enrolled) and Stage 2; `linux-aurora 7.3.0.aurora1-1.1` (patched); `aquamarine
  0.16.0-1.3` (patched); kmscon's `--no-drm` edit. Each is a row in AGENTS.md's hand-fix table. Still
  to do on the Mac: drop `systemd.debug_shell` from the boot line (`limine-update`), restore the
  kmscon file, then the checks.

### 9.62 omarchy update refuses the pinned Stage 2; the owner-boot-chain marker comes back (OMS-30, 2026-11-28)
- **Holds first:** an update would have replaced the patched `hyprland 0.57.2-7.1` with edge's
  `-9`, whose `hypr-startup-hold.patch` calls `Aquamarine::IOutput::showsAdoptedPicture`, which our
  aquamarine (#2739's base) lacks, and edge's next `linux-aurora` would drop the GPU fix. So the
  Mac's `/etc/pacman.conf` gained `IgnorePkg = linux-aurora aquamarine hyprland hyprpm
  omarchy-hyprland-titlebars` (Omarchy's template has no `IgnorePkg` line; the plugin's `-6` is
  built for edge's Hyprland). `checkupdates` then listed 15 routine updates (Omarchy, `omarchy-mac
  0.2.8`, `mesa-aurora`/`vulkan-aurora` 20261127, `avd-fw 0.2`, and others).
- **The typing glitch and its fix:** with aquamarine's fallback, Hyprland 0.57.2's
  `CMonitorState::ensureBufferPresent()` compared the AR24 buffer with the monitor's XR24 format on
  every commit and swapped in the swapchain's next, stale buffer: typed text appeared, vanished and
  reappeared (omarchy-pkgs#2956 measured the same on the M5).
  `patches/hyprland-alpha-variant-buffer-present.patch` compares the formats with the alpha bit
  ignored. Built natively on the Mac (14 cores, about two minutes) from omarchy-pkgs `167f408d`,
  the installed `0.57.2-7`'s PKGBUILD, as `0.57.2-7.1` (`hyprland-0.57.2-7.1-aarch64.pkg.tar.xz`,
  sha256 `39229656…c67b`); building from edge's `-9` failed on `showsAdoptedPicture`. Installed by
  Allan; typing is normal.
- **`omarchy update` then stopped:** "Apple Silicon boot check: M1N1
  /usr/local/lib/aura/m1n1-5a244b5bcbaf.bin is not owned by aura". `omarchy-apple-silicon-boot-check`
  (omarchy-mac-boot 20261123-1, line 778) requires the `M1N1=` file to be owned by the boot loader
  package. **Correction to 9.57:** the check reads the pin but does not verify a pinned Stage 2, so
  dropping the `owner-boot-chain` marker was wrong. With `/etc/omarchy-mac-boot/owner-boot-chain`
  (its directory did not exist yet) the update completed: "Skipping boot verification … The packaged
  check would fail: M1N1 … is not owned by aura". The derivation ships the marker again.

### 9.63 The 27.2 install checked: the desktop works, the Neural Engine and video decoder do not (OMS-30, 2026-11-28)
- **Reboot:** after `omarchy update` (9.62) and a check that `m1n1/boot-ctxr.bin` starts with the
  pinned aura `v1.0.0b17` Stage 2 (`cmp`), the Mac rebooted at 16:36 into the same stack:
  `7.3.0-1-1.1-ARCH`, `aquamarine 0.16.0-1.3`, `hyprland 0.57.2-7.1`, `mesa-aurora` 20261127. No
  failed units.
- **Working on macOS 27.2 (26B123) firmware:** GPU (32-core J616C image admitted, `renderD128`); 14
  cores; speakers (`speakersafetyd` active through `96-speakersafetyd-j616.rules`; Allan: sound
  plays); ambient light sensor (`aop-sensors-als` read 198.6 lux); camera (`apple-isp` with
  `isp_2224_01XX.dat`, `/dev/video0`; Allan: works); Touch ID (SEP up, "interrupt-driven capture";
  Allan: enrolment and `sudo` by finger work); x86-64 containers (Allan: `docker run --platform
  linux/amd64 alpine uname -m` prints `x86_64`).
- **Not working on 27.2:** the Neural Engine (`ane_t6021 … H16 preload matches none of 6 firmware
  profiles, error -8` / `H16 stage program refused before RUN`) and hardware video decode
  (`apple-ave 283100000.video-codec: error -EINVAL: unexpected firmware segment sizes`, probe fails,
  OMS-4). Both follow the GPU's pattern: this Mac's 27.2 firmware is not among what the drivers
  admit. For the upstream report with the GPU fingerprint.
- **What makes this install differ from the build** (AGENTS.md's hand-fix table): the
  hand-enrolled padded Mach-O Stage 1, the patched kernel, aquamarine and Hyprland with their
  `IgnorePkg` holds, and the `owner-boot-chain` marker. Owner setup's `kmscon --no-drm` edit was
  reverted after setup.

### 9.64 The display fix rebuilt on current edge, and sent upstream (OMS-30, 2026-11-28)
- **Upstream:** the GPU patch went to aurora-silicon/linux as a draft PR,
  aurora-silicon/linux#3496 (branch `fix/t6041-26b123-32core` on the `allanclempe/linux` fork, one
  commit on `main` `00fbe806`, the regenerated `patches/linux-t6041-26b123-32core.aurora-main.patch`).
  It's a draft because Aurora's pre-PR checklist wants a run at the PR head, and ours is on omacom's
  `3058cc5c`. Aurora's checklist forbids AI attribution (since 2026-11-21), so the PR carries
  Allan's `Signed-off-by` only. The other drafts in `docs/upstream/oms-30/` went to Allan's J616c
  Basecamp thread as one report.
- **Rebuilt on current edge,** since edge's Hyprland moved to `-9`, which needs aquamarine's
  `showsAdoptedPicture` (edge's `0.16.0-1.2`): `aquamarine 0.16.0-1.4` (edge's `-1.2` plus #2739's
  `0005`, applied last with `--fuzz=0`; the library carries both the fallback message and
  `showsAdoptedPicture`) and `hyprland 0.57.2-9.1` (edge's `-9` plus
  `patches/hyprland-alpha-variant-buffer-present.patch`), built natively on the Mac;
  `omarchy-hyprland-titlebars` moved to edge's `0.4.0-6`, which was built for `-9`. Hashes:
  aquamarine `5d52ab0c…237b`, hyprland `e4740d67…6592`.
- **Checked after a reboot (22:11):** desktop normal, typing normal, 0 failed units, 0 Hyprland crash
  reports since boot. Hyprland's log has the fallback (`GBM: XR24 not offered by the scanout plane,
  using AR24`) and no `ensureBufferPresent: no buffer or mismatched format`, which fired on every
  commit before the Hyprland patch.
- **Sent:** omacom/omarchy-pkgs#3854, "hyprland 0.57.2-10: keep the rendered frame when the scanout
  buffer is the alpha variant" (the patch, its `prepare()` line with a comment, a README paragraph,
  `pkgrel` 10), from the `allanclempe/omarchy-pkgs` fork.

### 9.65 The build for a zero-hand-step 27.2 reinstall (OMS-30, 2026-11-28)
- **Installer patch: the J616c takes upstream's Mach-O path.** Upstream's engine picks the Mach-O
  Stage 1 (`esp/aurora/stage1.macho`, padded by Recovery, enrolled with `kmutil --compress`) by chip,
  for every execute-window chip, unless the board has a `BOARD_STAGE1` entry; there is no firmware
  gate on that path. The patch's `j616cap` `BoardStage1` entry and its `raw-ctxr` routing
  (`BOARD_CONFINED_RAW_STAGE1`, `confined_raw_stage1()`, the Recovery staging row, the Recovery
  app's `rawCtxr` mode, and 9.58's `mac-image-check` exception) are gone; those files are upstream's
  again, so the Recovery app is unchanged. Kept: the J616c's admission, the 27.2-only firmware entry
  (`IPSW("27.2", …)` naming only `j616cap`, its minimum 27.2) and the camera tuning collection. The
  patch went from 21 files to 11 (+322/-40). `test/all` (77, 491, 327, 36; upstream's own tests that
  send `j616cap` down the Mach-O path pass again) and `image-builder/test/all` pass. Engine renamed
  `v0.9.2-omarchy.20261128.dd74a03c9b7d`; its archive size and digest are the previous build's
  until it is rebuilt on macOS.
- **Derivation:**
  - inputs are now `EDGE_OUT ROOTFS STAGE1 STAGE2 PKGS OUT`: no Recovery input, since the edge
    payload is built from the patched tree;
  - `STAGE1` is aura `v1.0.0b17`'s Mach-O object, wrapped unpadded from `aura-raw.bin` with aura's
    `tools/macho_boot_object.py`, replacing edge's `esp/aurora/stage1.macho`; its sha256 is recorded
    after wrapping;
  - Stage 2 goes to `boot.bin`, `boot-ctxr.bin` and `boot-j700.bin` only;
  - `PKGS` adds the three patched builds (`linux-aurora 7.3.0.aurora1-1.1`, `aquamarine
    0.16.0-1.4`, `hyprland 0.57.2-9.1`), installed right after the edge pins and checked:
    `aurora.ko` admits the 32-core 26B123 image; `libaquamarine` has the fallback and
    `showsAdoptedPicture`;
  - `IgnorePkg = linux-aurora aquamarine hyprland hyprpm omarchy-hyprland-titlebars`;
  - `kmscon --no-drm` in the image's `kmscon.sh` (exactly one `exec kmscon \` line, checked; tested
    on a copy of the Mac's file);
  - `EDGE_PINS` moved to edge's current builds: `mesa-aurora`/`vulkan-aurora` 20261127,
    `omarchy-mac 0.2.8-1`, `speakersafetyd 3.0.0-1` (a major version; speakers to be checked on the
    reinstall), `omarchy-hyprland-titlebars 0.4.0-6`.

  Syntax and shellcheck as before. Not yet run.

### 9.66 The Hyprland fix narrowed to the monitor's own buffers, and retested (OMS-30, 2026-11-28)
A review of omacom/omarchy-pkgs#3854 (two reviewers, Claude Opus and Gemini Neon) found that the
9.62 patch accepted any buffer whose format differed from the monitor's only by alpha, a client's
direct-scanout ARGB8888 dmabuf included. On a plane that does offer XRGB8888, when `trySetFormat` or
`handleDSleave` resets the monitor's format while a client's buffer is still in the output state,
Hyprland would keep the client's buffer where it used to attach one from its swapchain, so "nothing
changes where the plane offers the opaque format" was not quite true. The patch now relaxes the
comparison only for buffers in the monitor's own swapchain (aquamarine's `CSwapchain::contains`,
present in v0.16.0); every other buffer must match exactly, as before.

`hyprland 0.57.2-9.2` (edge's `-9` plus the new patch, sha256 `2386c87e…cddcab0`) was built on the
Mac and installed over `-9.1`. After a reboot, with `-9.2` running: typing in a terminal and a
browser field on the internal panel shows no flicker, a 30 s 1080p60 test clip played full screen in
mpv to the end, Hyprland's log has no `mismatched format` line, and there are no core dumps.
The same run shows hardware video decoding working on 27.2: mpv used VA-API through
`libva-v4l2request` on the AVD (`decoding h264 via /dev/video12 [avd]`, `vaapi-copy`).

The derivation now pins `hyprland 0.57.2-9.2` (package sha256 `bf3b3153…beab64`), and the `PKGS`
input carries it in place of `-9.1`. The fix to #3854 (the new patch, its checksum, and its README
note under its own heading) is prepared but not pushed.

Later the same day: with Allan's go-ahead, #3854 was converted to a draft (the repository publishes
a non-draft PR once CI is green, and the patch does nothing until #2739 lands), the fix was pushed
as `106ab3c3`, and the description now says what the narrowed patch keeps and records the 9.2 test.

### 9.67 The zero-hand-step 27.2 build, made (OMS-30, 2026-11-28)
Built on the Mac's macOS 27.2 side, outputs in `build/oms30/` (`*2` folders and logs):
- **Stage 1:** aura `v1.0.0b17`'s `out/aura-raw.bin` wrapped with `tools/macho_boot_object.py`
  (no `--execute-window`): `out/stage1.macho`, 1,753,088 B, one `AURORA-S1-CFG01` block, sha256
  `51bbab87…cd5b`, pinned as `STAGE1_SHA256`. Recovery fills and pads it at enrollment.
- **Installer:** the clone reset to `e0aa53fd` (the old tree's diff kept as `old-installer-tree.diff`)
  and the 9.65 patch applied; `swift test` no failures, `Recovery/test-all.sh` 21 PASS. Engine
  `v0.9.2-omarchy.20261128.dd74a03c9b7d`: two rebuilds identical, 17,916,827 B, sha256
  `0efe9545…869d`, `engine_pin.py check` passes, `prepare-engine.py` reproduced it; the pin is in
  the patch, which matches the Mac's tree exactly. Recovery app rebuilt (upstream's; manifest
  `80bfcafe…700f`).
- **Edge inputs:** `channel_set=omarchy-edge-12db5036adbe`. Every `EDGE_PINS` version is still
  offered except `omarchy-hyprland-titlebars`: edge replaced `0.4.0-6` with `0.5.0-1`, which
  requires `hyprland=0.57.2` and so takes the patched 9.2 (the patch changes no header). Pin moved;
  not yet run on the Mac. Edge payload `omarchy-2026.11.28-…-edge-os-package.zip`, 3,687,569,343 B.
- **Derivation, three failures before it passed:**
  - "more than one kernel is installed": edge's image also ships `linux-aurora-headers`, whose
    `-1` kept `/usr/lib/modules/7.3.0-1-1-ARCH`. The kernel build of 9.60 also made
    `linux-aurora-headers 7.3.0.aurora1-1.1` (sha256 `f6495f24…b458`); it is now in `PKGS`, pinned
    and held in `IgnorePkg`. The installed Mac still has edge's `-1` headers, which match no
    installed kernel. A leftover module directory no package owns is now removed and logged.
  - "the kernel's GPU driver does not admit the 32-core J616c's 26B123 image", though the string
    is in `aurora.ko`: `module_has` piped the module into `grep -q` under `pipefail`, and grep
    stopping at the first match killed `cat` on the 7 MB module (status 141). GNU grep does the same
    with its output on `/dev/null`. It now counts matches; the Realtek firmware check too.
  - Passed in 209 s: every check, `hyprland 0.57.2-9.2`, `linux-aurora` and headers `1.1`,
    titlebars `0.5.0-1`, no `.pacnew`, root free 6.4 GB. Payload
    `omarchy-2026.11.28-aarch64-apple-silicon-mac-edge-j616c-dev-os-package.zip`, 4,093,147,840 B,
    sha256 `342e7bfb…21ab`; `mac-image-check payload edge` passes.
- **Catalog, app and package** (`build-installer2.sh`): catalog signed and verified, 36 models,
  the J616c's `installer_data-j616c.json` with `supported_fw: ["27.2"]`; app 2.3.21; package
  `build/oms30/Omarchy-J616c-Developer.pkg`, 4,120,529,298 B, sha256
  `21b0610dbc26d93c93351a38448dcf23034258188fc4b4b0c18e2e8180150001`. The 2.3.20 package of 9.58
  is kept as `Omarchy-J616c-Developer-2.3.20.pkg`.
- **First install attempt stopped at staging:** `destinationConflict("installer_data-j616c.json")`.
  The app stages into `~/Library/Application Support/org.omarchy.installer.developer/staging/<evidence
  revision>/` and refuses a file there that isn't the catalog's. This build kept 9.58's
  `j616c-dev.20261128`, so the folder held the 2.3.20 build's metadata and payload. Moved aside to
  `staging-old/j616c-dev.20261128-2.3.20`, with the app quit. `build-installer2.sh` now stamps
  each build's revision with the minute; untested whether the catalog accepts that form.

### 9.68 First boot stops: edge dropped SDDM (omarchy#20404); rebuilt on the day-before payload (OMS-30, 2026-11-29)
- **The 2.3.21 install, zero hand steps up to first boot:** the app, Recovery's own enrollment of
  the Mach-O Stage 1 (the step that failed on every earlier 27.2 attempt), Stage 2, the kernel,
  encryption and kmscon all came up. Then `omarchy-mac-first-boot` stopped: "Omarchy could not
  finish first boot: could not enable the display manager". Its log:
  `Failed to enable unit: Unit sddm.service does not exist`.
- **Cause:** omacom/omarchy#20404 (merged 2026-11-28 08:55 UTC) replaced SDDM with greetd's login
  screen and Plymouth with Omarchy's own boot splash, so channel `omarchy-edge-12db5036adbe` has no
  SDDM. `omarchy-mac-first-boot` (omarchy-mac-boot `20261123-1`, still on `main`) runs
  `systemctl enable sddm.service` in `stage_provisioning()`. Every Mac installed from current edge
  stops there. No issue or PR on omarchy-mac-pkgs mentions it yet; Allan raises it with the M team.
  The new greeter and splash run on sway (wlroots 0.20), which may hit the same missing XRGB8888
  on T6041 firmware 27 as Hyprland did (9.61); untested.
- **Rebuilt on the 2026.11.27 edge payload** (channel `omarchy-edge-4853c75f5f99`, 9.58), which
  predates #20404. The derivation upgraded only the pins (`mesa-aurora`/`vulkan-aurora` 20261127,
  `omarchy-mac 0.2.8-1`, `speakersafetyd 3.0.0-1`, titlebars `0.5.0-1`, `libfprint-git` with
  `libgusb`); the pins depend on `omarchy` unversioned, so Omarchy, SDDM and Plymouth stay at
  that payload's. That payload carries 9.58's Recovery app (manifest `c580897c…b55c`, which also
  knows `raw-ctxr`; its Mach-O path is upstream's). Payload
  `omarchy-2026.11.27-…-j616c-dev-os-package.zip`, 4,143,893,071 B, sha256 `53ead0fc…92ae`,
  passes `mac-image-check payload edge`. Catalog `j616c-dev.202611290018` (the minute-stamped
  revision is accepted); app 2.3.22; package `Omarchy-J616c-Developer.pkg`, 4,170,757,602 B, sha256
  `f9a8d8455dcee11c41871ad5858a637ef28c51415ac0c17f9ac152c13dd3faed`. 2.3.21's package kept as
  `Omarchy-J616c-Developer-2.3.21.pkg`.
- **Expected at the first `omarchy update`:** it brings #20404, whose migration enables greetd
  and rebuilds the boot image with the new splash. Omarchy snapshots before updating, and Limine
  lists the snapshots, so it can be rolled back.

### 9.69 The 2.3.22 install reaches the desktop on 27.2; the first-boot fix sent as omarchy-mac-pkgs#209 (OMS-30, 2026-11-29)
- **2.3.22 installed and on the desktop** (Allan, after removing the 2.3.21 install with
  `remove-oms30-install.sh`). Checked over Tailscale (`clempe-apple-macbookpro-1`): kernel
  `7.3.0-1-1.1-ARCH`, `aurora` admitted "Apple GFX 26B123 for T6041 (normalized loaded image,
  32-core J616C)", 32 cores; `aquamarine 0.16.0-1.4` logged "XR24 not offered by the scanout
  plane, using AR24" and `hyprland 0.57.2-9.2` no `mismatched format`; root on LUKS; no failed
  units, no core dumps. `speakersafetyd 3.0.0-1` active, with the `j616-convolver` speaker sink.
  `omarchy-hyprland-titlebars 0.5.0-1` installed (Omarchy loads it once a window floats).
  `IgnorePkg = linux-aurora linux-aurora-headers aquamarine hyprland hyprpm
  omarchy-hyprland-titlebars` and `/etc/omarchy-mac-boot/owner-boot-chain` in place. The ANE still
  refuses its firmware (digest `9189fac9…`, 9.63). Allan to confirm no hand step was typed.
- **The first-boot fix** (9.68's stop), on omacom/omarchy-mac-pkgs as draft #209 from
  `allanclempe:mac-first-boot-greetd` (Scott asked for it): where `greetd.service` is installed,
  `omarchy-mac-first-boot` runs `omarchy-system-login --reset` and enables greetd, else SDDM as
  before; greetd gets SDDM's first-boot gate and omarchy-mac's display wait; the external displays
  release before it. CI's Arch image, pinned runtime: omarchy-mac 147 ok, omarchy-mac-boot 310 ok,
  integration 61 ok; the new cases fail when SDDM is hard-coded or greetd's gate is removed. Not yet
  cold-booted: that needs a current-edge payload with this omarchy-mac-boot.
- **Cold boot, then the first `omarchy update`** (2026-11-29): the 2.3.22 install cold-booted to the
  desktop (00:39). `omarchy update` brought omarchy#20404 (`omarchy-dev` `4.0.0.r8446` →
  `4.0.0.r8557`), installing `greetd 0.10.3-2.1`, `sway 1:1.12-4` and `wlroots0.20 0.20.2-1.2`; its
  migration enabled greetd and disabled SDDM (`display-manager.service` → `greetd.service`) and
  carried the autologin over (`initial_session` for `clempe`, `service = "omarchy-login"`). After
  the reboot (00:42) greetd is active and signed Allan straight into Hyprland on seat0; no failed
  units, no core dumps. The `IgnorePkg` holds kept `linux-aurora`/`-headers 1.1`,
  `aquamarine 1.4`, `hyprland 9.2` and titlebars `0.5.0-1`. greetd's login screen therefore works
  on the T6041 firmware-27 display through Omarchy's own migration. With Allan's confirmation of no
  typed hand step, this is OMS-30's acceptance run on 27.2.
- **Allan confirms zero hand steps** (2026-11-29): nothing typed outside the installer and setup
  screens. OMS-30's acceptance run on 27.2 passes. AGENTS.md's status, hand-fix rows and installed-Mac
  section now describe this install (ESP `nvme0n1p4` PARTUUID `e137146e-a21b-4886-9c40-b3b147beb20a`,
  Boot `nvme0n1p5` PARTUUID `86be6da2-3349-4860-8f08-4a140735c657`, root LUKS `nvme0n1p6` PARTUUID
  `562477b6-8933-4dd3-8347-c491da74f024`, copied from `lsblk`).
- **#209 reviewed:** Marcelo (maralcbr) reviewed `1be7a41` (the council's four fixes: `enable --force`,
  greetd's config synced before `pending` goes, a real `systemctl --root` hand-off test) and asked for
  the greeter after logout and an SDDM Mac updated to current edge. Both checked on this install: the
  update above, and after logout greetd's Omarchy login screen signed Allan in through `omarchy-login`
  (greeter session 08:24:32, login 08:24:38). As the greeter's Hyprland exits, the `greeter` user's
  `xdg-desktop-portal-hyprland` segfaults (in `libwayland-client`); the login is unaffected. His
  leftovers in `48ad4d7`: `speaker-owner-test.sh` also covers a greetd image, and three comments name
  the display manager; CI image 147/311/62 ok. The asahi-fresh `verify` script and the runtime pin
  (before #20404) are proposed as follow-ups. Reply posted on #209. Still draft until the cold boot.

### 9.70 A build for #209's cold boot: the post-#20404 payload with the greetd first boot (OMS-30, 2026-11-29)
- **Packages** built natively on the Mac from edge's own recipes, retargeted only at
  omarchy-mac-pkgs#209's head `48ad4d7` on `allanclempe/omarchy-mac-pkgs`, with their `check()`
  suites: `omarchy-mac-boot 20261128-0.1` (with edge's `user4k.patch`; 316 ok; sha256
  `921d4d08…285bbd`) and `omarchy-mac 0.2.8-1.1` (147 ok; sha256 `d4fb26c7…37f2`). Both sort above
  edge's `20261123-1` and `0.2.8-1` and below the release that will carry the fix, so they are not
  held. In `PKGS` and `PATCHED`.
- **Derivation:** a runtime that ships `greetd.service` now needs a first boot that enables it, or
  the build stops. The final version check now takes a `PATCHED` build in place of its edge pin (it
  stopped on `omarchy-mac 0.2.8-1.1` first). Run on 9.67's 2026.11.28 payload (channel
  `omarchy-edge-12db5036adbe`, post-#20404, whose first boot stopped at SDDM in 9.68): passed, payload
  sha256 `9dccfee3…b6a9`, `mac-image-check payload edge` passes.
- **Package:** catalog `j616c-dev.202611290848`, app 2.3.23,
  `build/oms30/Omarchy-J616c-Developer.pkg`, 4,133,088,919 B, sha256
  `1dfc80edaa04801a8cc63fe89a77b870dd8fea871d8c9bd5f74af8cdf9ec2a75`. 2.3.22's kept as
  `Omarchy-J616c-Developer-2.3.22.pkg`. `remove-oms30-install.sh` points at the 2.3.22 install
  (stub `BBD3DA18…`, ESP `E137146E…`, Boot `86BE6DA2…`, root `562477B6…`, matching `lsblk` there).

### 9.71 2.3.23's cold boot: #209 works; an untrusted asahi-alarm key made pacman prompt (OMS-30, 2026-11-29)
- **#209 on hardware:** a fresh 2.3.23 install (the post-#20404 payload that stopped at SDDM in
  9.68) passed first boot, owner setup and encryption to the desktop: `greetd` is
  `display-manager.service`, SDDM not installed, no failed units, Allan signed in on seat0
  (`clempe-apple-macbookpro-2`). `omarchy-mac-boot 20261128-0.1`, `omarchy-mac 0.2.8-1.1`.
- **Not zero hand steps, from the test build:** owner setup sat on a blank kmscon screen twice
  (after the welcome, and at 94% during the re-key) until a key was pressed, and Tailscale's install
  failed with `database 'asahi-alarm' is not valid`. Owner setup's log has two pacman prompts,
  `:: Import PGP key 12CE6799A94A3F1B5DDFFE88F576553597FB8FEB? [Y/n]`, each answered by Allan's
  Return (the second just before "LUKS re-key complete"); first boot's `platform-setup.sh` hit the
  same prompt. Cause: the test packages are main's code (#155, "Trust no asahi-alarm key on a Mac":
  first boot no longer imports the key) in edge's recipes, which still make both packages depend on
  `asahi-alarm-keyring`; `omarchy-mac-drop-asahi-alarm` keeps `[asahi-alarm]` while anything
  requires the keyring, so the repository stayed without a trusted key. A release of #155 must drop
  that dependency from both recipes in the same step. Allan ran `pacman-key --populate asahi-alarm`
  (hand step), after which pacman and Tailscale worked.
- Separately, pacman inside owner setup reads the console: an interactive prompt there is invisible
  behind kmscon's screen and stalls setup.

### 9.72 aurora-silicon/linux#3496 run at the head: aurora main plus the 32-core image (OMS-30, 2026-11-29)
- **Rebased** onto aurora `main` `3a6d1542` (it moved 255 commits; `main` now admits 26B123 twice,
  once per core layout, but its image list still holds only the 40-core J616C's digest, so the
  32-core part is still refused). The patch applies unchanged; the review's comment fix (one
  comment per image) and a commit message quoting `main`'s actual refusal ("unsupported GPU
  firmware build", "Unsupported GPU firmware image (reported macOS version Some([27, 2, 0]))",
  ENODEV) are folded in: `0d298aa7` on `allanclempe/linux` branch
  `test/t6041-26b123-32core-main`. The PR branch still has `1afe55d`.
- **Built** natively on the Mac with edge's `linux-aurora` recipe and config, source switched to
  that commit (as a tarball), `pkgrel=1.2`: `linux-aurora` sha256 `29dbb77c…f5b6`, headers
  `127777c6…880e`, kernel `7.3.0-1-1.2-ARCH`. `main`'s new bindgen check warns that the recipe's
  `bindgen-kernel.py` does not preserve empty-struct alignment; the Rust drivers built anyway. The
  first attempt failed because copying the recipe with `git show` dropped `bindgen-kernel.py`'s
  executable bit.
- **Booted** (2026-11-29 10:22): "GPU firmware build: Apple GFX 26B123 for T6041 (normalized
  loaded image, 32-core J616C)", "GPU firmware: macOS 27.2 (26B123, iBoot mBoot-20457.41.3), 32
  cores", `[drm] Initialized aurora 1.0.0`, `renderD128`; greetd signed in, Hyprland renders on
  `card1`, no `mismatched format`, no core dumps. Kernel errors against the `1.1` baseline: none new
  (the AVE line now prints the segment sizes; the GPU statistics-ring and SEP matching errors are
  absent).
- **One failed unit, not from the patch:** `speakersafetyd` panics on every start, "Could not lock
  elem Speaker Volume Unlock … Operation not permitted", with the kernel's "Speaker Volume Unlock
  refused: not selected on Speaker Protection Interface". aurora-silicon/linux#3479 (merged) locks
  the volume only after root selects the protection interface, which Aurora's speakerguardd does
  (#117) and edge's `speakersafetyd 3.0.0` does not. Edge meets it when its kernel moves past
  #3479. SELinux: not applicable (Omarchy has none).
- **Speakers on `main`** (hand step on the test kernel only): a drop-in,
  `/etc/systemd/system/speakersafetyd.service.d/60-oms30-select-legacy.conf`, with
  `ExecStartPre=-+/usr/bin/amixer -q -c AppleJ616 cset name='Speaker Protection Interface' 'Speaker
  Volume Unlock'`. Without `+` the write runs as the unit's `speakersafetyd` user (only
  `CAP_SYS_NICE`) and the kernel refuses it (`amixer` exit 1, "element write error: Operation not
  permitted"); with it, speakersafetyd starts cleanly (J616 config, 6 speakers), the `j616-convolver`
  sink is back, the speakers play, and no unit has failed. The durable fix belongs in `omarchy-mac`,
  for any card with the control, before edge's kernel moves past #3479.
- #3496 force-pushed to `0d298aa`, description replaced (head run, regression check), marked ready.
- **The durable speaker fix, tested:** `omarchy-mac` change on omarchy-mac-pkgs branch
  `speaker-volume-unlock-selection` (`a4b2a48`, not pushed): `/usr/lib/omarchy-mac/select-speaker-volume-unlock`
  (platform check, then writes "Speaker Volume Unlock" only on cards with "Speaker Protection
  Interface") run by a speakersafetyd drop-in, `ExecStartPre=-+`. CI image: omarchy-mac 153 ok
  (new test; it fails if the helper writes to every card), omarchy-mac-boot 309, integration 61.
  On the Mac, the two files installed in place of the hand drop-in, then a reboot (fresh bind) on
  `7.3.0-1-1.2-ARCH`: the helper ran as root and exited 0, speakersafetyd active, no "Volume Unlock
  refused", speakers play, 0 failed units.
- Sent as omacom/omarchy-mac-pkgs#210 (2026-11-29), from `allanclempe:speaker-volume-unlock-selection` at `a4b2a48`.
- **The Mac stays on `7.3.0.aurora1-1.2`** (aurora `main` `3a6d1542` plus #3496) as a soak, with
  #210's helper and drop-in installed by hand (`/usr/lib/omarchy-mac/select-speaker-volume-unlock`,
  `/etc/systemd/system/speakersafetyd.service.d/60-omarchy-mac-volume-unlock.conf`). Delete both
  before an `omarchy-mac` release with #210 is installed (pacman refuses the unowned helper). Back to
  `1.1`: `sudo pacman -U ~/build/oms30/k11/*.pkg.tar.zst`, then reboot.
- **`omarchy update` on the soak** (2026-11-29 11:00): `omarchy-dev` to `4.0.0.r8591`, all green; the holds kept kernel `1.2`, aquamarine `1.4`, Hyprland `9.2`, and #209's packages stayed. After the reboot: 32-core GPU image admitted, greetd and speakersafetyd active, 0 failed units, no core dumps.

### Sections 9.73 to 9.91: Touch ID on the J616c, carried from the OMS-2 branch (2026-11-29)

- These sections were written on the `oms-2-touch-id-and-the-secure-enclave` branch (PR #21, and
  OMS-28's PR #23 into it) between 2026-11-18 and 2026-11-20, numbered 9.38 to 9.56 there, while
  main went on to use the same numbers. They are carried here unchanged except for the numbering:
  each section number is 35 higher, cross-references included (9.41 there is 9.76 here). None of
  their references means one of main's sections with the old number. PR #21 was closed unmerged:
  the work is in main another way. The J616c's Touch ID went upstream as
  omacom/omarchy-mac-pkgs#160, now merged, and main's image ships it through OMS-30's pinned
  omarchy-mac 0.2.8 and libfprint-git -6. The patches, the `build-touchid-packages` script and the
  derivation changes these sections describe stayed on that branch; `tools/touchid-probe.sh` came
  over.

### 9.73 Touch ID: the kernel is ready, Omarchy's path doesn't reach the J616c (OMS-2, 2026-11-18)
- Read from the packages and sources, nothing run on the Mac yet. The report (2026-11-14) has `/dev/sep-bio` absent, no fprintd or libfprint, and `apple,mesa-fingerprint` unclaimed.
- **Kernel and Stage 2 are ready.**
  - `linux-aurora 7.3.0.aurora1-40` builds the SEP driver as a module (`apple-sep.ko`, `apple_sep`), with a `T6041/J614c, J616c` profile. In aurora-silicon/linux's `profile.rs` that profile is T6040's (the J616s): warm attach, the Mesa sensor (`0x3356`) on spi2 at `0x429108000`, a nonce session with a sealed root key, xART guard 1. Its doc comment cites the J614c's ADT; no J614c or J616c hardware result is recorded.
  - The J616c device tree has `sep@406600000` with `status = "disabled"`, as every T60xx tree does. The driver enables the node and its DART itself, through an OF changeset, once its profile matches (`dt.rs`). The fingerprint node at `/spi@429108000/fingerprint@0` is `okay` and names `apple/mesacal-j616c.bin` and `apple/msrk-j616c.bin`.
  - The pinned Stage 2 (aura `94d8e6e4`) keeps iBoot's warm SEP registration on every chip after M1 and seeds the RNG from the ADT. Through the tree's `sep` alias it reserves the SEP firmware and publishes the LocalPolicy and iBoot manifests (`dt_set_sep`).
  - The kernel's SEP biometric interface is v5 (`bio.rs`), as the J604 bring-up found.
- **Omarchy's own Touch ID path doesn't reach the J616c.** omarchy-mac (omacom/omarchy-mac-pkgs) turns Touch ID on only with the owner's agreement, through Omarchy's fingerprint setup (`omarchy-lifecycle-dispatch enable-fingerprint`). It uses Omarchy's `libfprint-git`, whose aarch64 build carries Aurora's SEP driver as a patch, and stock `fprintd`. On this Mac its `touchid-eligibility` fails three ways before anything loads:
  - it looks for the sensor under `/soc` only, so it answers `none`;
  - its board list has no `apple,t6041`;
  - it reads `firmware-name` with `tr -d '\0'`, running the J616c's two names together.

  It also rebuilds only the Neo's sensor root key. And the shipped `libfprint-git` patch accepts interface v4 only (`AURORA_BIO_IFACE_VERSION 4`), so on Aurora's 7.3 kernel it can't drive Touch ID on any Mac. omacom/omarchy-pkgs#2737 is a test pin for v4 and v5.
- **Upstream already has most of it for the M4 Pro.** Draft omacom/omarchy-mac-pkgs#140, "Offer Touch ID on the 16-inch M4 Pro (J616s)", on `28abebe`: it finds the sensor at the root, reads each `firmware-name` entry, admits `apple,j616s` on T6040, and rebuilds both the FSC2 calibration and the MSRk root key from the factory records asahi-installer leaves on the ESP (`asahi/all_firmware.tar.gz`), sealed for chip `00006040` and checked against this Mac's iBoot System Container. Its author reports enrol, `verify-match` and a match after a cold boot on a J616s.
- **Aurora's own stack, `aurora-sep` 1-25, stays out of the image.** It pulls `fprintd-aurora` and `libfprint-aurora`, and leaves `/etc/default/update-m1n1` alone; only Aurora's `install-aurora-sep.sh` edits that file. But it loads the SEP at every boot with xART writes on, without asking. It makes a short power-button press suspend (`logind.conf.d/50-aurora-sep.conf`; the Touch ID sensor is the power button). It adds `pam_fprintd` to sudo and polkit through a pacman hook. And it conflicts with the `libfprint-git` Omarchy's fingerprint setup installs.
- **Decided (Allan):** Omarchy's path, with a staged hardware trial. The image ships no SEP stack; the owner turns Touch ID on through Omarchy's fingerprint setup.
- **`patches/omarchy-mac-touchid-j616c.patch`**, on #140's head `b4d5c2f`:
  - eligibility admits `apple,j616c` on `apple,t6041` beside the J616s, through one `sealed_board` check; the 14-inch J614c stays unsupported until tried;
  - enable rebuilds both files with `--chip 00006041`;
  - `touchid-root-key` accepts `00006041`;
  - `disable-fingerprint` deletes `msrk-j616c.bin`;
  - the README says so.

  A new test section covers eligibility (available, then no calibration and no root key as the records go), both files rebuilt root-only (`0600`), an M4 Pro seal refused on the M4 Max, a J614c and a J616s-on-T6041 unsupported, and disable deleting the key. It fails when the J616c is given the M4 Pro's chip. omarchy-mac's suite: 124 ok, none failing. shellcheck (`-S warning`, v0.10.0) reports the same warnings as #140's head, none new.
- **`tools/touchid-probe.sh`** is the trial's first stage. Without `--load` it only reads: the tree, the packages, omarchy-mac's eligibility and status, the calibration files, and the kinds of factory record on the ESP (a seal named by chip only). With `--load` it loads `apple_sep` with `xart_writes=0 provision_keybag=0 trusted_keys=0 filevault_api=0`, never opens `/dev/sep-bio`, and prints the driver's diag attributes (profile, attach, key store, identity source, policy) and its kernel log, and warns if `diag/policy` doesn't show the four options it gave. UUIDs and long hex runs are replaced in every line it prints, a line naming an ECID, serial, digest or nonce is withheld and counted, and an unknown factory record prints as `other`. Any further SEP step needs a reboot first: the driver takes one attach per boot. Whether the enclave also starts clean after the reboot is for the trial to show.
- **Still to do:**
  - the probe, on the Mac;
  - then, after a macOS backup and a read-only image of the iBoot System Container, the patched omarchy-mac's enable, an enrol, a match, and a match after a cold boot;
  - `libfprint-git` with v5;
  - whether the installer's `all_firmware.tar.gz` carries `com.apple.factorydata` on an M4 install.

  The questions are with the M team and Aurora.
- **The image is unchanged.** Nothing here goes into `tools/derive-j616c-image`: Touch ID reaches the J616c only through an omarchy-mac release with #140 and this patch, and a `libfprint-git` with v5. Until then the image's omarchy-mac reports the J616c's Touch ID as `none`, and the gap stays documented. For the trial, the patched scripts are copied to the Mac by hand; that is a test step, not a hand fix for the build table.

### 9.74 Touch ID probe, read-only checks on the acceptance install (OMS-2, 2026-11-18)
- Allan ran `tools/touchid-probe.sh` without `--load` at the Mac. A CDN cache served the version from before the review fixes, so its factory-record listing printed record names in full. They carry the Mac's ECID and component serial numbers, so that output stays off the repo. What follows has no identifiers.
- As 9.73 predicted:
  - kernel `7.3.0-1-40-ARCH`; `sep@406600000` disabled; the fingerprint node `okay`, naming `apple/mesacal-j616c.bin` and `apple/msrk-j616c.bin`;
  - `/chosen/apfs-preboot-uuid` present, and the `iBootSystemContainer` link present;
  - `apple_sep` not loaded, and no libfprint, fprintd or `aurora-sep` installed;
  - omarchy-mac `0.2.3-2`: eligibility `none`, no status file, no agreement, no keybag;
  - no calibration or root key installed.
- **The factory records are on the ESP.** `/boot/efi/asahi/all_firmware.tar.gz` holds `com.apple.factorydata`, with one `MSRk`, one `FSC2`, one seal for chip `00006041` and two trust objects: what #140's path rebuilds the J616c's calibration and root key from. The old version's closing line "has no com.apple.factorydata" was the SIGPIPE false negative that review finding F7 fixed; the listing above it contradicts it.
- **Also there:** the camera module's factory calibration record (`iCCl`), and others (`appv`, `fCfg`, `dCfg`, `ADCL`, `HmCA`, `sePk`, `lcrt`, `pcrt`, `scrt`, and their `mansta`/`mandev` manifests). So the installer already keeps `iCCl` on the ESP: relevant to OMS-26 and to the camera calibration question for the team.
- Next: `--load` with the current probe, then a reboot.

### 9.75 The Secure Enclave attaches on the J616c, read-only (OMS-2, 2026-11-18)
- `tools/touchid-probe.sh --load` (the version at `1cfdfa5`, sha256 `976810ca…99d7d`, root-owned copy) was run over Tailscale SSH through a sudoers rule Allan added for that path only. It loaded `apple_sep` with `xart_writes=0 provision_keybag=0 trusted_keys=0 filevault_api=0` on the acceptance install, about 35 hours after boot. This is the first recorded run of the T6041 profile on hardware.
- **The driver's diag attributes:**
  - `profile T6041/J614c, J616c`, `boot warm`, `protocol variant5`, `abi 3`;
  - `attach attached` in 824 ms, `ready_ms 3112`, `keystore open`;
  - 12 endpoints: `cntl sbio scrd sse hdcp xars sks xarm hibe pnon skdl stac`;
  - `os_identity chosen`, from `/chosen/apfs-preboot-uuid` (policy `identity_source=dt`);
  - `xart disabled`, and the policy shows the four options as given;
  - `matching blocked`, as a read-only load always reports; `keybag`, `touchid`, `sensor_attach` and `restore` stay `unknown`, since `/dev/sep-bio` wasn't opened (present, not opened);
  - `hwrng registered`, `xarm_failures 0`, `unhandled_messages 0`.
- **The kernel log:**
  - the driver applied its changeset (the DART with offset `BIT(40)` and range `0..4 GiB`, then the SEP node, `status okay`);
  - it found the shared xART store as one APFS-resolved `.gl` extent, with 170 slots, 12 live records, 0 malformed, 0 duplicate and 0 repaired, writes disabled;
  - "created a new host-state store";
  - 7 endpoints advertised in 18 messages, then "ready in 3112 ms: 12 endpoints … key store open".
- **What stayed:** the host-state store is a file on Linux's own disk, `/var/lib/aurora-sep-host-state.bin` (2,359,296 bytes, root, `0600`), not shared state; there is no keybag. It survives the reboot, and the probe's header now says so.
- **`xart_guard 0`.** The kernel `-40` runs the J616c with the xART guard off (`diag/xart_guard 0`; policy `xart_guard=0`), although the profile in aurora-silicon/linux's current source inherits T6040's guard 1. With writes disabled the guard changed nothing here. For the enrol stage it means a write could rewrite xART session records that Linux didn't create, unless `xart_guard=1` is set. omarchy-mac's options file sets only `xart_writes=1 provision_keybag=1`. Whether to add `xart_guard=1` for the trial is open, and goes with the Aurora question on the T6041 profile.
- Next: Allan reboots, as the driver takes one attach per boot. Then the enrol stage, after a macOS backup and a read-only image of the iBoot System Container.

### 9.76 Touch ID enrols and matches on the J616c, through Omarchy's own setup (OMS-2, 2026-11-18)
- After a reboot (the driver takes one attach per boot), the trial pieces were staged in a `0700` directory on the Mac (checksums compared at both ends) and installed by one script Allan ran with sudo:
  - `libfprint-git 1:1.94.100.r10.g6f9479c-6`: omacom/omarchy-pkgs#2737's aarch64 CI build, SEP interface v4 and v5, sha256 `dbfb8b8f…a96a`;
  - Arch's `fprintd 1.94.5-2`, installed first, so Omarchy's setup wouldn't put the repo's v4-only `-5` back;
  - the four scripts from `patches/omarchy-mac-touchid-j616c.patch` over omarchy-mac 0.2.3-2's own; the installed copies matched omarchy-mac-pkgs `ea0097a`, and those files are unchanged up to #140's base `28abebe`;
  - `/etc/modprobe.d/zz-oms2-xart-guard.conf`: `options apple_sep xart_guard=1`. The `-40` kernel runs the J616c with the guard off (9.75); this keeps Linux from rewriting xART records it didn't create.

  With them, eligibility answered `available` (the installed scripts said `none`). The undo, `undo-trial.sh`, puts omarchy-mac's scripts back and removes the two packages and the guard file. It doesn't undo the enclave's state.
- Before any write, the iBoot System Container was imaged read-only from Omarchy (9.2 MB compressed, kept off the repo, `0600`). Allan chose no macOS backup: nothing on macOS needs keeping, and a DFU restore plus a fresh install (OMS-14) is an acceptable worst case. FileVault's state is unchecked.
- **`omarchy-setup-security-fingerprint`, unchanged Omarchy, end to end:**
  - consent;
  - `touchid-enable` rebuilt `apple/mesacal-j616c.bin` (130,831 bytes) and `apple/msrk-j616c.bin` (11,252 bytes) from the factory records on the ESP, sealed for `00006041`, both root `0600` under `/usr/lib/firmware/updates`;
  - it recorded the agreement (`/etc/omarchy-mac/touchid-on`, `xart_writes=1 provision_keybag=1`) and loaded `apple_sep`, which created the keybag;
  - enrolment took about ten touches, the first refused as "a wet finger";
  - **verify: "✓ Matched."**;
  - then the sudo, polkit and lock screen configuration.
- **The driver after it:**
  - `touchid ready`, `sensor online`, `sensor_attach attached`, `keybag present`, `restore empty` (no earlier enrolment to restore);
  - `xart enabled`, `xart_guard 1`, `xart_guard_list loaded`, **`xart_guard_refusals 0`**, `xarm_failures 0`;
  - `matching unverified`, which is what a warm-attach Mac reports with the guard on and nothing refused yet;
  - omarchy-mac's status: `ready`; `fprintd` active.
- **The kernel log:**
  - user 1000 then had one enrolled identity in the enclave;
  - the match ran under the `device-owner-biometry` unlock policy, which read satisfied after it;
  - the lockout record was saved, and the template update persisted (user, then master).

  So keybag creation, enrolment and a match all passed under the guard with no refusal: the case XART-SAFETY.md lists as untested for a warm-attach Mac. The same log shows macOS's user (501) in the enclave, locked before first unlock, as expected.
- The verify log line names the enrolled template's id as a list of hex bytes, which the probe's filter didn't catch; it now replaces byte lists of eight or more too. The id isn't recorded here.
- Still to do:
  - sudo and the lock screen with a finger;
  - a match after a cold boot (the enclave restoring the enrolment);
  - Touch ID and keychain in macOS;
  - the test report's `sep.attach`, `touch-id.ready` and `touch-id.unlock`.

### 9.77 Touch ID after a reboot: restored, and matched twice under the guard (OMS-2, 2026-11-18)
- Allan rebooted the Mac (a restart, not a power-off), then used sudo after `sudo -k` and unlocked the lock screen with his finger. Both worked.
- **The driver at this boot:**
  - `restore restored`, `touchid ready`, `sensor_attach attached`, `keybag present`, omarchy-mac status `ready`;
  - `xart_guard 1`, `xart_guard_list loaded`, `xart_guard_refusals 0`, `xarm_failures 0`, `matching unverified`.
- **The kernel log:**
  - at 21.7 s: "xART guard level 1: 10 session records exist, 0 created by Linux; the other 10 are protected";
  - at 24.9 s: the master, owner and user catacombs all `Restored`, and the lockout record `EmptyTolerated`;
  - at 25.6 s: "Touch ID: restored 1 enrolled identity/identities; enrolment survived reboot";
  - at 45 s and 51 s: two matches, each with the unlock policy satisfied (generations 2 and 3), its lockout record saved and its template update persisted.
- So creating the keybag, enrolling, matching, and matching after a restart left Linux with no session records of its own, and the guard refused nothing. On this warm-attach Mac, guard level 1 doesn't stand in the way of using Touch ID: XART-SAFETY.md lists that as untested.
- Still to do:
  - one boot from full power-off during the soak week;
  - Touch ID and keychain in macOS;
  - the test report.

### 9.78 The J616c's Touch ID goes upstream, stacked on #140 (OMS-2, 2026-11-18)
- **Sent upstream:** [omacom/omarchy-mac-pkgs#160](https://github.com/omacom/omarchy-mac-pkgs/pull/160), "Offer Touch ID on the 16-inch M4 Max (J616c)". It's one commit from the fork `allanclempe/omarchy-mac-pkgs`, branch `oms-2-touchid-j616c`, with the evidence from 9.76 and 9.77. It targets #140's branch `touchid-j616s` (omacom's own repo, at `b4d5c2f`), so it shows only the J616c change and retargets to `main` when #140 merges.
- Allan sent it without asking #140's author first.
- Before sending, the comment that called the J616c "admitted untried" now says both boards have enrolled, matched and matched after a restart. The two local commits became one.
- omarchy-mac's suite: 124 ok, none failing. `patches/omarchy-mac-touchid-j616c.patch` is that commit's diff against `b4d5c2f`.
- **What a fresh install still waits on:** #140 and #160 in an omarchy-mac release, and a `libfprint-git` with SEP interface v5 (#2737 on omarchy-pkgs).

### 9.79 Corrections to 9.74–9.78 and the guard left open (OMS-2, OMS-27, 2026-11-18)
- **9.78 was wrong about the comment.** The squash committed the J616c change without the reworded comment: the edit stayed in the working tree, so #160 went up still saying the J616c is "admitted untried". The rewording is now its own commit on #160 (`35a4fe7`, "Say the J616c has been tried"), and `patches/omarchy-mac-touchid-j616c.patch` is regenerated from it.
- **#160 claimed polkit.** Its description said sudo, polkit and the lock screen work with a finger. Only sudo and the lock screen were tried (9.77); the setup configured polkit, but no polkit prompt has been tried. The description now says so.
- **The guard is a hand step, and nothing ships it.** Every write in 9.76 and 9.77 ran under `xart_guard=1`, from a hand-made `/etc/modprobe.d/zz-oms2-xart-guard.conf`. The `-40` kernel runs the J616c with the guard off (9.75), omarchy-mac's agreement writes only `xart_writes=1 provision_keybag=1`, and #160 doesn't set it. So a fresh install with #140, #160 and a v5 libfprint would run with the guard off, which wasn't tried with writes on. 9.78's list of what a fresh install waits on lacks this. OMS-27 tracks it: Aurora's default for T6041, or `xart_guard=1` from omarchy-mac. AGENTS.md's hand-fix table has a row for it, and `patches/README.md` says the trial ran with the guard on.
- **Sources for two claims:**
  - "XART-SAFETY.md" in 9.76 and 9.77 is Aurora's xART safety document: `tools/aurora-sep/XART-SAFETY.md` in aurora-silicon/linux, also shipped as `/usr/share/doc/aurora-sep/XART-SAFETY.md` in `aurora-sep`. Its guard section lists matching and keybag creation under guard 1 on a warm-attach Mac as untested.
  - "Review finding F7" in 9.74 was the first review of PR #21 (allanclempe/omarchy-m4#21). It found that the old probe piped `tar` into `grep -q` under `pipefail`, so a long listing could end early with SIGPIPE and print "has no com.apple.factorydata" falsely.
- **The probe's filter** also hides two-digit byte lists separated by commas or with `0x` prefixes, and any bracketed list of 8 or more numbers, decimal or unpadded hex, as Rust's `{:?}` and `{:x?}` print a slice. Its matches stop at word boundaries. 9.76's template id was space-separated two-digit hex, which the earlier pattern already caught. `tools/tests/touchid-probe-redact-test.sh` has 15 cases: spaces, colons, commas, `0x`, decimal and unpadded lists, hex runs, UUIDs, withheld lines, and the lines that must be kept.
- **#160 now targets `main`**, not #140's branch. Allan's call: a PR based on another PR's branch can be lost or tangled if that branch is squash-merged or deleted. omacom uses both styles (#156 is based on #155's branch; #145 targets `main` and says "Depends on #144"). #160 now opens with a note: "Depends on #140 (head `b4d5c2f`). The first commit is #140; the last two are this change. Merge #140 first." It shows #140's commit until #140 merges, and is mergeable.

### 9.80 #160 turns the xART guard on for the J616c (OMS-27, 2026-11-18)
- Allan chose to have omarchy-mac set the guard, rather than wait for Aurora's kernel default. Both reviewers recommended it, and it ships the configuration that was tried (9.76, 9.77).
- **The commit** is [omacom/omarchy-mac-pkgs#160](https://github.com/omacom/omarchy-mac-pkgs/pull/160) `eb80585`, "Turn the xART guard on for the 16-inch M4 Max (J616c)". On a J616c, the owner's agreement now writes `options apple_sep xart_writes=1 provision_keybag=1 xart_guard=1`. Both writers do it: `touchid-enable`, and `enable-fingerprint` for a Mac agreed before the options file existed.
  - Other Macs keep the kernel's level, since the guard blocks matching on M1-family Macs.
  - A later kernel that defaults T6041 to guard 1 makes the option a no-op.
- **Tests:** the consent test asserts both writers add the guard on a J616c, and the existing assertions keep every other Mac's line without it. The new assertions failed before the change. omarchy-mac's suite: 124 ok, none failing. shellcheck reports nothing new.
- **#160's description** now says it writes the guard, and its note counts three commits of its own after #140's. `patches/omarchy-mac-touchid-j616c.patch` is regenerated. The AGENTS.md hand-fix row now points at #160: the hand-made `/etc/modprobe.d/zz-oms2-xart-guard.conf` on this Mac becomes redundant once omarchy-mac ships #160.
- The question to Aurora on `-40`'s default stays open, and goes in the team post.

### 9.81 Touch ID after a boot from full power-off (OMS-2, 2026-11-18)
- Allan shut the Mac down and started it again: the previous boot's journal ends with `poweroff.target` and `systemd-poweroff.service` queued, not a reboot. He then used sudo with his finger, and it worked.
- **The driver at this boot:**
  - `touchid ready`, `restore restored`, `xart_guard 1`, `xart_guard_refusals 0`, `matching unverified`;
  - at 18.1 s: "xART guard level 1: 10 session records exist, 0 created by Linux; the other 10 are protected";
  - at 22.0 s: "Touch ID: restored 1 enrolled identity/identities; enrolment survived reboot";
  - at 32.7 s and 39.3 s: two matches, each with the unlock policy satisfied (generations 2 and 3).
- So the enrolment survives a boot from full power-off as well as a restart (9.77). Still open on OMS-2: macOS's own Touch ID and keychain, and the report.

### 9.82 Touch ID goes into the image: pinned omarchy-mac and libfprint-git builds (OMS-28, 2026-11-19)
- Done means a clean reinstall, and Touch ID on the soak-test Mac rests on hand changes (9.76). So the derivation now installs what those hand changes did, as packages pacman owns. Allan's decisions: build them ahead of the derivation and pin them by sha256, as Stage 2 is; give omarchy-mac a pkgrel just above the repo's.
- **omarchy-mac is 0.2.3, not #160's tree.** #140 branched from omarchy-mac-pkgs `28abebe`, where omarchy-mac is 0.2.6; omacom's `[omarchy]` still ships 0.2.3 (`ea0097a`). Building #160's head would bring 0.2.4–0.2.6 to the J616c untried, and its recipe insists on the tree's own version. Instead, #140's and #160's script and test changes go onto `ea0097a` (`patches/omarchy-mac-0.2.3-touchid-j616c.patch`). It's what the soak-test Mac runs, plus #160's guard.
  - The four scripts and the consent test applied with a three-way merge. The README change was left out, since it conflicts with 0.2.3 and isn't needed to run.
  - On `ea0097a` with the patch, every omarchy-mac test file gives the same result as without it, except the consent test (6 ok to 8 ok). `setup-test.sh` stops on this Linux host either way.
- **`tools/build-touchid-packages`** takes omacom/omarchy-pkgs at #2737's head `2f4d1968`, whose omarchy-mac recipe is master's 0.2.3-2 (`f9d0eda`). It adds the patch to omarchy-mac's recipe as pkgrel `2.1`, and runs omarchy-pkgs' own `bin/build --mirror edge --arch aarch64`, in omacom's builder image, as their CI builds a package.
- **Building it here, on x86_64 under qemu-user, took two fixes.**
  - This host's qemu binfmt had flags `PF`, without credentials, so `sudo` in the builder container failed ("effective uid is not 0"). With Allan's OK it was re-registered from `tonistiigi/binfmt:qemu-v9.2.2`, now `POCF`. Undo: `sudo systemctl restart systemd-binfmt`, or a reboot.
  - Both packages' `check()` then failed for qemu's reasons. libfprint's umockdev tests couldn't read a pty's attributes, and a USB transfer timed out. omarchy-mac's lock test finds its waiting `flock` by command line, which qemu prefixes. So on a non-aarch64 host the script first runs omarchy-mac's Touch ID tests natively (8 ok), then replaces each recipe's `check()` with one that says it was skipped. libfprint's tests ran in omacom's native aarch64 CI at this commit. A native build runs every `check()` unchanged.
- **The packages** (`BUILDINFO` records the inputs and how the tests ran):
  - `omarchy-mac-0.2.3-2.1-aarch64.pkg.tar.zst`, sha256 `e5cc85eb2975e40078dce8bf9dc7ecc253a2ca8d0a8304d567611efab807c1fb`. Its eligibility admits `apple,j616c`, both options writers add `xart_guard=1`, and the source revision is `ea0097a`.
  - `libfprint-git-1:1.94.100.r10.g6f9479c-6-aarch64.pkg.tar.zst`, sha256 `856fab055b76bc8858be27453d30a3d70b2ea51d1f6ddb94cd8df2feebc62daa`. It has the same file list, metadata, and SEP and interface-version strings as #2737's CI build, which runs on the soak-test Mac.
- **`tools/derive-j616c-image`** takes the package directory as a new sixth input and checks both packages against `TOUCHID_PINS`. It stops if `[omarchy]` offers anything other than omarchy-mac `0.2.3-2` and libfprint-git `-5`. Then it:
  - installs both packages, then `fprintd` and `usbutils`, so Omarchy's fingerprint setup installs nothing (its `pacman -S` could put the v4-only `-5` back);
  - checks that the installed omarchy-mac admits the J616c and writes the guard, and that no Touch ID agreement or options file is in the image;
  - adds `fprintd-aurora` to `IgnorePkg`. It declares `replaces=fprintd`, and with `[aurora]` first, `-Syu` would otherwise swap it in, and its `libfprint-aurora` would push `libfprint-git` out. That's the same trap as `m1n1-aurora`. The soak-test Mac doesn't have this line yet, since only new images get it.

  shellcheck reports nothing new in the derivation or the build script.
- **Not yet:**
  - a run of the derivation, which needs the Lima VM on the macOS side;
  - a fresh install from that image, where Omarchy's setup offers Touch ID and enrols with no hand step;
  - a first `omarchy update` after it;
  - macOS's own Touch ID check (OMS-2) before installing.

### 9.83 Review of the Touch ID image work: corrections and what's open (OMS-28, 2026-11-20)
- **libfprint's interface test now runs in emulated builds.** 9.82's build skipped all of libfprint's `check()` under qemu-user, including its Aurora interface test, the plain-Python check of the v4 and v5 handling that is the point of `-6`. Only meson's umockdev device tests fail under qemu. So the build script now keeps the interface test and skips only `meson test`.
  - For the pinned build, the test was run natively here on the same sources: libfprint `6f9479c` with omarchy-pkgs `2f4d1968`'s patches, applied as the aarch64 `prepare()` applies them. It passed.
  - The device tests ran in omacom's native aarch64 CI at that commit.
- **Five scripts in the 0.2.3 patch, not four.** 9.82 counted four, but the 0.2.3 patch touches two entrypoints and three libs (plus the consent test); `patches/README.md` now says five. 9.76's four was right: those were the scripts before #160 added `enable-fingerprint` (9.80), and they're what the soak-test Mac got.
- **The pins can't be rebuilt byte for byte.** Each package records its build date, so `tools/build-touchid-packages` gives new sha256s on every run, and the derivation refuses those, by design. Rebuilding means re-pinning `TOUCHID_PINS` on purpose. The derivation needs the pinned files themselves. They are in `~/aurora-m4-work/oms28-touchid-pkgs` on dev-machine-01, and have to reach the Lima VM for a derivation run. Where they're kept for good is open.
- **The derivation's checks:**
  - The `[omarchy]` version check now runs beside the `[aurora]` pin check, before anything is installed, and lists every mismatch in one message.
  - Both options writers (`touchid-enable` and `enable-fingerprint`) are checked for `xart_guard=1`, not just one.
  - A package the repo no longer offers is now reported in that message. Under `set -e`, a failed `pacman -Si` used to stop the run silently; that applied to the existing `[aurora]` loop too.
- **The image's pacman.conf** has `LocalFileSigLevel = Optional`, as the soak-test Mac shows, so `pacman -U` of the unsigned local packages works.
- **The soak-test Mac still lacks the `IgnorePkg` guard.** It runs `fprintd` and `libfprint-git -6` installed by hand (9.76), and its pacman.conf ignores only `m1n1-aurora`. Its next `omarchy update` would replace `fprintd` with `fprintd-aurora`, and `libfprint-aurora` would push `libfprint-git` out. Until it's reinstalled from an image with the line, it needs this, with Allan's approval:
  ```
  grep -n '^IgnorePkg' /etc/pacman.conf
  sudo sed -i 's/^IgnorePkg = m1n1-aurora$/IgnorePkg = m1n1-aurora fprintd-aurora/' /etc/pacman.conf
  pacman-conf IgnorePkg
  ```
  The first line should print `IgnorePkg = m1n1-aurora`, and the last should list both names. The undo is the same `sed` with the two patterns swapped.
- `docs/aurora-package-audit.md`'s Touch ID row now says what the image has. The README lists `tools/build-touchid-packages` and says the derivation needs the pinned packages.

### 9.84 macOS's Touch ID after Linux's enrolment (OMS-2, OMS-28, 2026-11-20)
- Allan booted the Mac into macOS (26.7.3) after the Linux enrolment (9.76), two restarts and a boot from power-off (9.77, 9.81), and tried Touch ID there. **It works.** Linux's keybag creation, enrolment and matches, all under xART guard 1 with no refusal, left macOS's own Touch ID intact.
- `fdesetup status`: **FileVault is On.** So the guard mattered: with FileVault on, a wrong write to the shared xART store can stop macOS from starting (9.73).
- That closes the last open check on OMS-2's Touch ID trial. Still open on OMS-2: the test report, which picks Touch ID up at its next run.

### 9.85 Touch ID's packages built natively, every test run, and re-pinned (OMS-28, 2026-11-20)
- With the Mac in macOS, `tools/build-touchid-packages` ran natively in the Lima VM `omarchy-builder` (aarch64) from branch head `548f58a`, under `caffeinate`. The output is in `build/oms28/touchid-pkgs` on the Mac, next to the other build outputs. That answers where the pinned files live; nothing is published.
- **Natively, every `check()` ran and passed.** `BUILDINFO` says "each package's check(), natively".
  - libfprint-git: the Aurora interface test, then meson's tests, 132 ok and 0 failed. These are the umockdev device tests qemu couldn't run (9.82).
  - omarchy-mac: its whole suite, 117 ok and 0 failed, including `setup-test.sh`, which stops on dev-machine-01.
- **The new pins** replace 9.82's emulated builds, with the same inputs (omarchy-pkgs `2f4d1968`, omarchy-mac-pkgs `ea0097a` plus the patch `11d68ed8…`):
  - `omarchy-mac-0.2.3-2.1-aarch64.pkg.tar.zst`, sha256 `65e5717edeaa64859f3eb562182d76e463b7ea6a85f63c5f749a94894264e76c`;
  - `libfprint-git-1:1.94.100.r10.g6f9479c-6-aarch64.pkg.tar.zst`, sha256 `4a78586a805987cd0e78d5be15a05240915f02a9e33d986863c0db4d5ac70aff`.
- Next: the derivation in the VM with these, on the inputs of the OMS-24 acceptance image (9.34).

### 9.86 The derivation with Touch ID (OMS-28, 2026-11-20)
- **Run:** `tools/derive-j616c-image` at `b08a735`, in the Lima VM under `caffeinate`, on the OMS-24 acceptance image's inputs:
  - the 2026-11-13 edge payload (`~/work/out`) and its rootfs (`alarm-rootfs-42a4eeaa…`);
  - Aurora's key from `build/alarm-pkgs/aurora-alarm.asc`;
  - the Recovery app with `raw-ctxr` from `build/oms24/recovery`;
  - Stage 2 from `build/aura-stage2-94d8e6e/build/aura.bin`;
  - plus `build/oms28/touchid-pkgs` (9.85).

  The script and log are in `build/oms28/` on the Mac.
- **Passed in 236 s.** `[aurora]` still offers exactly `AURORA_PINS`, and `[omarchy]` still offers omarchy-mac `0.2.3-2` and libfprint-git `-5`, so neither repo has moved since 9.34.
  - Installed: `omarchy-mac 0.2.3-2.1`, `libfprint-git 1:1.94.100.r10.g6f9479c-6`, `fprintd 1.94.5-2`, with every boot-chain, Mesa, audio and firmware pin as before.
  - No `.pacnew`, and no replacement prompt in pacman's log. The only warnings are mkinitcpio's usual "possibly missing firmware" ones.
  - The J616c, guard and no-agreement checks passed, and `IgnorePkg` is `m1n1-aurora fprintd-aurora`.
- **Payload:** `omarchy-2026.11.13-aarch64-apple-silicon-mac-edge-j616c-dev-os-package.zip`, 4,023,953,102 bytes, sha256 `23e98f324bec620acbf6aede39c2dd90102df9993a30dffb6f5ca2ba89fe8e34`, in the VM's `~/work/j616c-out-oms28`.
- **Next:**
  - `mac-image-check`, the developer catalog, the app (version above the installed 2.3.18) and the package, as in 9.34;
  - then a fresh install, where Omarchy's fingerprint setup offers Touch ID and enrols with no hand step, followed by the first `omarchy update`.

### 9.87 The installer with Touch ID (OMS-28, 2026-11-20)
- **Built on the Mac** by `build/oms28/build-installer.sh` (log `build/oms28/build-installer.log`), from the `work/omi-oms24` checkout. Nothing has changed `patches/j616c-installer.patch` since OMS-24.
  - **Payload check:** `mac-image-check payload edge` in the VM: "ok - the edge mac image payload meets the contract". As in 9.29, the checker refuses the `-j616c-dev` name, so it ran on a symlink under the standard edge name, with a copy of the metadata naming that file. The derivation's output is root-owned, and `protected_hardlinks` refuses a hard link to it.
  - **Developer catalog:**
    - OMS-24's inputs with evidence revision `j616c-dev.20261120` and `latest_version` 2.3.19;
    - the same engine (`v0.9.2-omarchy.20261116.87a727c96a25`) and J616c metadata (`supported_fw` cut to 26.6.2, as the derivation's metadata hasn't changed since 9.34);
    - the new payload.

    `make-unsigned-catalog.py --developer`: 36 models, sequence 1795119450, sha256 `e28577df…07aa`. It was signed with the local key and verified against the trust root, with 4 offline artifacts.
  - **App** 2.3.19 (build 2611192017), `OMARCHY_DEVELOPER_BUILD=1 OMARCHY_OFFLINE_BUILD=1`. Its embedded payload is `23e98f32…8e34`, the derivation's (9.86).
  - **Package:** `build/oms28/Omarchy-J616c-Developer.pkg`, 4,050,089,112 bytes, sha256 `a2ab4389ce6768b2fbf386bd8891378a16204fc7183494505fe2e6334ce04112`.
- **Next, Allan's:** remove the current install (OMS-23), install this package, then the Recovery step, first boot and owner setup. Then:
  - `omarchy-setup-security-fingerprint` should offer Touch ID and enrol with no hand step;
  - then the first `omarchy update`, then the report.

  A fresh install gets a new volume group, so a new OS identity lane in the enclave. The old Linux enrolment is orphaned, and Touch ID is set up again.

### 9.88 The acceptance install removed, for the Touch ID reinstall (OMS-28, 2026-11-20)
- Read from macOS first: Omarchy's four partitions after macOS:
  - `disk0s3`, the 6 GB stub container `disk3`;
  - `disk0s4`, the ESP, PARTUUID `B2E659A5-FD54-454E-A7BF-75A3FA15D04A`;
  - `disk0s5`, Boot, `9D4A6C2A-2925-4563-AD03-C63C37147581`;
  - `disk0s6`, Root, 128.8 GB.

  The ESP's and Boot's PARTUUIDs match AGENTS.md's known-good values.
- Allan removed them with `diskutil` (OMS-23: the app still can't): `apfs deleteContainer disk3`, then `eraseVolume free none` on `disk0s4`–`s6`. Afterwards `disk0` holds the ISC container (`disk0s1`), macOS (`disk0s2`, 719.8 GB), 274.9 GB free, and macOS Recovery (`disk0s7`).
- Gone with the root: the soak-test install's hand changes (9.76), and the read-only iBoot System Container image from 9.76. macOS's Touch ID was checked after the Linux enrolment (9.84), so it wasn't needed.
- Next: install `build/oms28/Omarchy-J616c-Developer.pkg` (9.87).

### 9.89 The fresh install offers Touch ID; the first update asks to replace the boot scripts (OMS-28, OMS-37, 2026-11-20)
- Allan installed `build/oms28/Omarchy-J616c-Developer.pkg` (9.87) into the freed space, then went through the Recovery step, first boot and owner setup.
- **Touch ID was offered on the first boot, and enrolled and matched.** No package was installed and no file edited by hand: OMS-28's goal. The image's omarchy-mac `0.2.3-2.1`, libfprint-git `-6` and fprintd carried it.
- **The first `omarchy update` stopped at a prompt:** replace `asahi-fwextract` with `[omarchy]`'s `aurora-fwextract`? That breaks zero hand steps, and accepting it would have been unsafe:
  - `aurora-fwextract 0.9.2-1` (omacom-packaged, built 2026-11-17, after 9.33's first update) replaces, conflicts with and provides `asahi-fwextract`, and depends on `aurora-scripts` and `lzfse`.
  - `aurora-scripts 20261023-1`, also new in `[omarchy]` on 2026-11-17, replaces and conflicts with `asahi-scripts`. The image pins Aurora's `asahi-scripts 20261023-9`.
  - Compared file by file, omacom's `aurora-scripts` lacks `bootchain.py`, `bootchain_arch.py`, `aurora-stage2-commit`, the Stage 2 trial units and their preset, and `stage2-sign-hook`, and has a different `update-m1n1` and `95-m1n1-install.hook`. Taking it would replace the Stage 2 builder and trial the update policy relies on (OMS-13, OMS-17), and its hook could rebuild `m1n1/boot-ctxr.bin` at once.
- Allan answered no. The derivation's pin checks didn't catch it: they watch `[aurora]`'s pinned builds and `[omarchy]`'s omarchy-mac and libfprint-git, not a new `[omarchy]` package that replaces a pinned `[aurora]` one.
- OMS-37 tracks it: `IgnorePkg` for `aurora-scripts` and `aurora-fwextract` (the `m1n1-aurora` precedent), a derivation check for any repo package that replaces or conflicts with a pinned one, and a question to the M team.

### 9.90 After the "no": the update stops, and nothing changed (OMS-37, 2026-11-20)
- After Allan declined `aurora-fwextract`, pacman asked to remove `asahi-scripts`. That's the conflict `aurora-scripts` brings. Declining that too ended the update.
- **Read over Tailscale SSH (`dev-machine-mac-2`, the fresh install):** pacman's log shows both attempts stopping at "starting full system upgrade", before any transaction. Nothing was installed or removed, and no hook ran. `asahi-scripts 20261023-9` (Aurora's) and `asahi-fwextract 0.9.2-1` are still installed. Kernel, aura, omarchy-mac `0.2.3-2.1` and libfprint-git `-6` are as installed, with no pacman lock left behind. `IgnorePkg = m1n1-aurora fprintd-aurora`, as the image sets it.
- **What pulls `aurora-scripts` in:** `[omarchy]`'s `omarchy-mac-boot 20261104-2`. Its only dependency change from the installed `-1` is `asahi-scripts` → `aurora-scripts>=20260127.1`. Aurora's `asahi-scripts` provides only `aurora-stage2-ctxr-slot` and `aurora-stage2-trial`, so it can't satisfy that. `[omarchy]`'s own `aura` and `m1n1-aurora` builds need it too, but the image ignores or outranks them. Only `omarchy-aurora-firmware` depends on `omarchy-mac-boot`, and on any version.
- **So holding the boot scripts means holding `omarchy-mac-boot` at `20261104-1` as well:** `IgnorePkg` gains `aurora-scripts aurora-fwextract omarchy-mac-boot`. The rest of the pending update (60 packages) goes through. Proposed as a hand fix on the Mac, with a backup of `/etc/pacman.conf` and its undo. The image's version of the fix is OMS-37.

### 9.91 The update with the holds: past the boot scripts, stopped by PipeWire (OMS-37, OMS-38, 2026-11-20)
- With `IgnorePkg = m1n1-aurora fprintd-aurora aurora-scripts aurora-fwextract omarchy-mac-boot` (9.90), `omarchy update` passed the boot scripts with no prompt:
  - "ignoring package replacement (asahi-fwextract => aurora-fwextract)";
  - "ignoring package replacement (fprintd => fprintd-aurora)";
  - "omarchy-mac-boot: ignoring package upgrade (20261104-1 => 20261104-2)";
  - omarchy-mac `0.2.3-2.1` and libfprint-git `-6` kept as newer than `[omarchy]`'s.
- **Then it failed on dependencies:** "installing spandsp (3.1.1-1) breaks dependency 'libspandsp.so=2-64' required by pipewire-audio".
  - Arch's `[extra]` moved `spandsp` to 3.1.1 (`libspandsp.so=4`) and rebuilt PipeWire as `1:1.6.11-2`.
  - The installed PipeWire set is `[extra]`'s `1:1.6.11-1`, which needs `libspandsp.so=2`.
  - `[aurora]`, first in pacman.conf, carries `pipewire-audio 1:1.6.10-1.6`, so pacman never offers `[extra]`'s rebuild, but takes `spandsp` from `[extra]`.

  This is the collision the package audit predicted (OMS-18). It's unrelated to Touch ID or the boot scripts. OMS-38 tracks it.
- **Proposed hand fix for the soak-test Mac:** hold `spandsp` at 0.0.6 too. It leaves the working audio stack exactly as installed, and nothing in the pending update needs `spandsp` 3. The alternative, pulling `[extra]`'s PipeWire `1.6.11-2` explicitly, changes the audio packages, so it waits for OMS-38's decision.

### 9.92 The video encoder admits its 27.2 firmware: device 25 in the new table (OMS-48, OMS-4, 2026-11-29)
- **Correction to 9.60 and 9.63:** `apple-ave` is the video *encoder*. Hardware decode is the AVD
  (`apple-avd`) and works on 27.2 (9.66). Checked again today on the `1.2` soak: ffmpeg decoded a
  1080p H.264 clip through VA-API on `/dev/video12 [avd]`, 90 of 90 frames, 0 decode errors, with
  Omarchy's own `libva-v4l2_request-avd 1.3.r11.r169.gc653eaa-2`. OMS-4 is closed.
- **Nobody upstream had it:** aurora-silicon/linux `main` (`5fb37b42`) and its open PRs admit no
  27.2 encoder build for T6041, nor for the M4 Pro. #3304 (merged today) enables T6041's second
  encoder and reads CRCs per node, but admits only 25G83 (TEXT 0x14c000). #3496 (the 32-core GPU
  image, 9.72) is now merged into `main`.
- **The CRC:** computed from the encoder firmware in Apple's public Mac16,5 27.2 (26B123) image,
  fetched by HTTP range requests and kept privately (none of it is in this repo). The method
  reproduces the driver's known CRCs (25G83 M4 Max `9a080cad`, 26B123 M4 `99fc929a`). The M4 Max's
  26B123 build is the firmware version the M4 runs on 27.2: TEXT 0x154000 CRC **`05baded1`**, DATA
  0x130000. Aura records `aurora,ave-text-crc32 = 05baded1` in `/chosen`, so the J616c's loader
  leaves the word at TEXT 0x4224 zero; our own trace gives the same CRC. The M4 Pro's build has
  TEXT 0x154000 and DATA 0x12c000; with no M4 Pro here, it's left out.
- **The device number:** the 27.2 firmware numbers the M4, M4 Pro and M4 Max chips 23, 24 and 25,
  and boots each as the device of the same number, as every 27.2 entry in `main` does (T8132 23/23,
  T8122 17/17, T8112 12/12, T8103 7/7). So the M4 Max's build boots as device 25 with handshake
  type 25. In 25G83 the M4 Max was chip 26, device 28; `main` boots it as device 27 (the M4 Pro's)
  with type 25, which works. The first write-up of this bullet got the 25G83 numbers wrong, though
  it gave the same 25/25; the review on PR #31 caught it. An M4 Pro 27.2 entry would need device 24.
  The upstream patch justifies 25 from the 27.2 builds' pattern and the hardware run alone.
- **The patch** (`patches/linux-t6041-26b123-ave.patch`, on `main` `5fb37b42`): a T6041 `next_build`
  variant for 0x154000/0x130000 with CRC `05baded1` and boot word 0x4224, device 25, type 25, the
  `26B123` command layout, and a KUnit case. The host tests (`tests/run.py`, `run-input.py`,
  `run-ipc.py`, `run-recovery.py`) pass. The review's fixes after the Mac run changed only the
  variant's comment and one KUnit assertion (the reasoning above), nothing at runtime. At that point `checkpatch --strict`'s one error was the missing
  `Signed-off-by`, and KUnit had not run (UML lacks `ARCH_APPLE`); both are settled below.
- **Built and run on the Mac:** the 9.72 recipe copied to `~/build/oms48/k-ave`, source switched to
  aurora-silicon/linux `5fb37b42` (as a tarball) with the patch in `source`, `pkgrel=1.3`.
  `linux-aurora` sha256 `e8c44849…d384374`, headers `adfb4d1d…6b521b`. Allan installed it with
  `pacman -U` and rebooted into `7.3.0-1-1.3-ARCH`:
  - `apple-ave 283100000.video-codec: firmware build 26B123 (TEXT 0x154000 CRC 05baded1, DATA 0x130000)`,
    `/dev/video14`; the firmware starts on the first encode with device 25, and the DARTs show 0 unsafe
    streams before and after.
  - 1080p30 testsrc2 clips, 60 frames each, all decoding with no error, PSNR per frame against the
    source: ffmpeg `h264_v4l2m2m` (Main) average 45.2 dB, min 42.5; `hevc_v4l2m2m` (Main) 46.3/44.4;
    `v4l2-ctl` with `video_b_frames=3` (3 I, 15 P, 42 B), H.264 45.6/42.5 and HEVC 46.5/44.4.
    ffmpeg's wrapper ignores `-bf`, so its clips are I and P only.
  - Against the `1.2` boot: no new kernel error, the two AVE refusal lines gone, 0 failed units, no core
    dumps, speakersafetyd and greetd active, the 32-core GPU image admitted. `ave1` stays disabled, as
    #3304 expects with aura b17.
- **The upstream version** (2026-11-29, Allan's go-ahead): rebased onto aurora main `c3fbd236`. The
  comment and commit message now justify each value from our own evidence: the ADT sizes, the CRC the
  loader records, the 27.2 builds' device numbering and the hardware run. Nothing cites Apple's image,
  as aurora-silicon's IP policy requires. Human `Signed-off-by`, no AI attribution (AGENTS.md's rule);
  `checkpatch --strict` 0/0/0. A KUnit comment that named the M4 Pro's 27.2 sizes (known only from
  the image) now names the M4's, which the driver already has. The commit is allanclempe/linux
  `07ab25e0`, branch `fix/t6041-ave-26b123`. (`51d9b4b2` on `fix/ave-t6041-26b123` is the same
  change before that comment.)
- **KUnit:** `kunit.py run --arch=arm64` with `--kunitconfig=drivers/media/platform/apple/ave`, built
  with LLVM 18 and run under QEMU on the Mac: 53 of 53 pass, `ave_t6041_26b123_build` included
  (at `51d9b4b2`, which differs from `07ab25e0` only in that comment).
- **Run at the head:** `linux-aurora 7.3.0.aurora1-1.4` (`51d9b4b2`) and then `1.5` (`07ab25e0`,
  sha256 `3b5a9266…206d880`, headers `4ce25135…288c3a82`), the same recipe, installed by Allan. On
  `1.5`: the same admission line; the same four encodes with the same numbers as on `1.3`; 0 new kernel
  errors against `1.2`, 0 failed units, no core dumps, speakersafetyd on the J616 profile, greetd
  active. The encoder's node moves between boots (`/dev/video14` on `1.4`, `/dev/video15` on `1.5`), so
  a test must find it by name (`apple-ave` in `/sys/class/video4linux/*/name`).
- **Sent:** aurora-silicon/linux#3596 (2026-11-29), in Aurora's What/Tested/Risk/Not yet form,
  from `allanclempe:fix/t6041-ave-26b123`. It merges cleanly onto main `1957bb76`; the 10 commits since
  `c3fbd236` touch nothing in the AVE driver.
- **In the build:** `tools/derive-j616c-image` ships `1.5` from `PKGS` in place of edge-based `1.1`.
  Edge's tree (omacom/linux-aurora `3058cc5c`) lacks the driver's `next_build` machinery, so the
  patch doesn't apply there. It checks the encoder's 27.2 build in `apple-ave.ko` (by its CRC's bytes;
  it matches in `1.4` and is absent from `1.2`), beside the GPU, ANE and ISP checks, which all hold on
  aurora main's modules. Aurora main's kernel needs #210's speaker-interface helper, so the image
  installs it at `/usr/local/lib/omarchy-j616c/` with its own drop-in until an omarchy-mac release
  ships #210 (new test `tools/tests/select-speaker-volume-unlock-test.sh`). The derivation hasn't run
  yet: it needs the Mac booted into macOS (9.67).
- **The Mac stays on `1.5`** with #210's hand-installed helper from 9.72. Back to `1.2`:
  `sudo pacman -U ~/build/oms30/k3496/*.pkg.tar.xz`, then reboot.

### 9.93 Lid-close suspend: the display fails to suspend, and the Mac didn't resume (OMS-53, 2026-11-29)
- **What happened:** during an omarchy-m-test run on `1.5` (9.92), Allan closed the lid for a 10-minute
  battery test, and the Mac didn't come back; he powered it off. It was the first suspend on any
  27.2 boot of this install.
- **The previous boot's journal:** four deep suspends (15:56, 16:04, 16:04:40, 16:05:11), each with a
  DCP crash (`RTKit: co-processor has crashed`, a different DCP each time, at 16:04 also the AOP),
  then `apple-drm display-subsystem: PM: dpm_run_callback(): platform_pm_suspend returns -110`, a
  fallback to s2idle, and an immediate return. The fifth (16:05:41) logged `PM: suspend entry (deep)`
  and nothing after.
- **Not the encoder:** with `apple_ave` unloaded (`modprobe -r`; the driver offers no unbind),
  `systemctl suspend` at 16:31 failed the same way and came back. OMS-48's change is not involved.
- **The second hang** (16:27 boot, encoder unloaded since 16:31): lid-close suspends at 16:31,
  16:35:14 and 16:35:43 each crashed a DCP, failed with `-110` and came back. The next, at 16:36:13,
  logged `Performing sleep operation 'suspend'` and nothing after. Both hangs came on an attempt
  about 30 s after earlier failed ones, with several DCPs already crashed that boot. A suspend
  from a clean boot is still to be tried, as is s2idle only.
- **Until OMS-53 is settled:** shut down rather than close the lid, and run omarchy-m-test with
  `--skip sleep`. Next: a baseline on `1.2`, s2idle only, and upstream's T6041 sleep work (#1664
  merged, #3421 open).

### 9.94 Deep sleep bisected: the DCPs' own suspend touched powered-off blocks; the sleep entry is what's left (OMS-53, 2026-11-29)
- **Where this follows:** 9.92 and 9.93 are on the OMS-48 branch, not yet on this one. The Mac
  (`clempe-apple-macbookpro-2`) runs `linux-aurora 7.3.0.aurora1-1.7`, built at 17:53 from
  `patches/linux-t6041-26b123-s2r-dcp.patch` as it was then. Its Stage 2 has been aura
  `1.0.0b17-g36b6f2bd` (edge's `aura 1.0.0b17.r20261129-1`, tested for OMS-48) since the 18:57 boot.
  Earlier runs were on the pinned `1.0.0b17`. The bisect `appledrm.ko` is built on the Mac in
  `~/build/oms53/k-bisect` against the `1.7` headers. Each run is one `rtcwake -d rtc1 -m mem -s 15`
  from a fresh boot.
- **Correction:** the 18:37 boot's three "clean" deep suspends were bisect aborts at stage 10
  (`T6041 S2R bisect: internal power-off + D572 ok`), not real sleeps. On `1.7` a real deep sleep
  resets within seconds, with either Stage 2: at 19:01:32 on `g36b6f2bd` it did the same.
- **The display's suspend works on firmware 27.** Stages of `appledrm.t6041_s2r_stage`:

  | Stage | Runs, then aborts | Result |
  | --- | --- | --- |
  | 10 | internal DCP power-off, `D572` | ok (18:38) |
  | 11 | + `A550` | ok (19:04:57) |
  | 12 | + RTKit idle | ok, status `0x6d` (19:11:48) |
  | 1 (older build) | + every DCP's firmware stop | `FW_STOP ok, unwinding` (18:32) |
  | 2 | + all five power chains down | ok, restart returned 0, display back (19:27) |
  | 3 | + held down 3 s | ok, display back (19:31) |

  The chains go down in register order: `ext3`, `ext2`, `ext1`, `ext0`, then `main` (14 domains,
  with the fabric). Each starts at sys `0xff` fe `0xff` cpu `0x1f0003ff`. The external chains end at
  sys `0x100` fe `0x300` cpu `0xf000300`, and `main` at sys `0x300` fe `0x300` cpu `0xf000300`, with
  no PARENT_OFF latch (`0x800`).
- **Abort artefacts, not the bug:** an abort at stages 10 to 12 can't bring the display back. It
  doesn't undo `A550`, and the restart after idle times out (`-110`). So the screen stays dark while
  the kernel runs (Caps Lock toggles), and the next suspend is refused (`GPU refused sleep: EBUSY`).
  The ticket's "stage 1 froze" is the same: `START after FW_STOP returned -62`, then the next
  suspend.
- **The module loads from the initramfs.** omarchy-mac-boot's display drop-in puts `appledrm` there,
  so a swapped module only runs after `limine-mkinitcpio`. The stage-12 module installed at 18:36
  went live only through the initramfs rebuild of 18:42's `omarchy update`.
- **Device order:** an s2idle run with `pm_async=0`, `pm_print_times=1` and `log_buf_len=16M` (the
  default 256 KiB buffer missed 820 messages to DCP firmware syslog). After `display-subsystem`
  (#48), the suspend runs each DCP's own platform device (#62, #78 to #80, the internal one at #216),
  then the display DARTs.
- **Root cause of the device-phase reset:** a deep sleep is firmware-driven
  (`pm_suspend_via_firmware()`), so each DCP's own `dcp_platform_suspend()` took its firmware-sleep
  branches. By then the display's host-driven stop had already stopped those DCPs and lowered their
  power words. On this fabric, a read of a powered-down block stalls the CPU instead of faulting
  (the comment in `apple-dart.c`'s interrupt handler), and the chip resets. Only `ext_dead`
  returned early, and the stop sets it only for a DCP whose firmware ran. `dcp_platform_resume()`
  runs before the display's resume, so it would have hit the same blocks.
- **Fix:** both callbacks return at once while `dcp_t6041_down` says the host stop has the display
  down. The display subsystem's resume starts every DCP afterwards. It's in the patch as two more
  hunks; the patch applies to `07ab25e`, and the result matches the tested source.
- **With the fix:** `pm_test` passes at every level, each holding 5 s and resuming in the same boot:
  `devices` (19:52), `platform` (19:56:03), `processors` (19:56:36, CPU2 to CPU13 back) and `core`.
  All five DCPs log `down by the host stop, own suspend skipped` and `still down by the host stop,
  own resume skipped`. The GPU's `sleep refused before the commit: GPU firmware never stopped` is
  expected there: `pm_test` stops before the commit that stops the GPU.
- **Still broken:** a real deep sleep (19:54) resets, well before the 15 s wake. It's in
  `t6041_sleep_enter()`: the Secure Enclave stop, the coprocessor stops, the commit with the GPU's
  stop, the commit register, and aura's S2R mailbox. The driver's header says these follow macOS
  26.6.2's last steps and values; this Mac runs 27.2 firmware.
- **Hand changes on the Mac, to undo when OMS-53 is done:**
  - The bisect `appledrm.ko` in `/lib/modules` and the UKI. The UKI before it is
    `~/build/oms53/omarchy_linux-aurora.efi.stage12`; reinstalling `linux-aurora` `1.7` brings back
    the packaged module.
  - `log_buf_len=16M` in `/etc/default/grub`. Undo: restore `/etc/default/grub.oms53-bak`, then run
    `limine-mkinitcpio`.
- **Next:** bisect the sleep entry the same way, aborting before the enclave stop, before the
  coprocessor stops, and before the commit.

### 9.95 The commit write resets the chip on 27.2 (OMS-53, 2026-11-30)
- **Kernels:** built on the Mac from the `1.7` recipe, with the S2R patch as of 9.94 (DCP guard in
  the packaged `appledrm`) and a debug-only patch adding `t6041_sleep.stage`. The debug patch
  never goes into the image. The builds were `1.8` (stages 1 to 4, `~/build/oms53/k-s2r3`), `1.9`
  (+ hold points 5 to 14 in the commit, `k-s2r4`) and `1.10` (holds 12 and up never arm WD2,
  + holds 15 and 16, `k-s2r5`). The Mac runs `1.10` with the stage at 0. Stage 2 is still aura
  `1.0.0b17-g36b6f2bd`.
- **Results**, one `rtcwake -d rtc1 -m mem -s 15` per fresh boot:

  | Stage | Runs up to | Result |
  | --- | --- | --- |
  | 1 | the refusal checks (display domains, parked-CPU hold, coprocessors) | refused, Mac up (08:46) |
  | 2 | + Secure Enclave stop | refused, Mac up (08:48) |
  | 3 | + coprocessor stops (PMP, ANS) | no reset; Mac up without storage, mouse dead |
  | 4 | the full commit without arming WD2 | reset (08:44, `1.8`) |
  | 11 | the commit up to before the PTD pulse and WD2 | frozen, no reset |
  | 13 | + WD2's disables (not armed), clocks, aura's resume address, SPMI idle, keep-alive tables | frozen, no reset |
  | 14 | + the commit write (`writel(1, s->commit)`) | reset |

  Stage 13 on `1.9` reset only because WD2 was armed before that hold (5 s at 24 MHz); `1.10`
  fixed that.
- **Timing:** at stage 14, `rtcwake` ran at 09:26:48 and the next kernel started at 09:27:08. A
  normal reboot takes about 15 s from command to kernel, so the reset comes a few seconds after the
  commit, well before the RTC wake. It isn't the wake path, and it isn't WD2.
- **So:** everything the driver does before the commit write runs without a reset. The driver's
  last steps and values come from a macOS 26.6.2 trace. The resets are the same with aura
  `1.0.0b17` and `1.0.0b17-g36b6f2bd`.
- **Correction (same day, from a review of the bisect by Gemini Neon, checked in `sleep.c`):**
  stage 14 doesn't show that the commit write itself resets. The engine gives the cores 33 ms
  from the commit to their WFI ("A hang from here ends at the watchdog"), and stage 14 spins
  instead of entering WFI, so it resets even if the sleep works. Stage 4 (the full commit, with the
  real WFI) fits two readings:
  - (A) the engine stalls on the way down over a precondition.
  - (B) the chip sleeps, wakes at once on a pending wake source, and the wake fails in aura or
    `cpu_resume`. The wake program leaves WD2 running for 5 s, which matches the timing.
- **Upstream:** aurora-silicon/linux#3421 (open) restores the GP PCIe ports and display clusters on
  wake. It doesn't touch the commit, and its J575c deep-sleep cycles don't say which stub.
- **Next:** see what the driver flags before the commit (its late counters are only printed after
  a wake), for which a log that survives the reset is worth trying. Failing that, a macOS 27.2
  trace of the last steps under aura's hypervisor.
- **Hand changes on the Mac:** `linux-aurora 1.10`, a debug build, in place of `1.7`. Installing
  `1.8` already removed 9.94's hand-built `appledrm.ko` along with `1.7`'s module directory.
  Undo: `pacman -U` the `1.7` packages from `~/build/oms53/k-s2r2`, or a release build of the patch.
  9.94's `log_buf_len=16M` is still in `/etc/default/grub`.

### 9.96 Deep sleep wakes once the Secure Enclave is told to sleep (OMS-53, 2026-11-30)
- **Notes that survive the reset:** the debug patch writes up to 23 bytes into PMU scratch
  `0x8308..0x831e`, the range `sleep.c` already uses for other chips ("readable after a reset";
  `0x831f` up isn't Linux's). They're read after the next boot from
  `/sys/bus/nvmem/devices/spmi_nvmem0/nvmem` (`dd … | od -An -tx1`; `xxd` isn't installed).
  Gemini Neon reviewed each version. Its first review moved the commit notes before the commit's
  tail, so they don't eat into the engine's 33 ms window. PMU `0xf801` reads `0x30` after every
  boot, so it says nothing about a sleep.
- **`1.12`, stage 0, restart after about 6 s:** every counter was clean and every power domain
  off at hold 10, except the SEP word: `0x4f` / `0x0c` (actual 4, bits 10 and 11). The wake marker
  was never written.
- **`1.13`, the SEP word at seven points, restart after about 8 s:** from before the SEP stop until
  just before `t6041_wake_sep()`, the SEP domain stayed fully on (`ff/00`, auto state `f`). The
  500 ms wait for it to reach off timed out. `ps_match_all()`'s auto-state write didn't take.
  Only `t6041_wake_sep()`'s disable bit moved it, to `4f/0c`.
- **Cause: no one told the SEP to sleep.** Touch ID wasn't on on this install
  (`/etc/omarchy-mac/touchid-on` absent, `omarchy-mac-touchid-load` skipped every boot), so
  `apple-sep` never loaded and nothing registered the enclave stop.
  `apple_sleep_enclave_stop_all()` then returns 0 without sending `SEP SLEEP`, and the driver
  commits with the Secure Enclave running. `sleep.c` refuses exactly this on other chips ("refused:
  SEP has no prepared irreversible sleep request"); `t6041_sleep_enter()` doesn't check.
- **With Touch ID on (11:15):** `apple_sep` bound to `406600000.sep`, status `ready`.
  `sleep_refuse_before_send=1` showed the enclave stop registered and reached (`test: precommit
  refusal before SEP SLEEP; request not sent`, `refused before SEP SLEEP was sent: -125`).
- **The deep sleep worked (11:19:15 to 11:19:34, same boot):**
  `a5 20 00 4f 03 14 0f 07 00 0f 07 0f 07 0f 07 0f 07 10 0f 07 0f 07 10`.
  - The wake step `0x20` was written: the Mac slept and came back into Linux.
  - Right after `SEP SLEEP`, the SEP word was `0f/07` (actual 0, disable set), with a 0 ms wait.
  - At the commit it was `0f/07/10`, as `sleep.c` records for macOS (`0x0f`, `0x10`).
  - No failed units; display, Wi-Fi and Touch ID back. `the enclave is back from its sleep
    request`; both PCIe links came back.
- **Still wrong on the wake:** the PMP didn't restart (`RTKit: endpoint discovery failed: -62`,
  `firmware did not come back from sleep: -62`, `PMP did not acknowledge requests 0x3c00`). Before
  the sleep it already logged `PMP still acknowledges withdrawn requests 0x3c00`. From the same
  burst on, `apple_soc_edac` reports `hardware error: event-log source 9` every few seconds.
- **To fix in the driver:** `t6041_sleep_enter()` should refuse a deep sleep when the SEP is
  running and no enclave stop is registered, so a Mac without Touch ID fails cleanly instead of
  resetting.
- **Not to use with `apple_sep` loaded:** stages 2 and 3, which abort after `SEP SLEEP` went out.
  `sep_pm_commit_finish()` panics on that on purpose ("SEP SLEEP was sent without a physical
  sleep/wake").

### 9.97 An M5 Air needs the same alpha fallback; it goes to hyprwm (OMS-30, 2026-11-30)
- **The M5:** after the 2026-11-29 edge update, Scott's M5 Air (J815) failed to start Hyprland on
  some boots, at greetd and in the session, with aquamarine's `format XR24 isn't supported by primary
  backend`, the J616c's 27.2 failure (9.61). Its primary plane offers no XRGB8888 on any boot
  (AB4H, AR30, AR24, AB24 and YUV formats), passing or failing. On a passing boot the first scanout
  buffer is AR24; on a failing one an early property refresh rebuilds the monitor's framebuffers in
  XR24 and Hyprland aborts in `IFramebuffer::alloc`. So the earlier sign that the boot chain mattered
  was the intermittency, not the boot chain. With this repo's `aquamarine 0.16.0-1.4` (sha256
  `5d52ab0c…237b`) and `hyprland 0.57.2-9.2` (sha256 `bf3b3153…beab64`) it passed 6 boots of 6;
  edge's own stack failed on the first. This contradicts omarchy-pkgs#2956's premise (that the M5
  no longer needs 0005).
- **#496's open review point is already fixed in #2739's 0005:** hyprwm/aquamarine#496 (Joshua's
  original, closed 2026-11-14 by hyprwm's bot because its author is not vouched there) has a P2
  comment: the DRM.cpp commit checks accept the alpha buffer on every plane. #2739's 0005 accepts it
  at both checks (`commitState`, `commitAsync`) only through `scanoutAlphaAliasAccepted()`, which
  requires the plane to lack the opaque format and offer the alpha variant;
  `tests/ScanoutAlias.cpp` covers a plane with both.
- **Upstream route:** hyprwm accepts pull requests only from vouched contributors. Scott is, and
  takes both fixes to hyprwm, crediting their authors: aquamarine from #2739's 0005, and Hyprland's
  `ensureBufferPresent` fix (`patches/hyprland-alpha-variant-buffer-present.patch`, #3854). The M5
  result goes on #2739 and #2956.
- **#3854 rebased:** edge's Hyprland is now `0.57.2-10` (ABI rebuild triggers, #3868), so #3854 moved
  to `-11`: rebased onto omarchy-pkgs `master` (the patch applied unchanged), `pkgrel=11`, the README
  naming the M5 Air too; head `f13ad9c7`, still a draft.
- **When hyprwm's fixes reach edge:** drop the `aquamarine` and `hyprland` pins and the `IgnorePkg`
  holds on `aquamarine`, `hyprland`, `hyprpm` and `omarchy-hyprland-titlebars` from
  `tools/derive-j616c-image`, close #3854 if hyprwm's Hyprland fix lands first, and update the
  aquamarine and Hyprland rows in AGENTS.md's hand-fix table.

### 9.98 The PMP restarts after a wake, and deep sleep without Touch ID is refused (OMS-53, 2026-11-30)
- **The PMP's power words (`1.15`, run A, `pmp_off` off):**
  `before 0x1f0f03ff/0x1f0002ff/0x1f0003ff, at the commit (same), woke 0xf000300/0x1f0002ff/0xf000300,
  restored 0x1f0003ff/0x1f0002ff/0x1f0003ff` (pmp / pms / pms_sram).
  - The sleep turned the PMP's domain and its SRAM off, and the wake's restore raised both.
  - The PMP still failed with `-62`. Lowering the domain at the commit ourselves (`pmp_off`, as
    `sleep.c` does for the T8142) would add nothing, so run B wasn't needed.
  - Bits 19:16 of the pmp word (`f` before, 0 after) aren't put back by `t6041_ps_restore()`.
    `1 power domains took more than 3 ms to come back` is now a warning.
- **Cause: the SRAM range.** The PMP node has no `apple,sram-keep`, so `pmp.rs` falls back to
  `HW_CFG_T6041`: `sram_backup: Some((0x61000, 0x7d000))`, `sram_backup_data: false`. Its own
  comment says 27.2's firmware has `__DATA` at `0x62000`. The wake wrote back a range a page too low,
  into an SRAM that had lost power. The T8132 had the same 26.6.2-to-27.2 shift and reads the offset
  from the SRAM header (word `0x234`). Found with Gemini Neon, checked in `pmp.rs`.
- **Fixes, as patches against `07ab25e` (in `patches/`, listed in its README):**
  - `linux-t6041-pmp-sram-data.patch`: `sram_backup_data: true` for the T6041.
  - `linux-t6041-sleep-sep-guard.patch`: `t6041_sleep_enter()` refuses while the SEP runs and no
    enclave stop is registered (`apple_sleep_enclave_prepared()`, new in `sleep.c`).
  - Both reviewed by Neon. It found no path where the guard refuses a valid sleep: the SEP driver
    registers its stop from its own suspend, before the sleep entry.
- **`1.16`** (the `1.15` recipe plus both, built on the Mac in `~/build/oms53/k-s2r11`):
  - **Touch ID on (13:08):** slept and woke. The PMP restarted (`RTKit: Initializing`), with no
    `-62` and no `PMP did not acknowledge requests`.
  - **Touch ID off for one boot** (`touchid-on` moved aside, `apple_sep` not loaded): the sleep
    was refused at 13:20:55 (`refused: the SEP is running (0x1f0000ff) and no driver will put it to
    sleep`), and the Mac stayed up.
- **Still open:**
  - `apple_soc_edac … event-log source 9` keeps firing after the wake. It isn't the PMP.
  - The SD reader and Bluetooth resume before their PCIe links are retrained (`D3hot to D0,
    device inaccessible`).
  - Which domain takes more than 3 ms; bits 19:16 of the pmp word.
  - A second sleep in one boot, and a lid close.
- **On the Mac:** `linux-aurora 1.16`, a debug build (stage parameter, holds, PMU notes, PMP
  logging), and Touch ID on. 9.94's `log_buf_len=16M` is still in `/etc/default/grub`.

### 9.99 Sent upstream: the DCP and PMP fixes, and rows for #3670 (OMS-53, 2026-11-30)
- **Search first, as aurora-silicon's rules ask:**
  - aurora-silicon/linux#3670 (RyanTheTide, open) already refuses a T6041 deep sleep with no
    SEP sleep request registered. It's simpler than our guard (no SEP-word check), and its Not
    yet asked for the refusal path on hardware and a J616c row. So our SEP-guard patch wasn't
    sent; the rows went to #3670 instead.
  - No open PR touched the T6041 PMP's SRAM range or the DCPs' own sleep callbacks.
- **Rebase onto main `45d7f828`:** the PMP patch applied as is. The DCP patch's power-off and
  recommit hunks failed against main's newer T6040 handling and waitqueue idle waits. Gemini Neon
  rebased them, listed what in main's stop and recommit could change the tested behaviour, and
  proposed the split into two commits. Checked: its diff applies to main and gives its `dcp.c`,
  and every hunk matches the tested one.
- **One hardware row for all three** (their rules count a row for each PR whose commits a tree
  carries unchanged). The tree was main `45d7f828` + the DCP rebase + the PMP fix + #3670 at
  `0d460a7`, with no debug code, built on the Mac as `linux-aurora 7.3.0.aurora1-2.1`
  (`~/build/oms53/k-main1`), default command line:
  - With `apple_sep` bound: slept 14:29:25 to 14:29:42, same boot. All five DCPs skipped their
    own callbacks, the PMP restarted, the SEP came back, 0 failed units. The only kernel errors
    were the ANE and DCP `init props` lines every boot has, plus `event-log source 9` after the
    wake.
  - With `apple_sep` not loaded (`touchid-on` moved aside for one boot): `refused: no SEP has a
    sleep request ready` at 14:32:56, and the Mac stayed up.
- **Posted (Allan's go-ahead):**
  - Commits created on `allanclempe/linux` through GitHub's git-data API: Allan as author and
    committer, `Signed-off-by` only, no attribution. Each branch's file is byte for byte the
    tested one.
  - [#3687](https://github.com/aurora-silicon/linux/pull/3687) "drm/apple: T6041 host-driven
    sleep on DCP firmware 27": `7c2bf06` (skip the DCPs' own sleep callbacks while the T6041
    host stop has them down) and `3294c96` (the firmware 27 calls).
  - [#3688](https://github.com/aurora-silicon/linux/pull/3688) "soc: apple: pmp: take the T6041
    data segment offset from the SRAM header": `f919dbb`.
  - The two rows as a comment on #3670.
  - The `leaving-pr-comments` skill's AI callout was left off that comment: aurora-silicon
    forbids any AI attribution, and the repo's own rules win.
- **Still open on OMS-53:**
  - `event-log source 9` after the wake.
  - The SD reader and Bluetooth after the wake.
  - A second sleep in one boot, and a lid close.
  - J614c and J575c rows for #3687 and #3688.
  - On the Mac: `linux-aurora 2.1` (main + the three PRs, no encoder fix) is installed. A build
    with the encoder fix (OMS-48, aurora-silicon/linux#3596) and these goes back on once
    they're in.

### 9.100 The Neural Engine admits the 32-core J616C's 27.2 preload (OMS-47, 2026-11-30)
- **Why it refused:** aurora-silicon/linux `main` (`42169a04`) has one H16 27.2 (26B123) profile,
  added by linux#1954 with another J616C's preload digest (`d1bdb9d0…`; which J616C isn't recorded,
  and the 40-core part is only the GPU image's case, 9.60). This Mac's preload has
  the same layout (26A428 patchbay cells, zeroed range `0x17c80..0x18320`) but digest
  `9189fac9bff34a68ab1939e88e244e2584bff8d4ee0facecffbcddb0e3b71182`, the same on 9.63's boot
  (2026-11-28, edge's `1.1`) and on today's (`2.2`). So the digest is stable across boots and
  kernels: iBoot leaves a machine-specific preload, as on 25G83, where the 32-core J616C and the
  J614C each have their own entry. No open aurora-silicon/linux PR admits it. `main`'s ANE driver
  is identical to the one in `2.2`'s tree (`37a19f92`).
- **The fix:** `patches/linux-t6041-26b123-32core-ane.patch`, one commit on `main` `42169a04`
  (`1e0e243a`, not pushed): a profile "H16 27.2 26B123 J616C 32-core" with the 26A428 cells,
  the same zeroed range and this machine's digest, on the 26A428 build with
  `require_dart_unlocked` like the other 26B123 entry. KUnit's `preload_profiles_test` tied that
  flag to the one 26B123 rule, so it now takes both. Modelled on Jos Dehaes's J614C 25G83 admission
  (`f94d3a64`). The review's fixes (subject prefix `accel/ane: h16:`, the other entry's comment
  and `apple-ane.rst` naming both 26B123 profiles) touch only comments and documentation, so the
  build below, from the first version (`671b16e2`), runs the same code. `checkpatch --strict` 0/0/0.
- **KUnit:** `kunit.py run --arch=arm64` with `drivers/accel/ane/boot.kunitconfig` and
  `transport.kunitconfig`, LLVM 18, under QEMU on the Mac: 307 of 307 pass each,
  `preload_profiles_test` and `preload_26b123_ce_script_test` included.
- **Test kernel:** `linux-aurora 7.3.0.aurora1-2.3`, OMS-53's `2.2` recipe (OMS-53, PR #33) plus the patch,
  built natively on the Mac (`~/build/oms47/k-ane`): sha256 `2b58e274…4817`, headers
  `4ced2369…d408`. Allan installed it and rebooted (2026-11-30 16:56).
- **On `2.3`:** "H16 preload identity H16 27.2 26B123 J616C 32-core accepted", the firmware starts
  (READY, startup acks, CONFIG_GET, five SHAREDMALLOC regions), "[drm] Initialized ane 3.1.0",
  "H16 accel node ready (ABI 3, …)", "H16 stage program complete; held until reboot", then
  "powered down" and "idle: parked until the next request". `/dev/accel/accel0` exists. Kernel
  errors: one (the DCP's `AFK[ep:20] … init props` line every boot has). The `2.2` boot's two ANE
  refusals are gone. Its EDAC `event-log source 9` lines all followed a deep sleep at 1860 s, so the
  two error lists don't compare beyond the ANE. 0 failed units, no core dumps, greetd and
  speakersafetyd active, the GPU's `renderD128` present.
- **Deep sleep on `2.3`** (Allan closed the lid, 2026-11-30 17:11): `PM: suspend entry (deep)` at
  17:11:22, exit at 17:13:06 (104 s), then a normal sign-in. The ANE was parked (runtime-suspended
  since boot, "idle: parked until the next request") and logged nothing across the sleep. After the
  wake `/dev/accel/accel0` is still there and still runtime-suspended. greetd and speakersafetyd
  are active, 0 failed units, no core dumps. The six EDAC `event-log source 9` pairs after the wake
  follow the same pattern as `2.2`'s sleep, without the ANE. Not covered: a sleep while a request
  holds the engine up, since nothing here runs work on it.
- **Not in the build:** the image's kernel pin is split across open work (main `1.1`, OMS-48's
  `1.5`, OMS-53's `2.x` outside the derivation), so the derivation takes this patch when one kernel
  carries all three. Nothing here runs a model on the engine: what uses it in userspace is outside
  OMS-47.
- **Sent** as a draft, aurora-silicon/linux#3690 (2026-11-30), from `allanclempe:fix/t6041-26b123-32core-ane-h16`
  at `1e0e243a` (the fork's `main` fast-forwarded to `42169a04` first), in Aurora's
  What/Tested/Risk/Not yet form with Allan's `Signed-off-by` only. It's a draft because Aurora's
  checklist wants a run at the PR head, and this one ran on `37a19f92`'s tree with the same ANE
  driver.
- **Run at the head** (2026-11-30 21:37): `linux-aurora 7.3.0.aurora1-2.4`, aurora `main` `42169a04`
  plus `1e0e243a` and nothing else, edge's recipe and config (`~/build/oms47/k-head`), sha256
  `5e88662d…860f`, headers `f904a924…0ec1`, installed by Allan. The preload is accepted, the program
  stage completes, `/dev/accel/accel0` exists. Kernel errors after 200 s: the DCP's init-props line
  and the GPU statistics-ring line, both also on `2.2` and `2.3`. 0 failed units, no core dumps,
  greetd and speakersafetyd active (with #210's helper), GPU on the 32-core image. No sleep on
  `2.4`, since it lacks OMS-53's DCP and PMP fixes. #3690's description has the head run, and the
  PR is marked ready. The Mac goes back to `2.3`.
- **The image takes `2.3` as it is** (Allan, 2026-11-30: "exactly what we had in 2.3 + the neural
  engine"). `2.3` is aurora-silicon/linux `37a19f92` (already carrying the 32-core GPU image, #3496,
  and the encoder's 27.2 build, #3596) plus OMS-53's three sleep patches (#3670, #3687, #3688) and
  the ANE patch, the kernel the Mac ran its sleep and ANE checks on. A `3.1` on `main` `42169a04` with
  the same four changes was started and stopped. `tools/derive-j616c-image` now pins
  `linux-aurora 7.3.0.aurora1-2.3` and its headers (sha256 `2b58e274…4817`, `4ced2369…d408`, copied
  into the `PKGS` input), and checks in its modules the GPU image, the encoder's TEXT CRC, the ANE
  profile "H16 27.2 26B123 J616C 32-core" and the DCP's "T6041 S2R" sleep path (all four found in the
  built package's modules). An aurora-`main`-based kernel needs root to select the speaker interface
  (9.72), so the image carries #31's `select-speaker-volume-unlock` and its drop-in, unchanged from
  OMS-48's branch. `tools/tests` pass. The derivation hasn't run yet: it needs the Mac in macOS.


### 9.101 Greptile's P1s on the split QEMU PRs fixed (OMS-41, 2026-12-01)
- **Asked on 2026-11-30**, in birkskyum's review of omacom/omarchy-pkgs#3602 and #3603, holding both until #3505 merges:
  - #3602 (`1000`): on an arm64 host with 39 or 42 address bits, the search starts at 96 TiB, past everything the host can map; the refused claim ends the search, so mappings fail with ENOMEM.
  - #3603 (`1001`): `io_submit` checks the guest's iocbs and iovecs, then hands the kernel the guest's own, which another guest thread can change in between; and the EFAULT retry reads the guest's numeric descriptor when the event is collected, which may name another file by then.
- **All three reproduce on the patches as reviewed**, which are also what the installed `qemu-user-static 1:11.1.3-1` is built from:
  - `smallhost.c` on an x86-64 host with `-B` standing in for a 39- or 42-bit host (`0x7f8000000000`, `0x7c0000000000`): the guest's first mapping, its stack, fails with ENOMEM. Stock QEMU under the same `-B` runs.
  - `aiorace.c`, iocb swap: the host kernel writes QEMU's own memory and QEMU segfaults, every run, on the x86-64 host and on the Mac (installed package, 4 KiB and 16 KiB user pages).
  - `aiorace.c`, fd reuse: a pipe read whose buffer QEMU write-protects again (code on its page) fails with EFAULT; the guest has closed the pipe and opened `/proc/self/cmdline` under the same number, and the retry returns that file's contents.
- **Fixes**, squashed into each patch, the branches got one commit each:
  - `1000` probes once at startup whether the host can map past the guest's 2^47 (`MAP_FIXED_NOREPLACE` at that address: ENOMEM means no). Only then does QEMU place mappings itself and start them at 3/4 of 2^47; a smaller host keeps stock QEMU's search and layout. A claim refused with anything but EEXIST ends that search pass, not the search.
  - `1001` copies each iocb and iovec array, checks the copies and submits those; events are collected into QEMU's memory and reach the guest naming its iocb. A read holds a duplicate descriptor, submitted in the copy and used by the retry, which falls back to the current position on ESPIPE (a pipe). io_cancel finds the copy by the guest's iocb, io_destroy frees the context's copies. A guest reaping completions from the AIO ring itself would see QEMU's copies named there; libaio uses io_getevents.
- **Checked** with static builds, on the x86-64 dev machine (x86-64 guest, the host can't map 2^47, so `1000` stays out) and on the Mac (cross-built aarch64, run from `/tmp`, nothing installed):

  | Check | as reviewed | fixed |
  | --- | --- | --- |
  | `smallhost.c`, 512 GiB and 4 TiB guest reach (x86-64 host) | ENOMEM at the stack | passes, placed as stock QEMU |
  | `mmaptest.c` on the Mac, 4 KiB / 16 KiB user pages | passes (hugetlb: see 9.56) | the same results, addresses unchanged |
  | `node:22-slim` `node -e` on the Mac, 4 KiB user pages | 10/10 | 10/10 |
  | `aiotest.c`, both hosts, both page sizes | passes | passes |
  | `aiorace.c` fd reuse | reads the other file | reads the pipe |
  | `aiorace.c` iocb swap, 200000 submissions | QEMU segfaults | 0 wrong completions |

  SQL Server 2022 (`mssql/server:2022-latest`, already on the Mac) ran in a throwaway container with the fixed binary as its entrypoint, so `sqlservr` ran under it rather than the binfmt rule: ready in 25 s, 200,000 rows inserted, `BACKUP ... WITH CHECKSUM`, `RESTORE VERIFYONLY`, a restore to a second database with matching count and checksum, and `DBCC CHECKDB` clean on both. Container and files removed afterwards; the deliberate crashes of the installed QEMU left two core dumps in the Mac's coredump store.
- **Not yet:** #3602 still needs its rebase onto `master` once #3505 merges. The image's `QEMU_PKGS` input is still built from the reviewed patches, so the installed package carries both AIO bugs until it's rebuilt from the fixed branches. Not run: an ARM machine with 39- or 42-bit addresses.

### 9.102 Refcount AIO requests across `io_submit` and `io_destroy` (OMS-41, 2026-12-01)
- **Flagged on `82c40e7e`** in Greptile's re-review of omacom/omarchy-pkgs#3603: `io_submit` inserted `reqs[0..i-1]` into `aio_requests` and released `aio_lock` before calling `syscall(__NR_io_submit)`. A racing `io_destroy` on the same context called `aio_request_of_ctx` and freed those requests while `list[]` was still in use, and `io_submit`'s failed-submission cleanup unconditionally freed the unsubmitted entries a second time.
- **Reproduced** with a new `submit-destroy` case in `tools/qemu-user/aiorace.c` (three threads racing `io_submit` batches of 256 against `io_destroy` on a 1-slot context): `82c40e7e` aborted immediately on the x86-64 host with `malloc_consolidate(): invalid chunk size` (exit 134).
- **Fixed** in `346f4cb7` on `fix/qemu-user-static-linux-aio`: `AioRequest` carries an atomic reference count (`gint ref` + `aio_request_unref()`). `aio_requests` holds one reference and the in-flight `io_submit` holds a second across the syscall and cleanup; `aio_request_of_ctx()`, `aio_event_to_guest()`, and `io_submit`'s unsubmitted-entry cleanup only drop the table reference when removal succeeds, and `io_submit` drops its own reference for every entry at the end.
- **Checked** on the x86-64 host with static `qemu-x86_64` built from `346f4cb7`: `aiotest` passes, and `aiorace` (`retry-fd-reuse`, `iocb-swap` 200,000 submits / 0 wrong, and 6 consecutive runs of `submit-destroy`, 1,200 rounds total) passes with exit 0. Replied on the review thread, resolved it, and requested a Greptile re-review.
### 9.104 T6041 DCP firmware 27 AFK init error (`AFK[ep:20]: failed to extract init props: -2`, OMS-59, 2026-12-02)
- **Live baseline on `2.3` (`7.3.0-1-2.3-ARCH`, J616c):** on macOS 27.2 (`26B123`, DT
  `apple,firmware-compat = <27 2 0>`, `DCP_FIRMWARE_V_27_0`), all four external DCPs
  (`3a2e00000.dcp`, `602e00000.dcp`, `306e00000.dcp`, `606e00000.dcp`, compatible
  `apple,t6041-dcpext`) bind `AFK[ep:20]: new service system on channel 1`,
  `AFK[ep:20]: new service powerlog-service on channel 3`, `AFK[ep:23]: new service disp0-service
  on channel 1`, and `AFK[ep:2c]: new service AppleDCPDPTXRemotePort` on channels 1 and 3. The
  internal DCP (`402e00000.dcp`, compatible `apple,t6041-dcp`) logs
  `apple-dcp 402e00000.dcp: AFK[ep:20]: failed to extract init props: -2` (`-ENOENT`) on every
  boot (confirmed in both current and previous boots of `journalctl -k`) and leaves `ep:20`
  channel 1 (`system`) unbound, while `AFK[ep:20]: new service powerlog-service on channel 3`
  binds. Once OMS-47 admitted the ANE preload (9.100) and OMS-50 resolved the G17 statistics-ring
  stop (9.102), this `AFK[ep:20]` line is the last boot-time kernel error on `2.3`.
- **Root cause (verified in kernel source):** in `drivers/gpu/drm/apple/afk.c::afk_recv_handle_init()`,
  firmware 27 announcements on `SYSTEM_ENDPOINT` (`ep:20`, hosting `system` and
  `powerlog-service` in `systemep.c`) pass their init-property blob to
  `parse_epic_service_init(..., h17p_keys=true, epic_unit_first=true)`. When an announced
  infrastructure service omits the EPIC identity keys (`EPICName`/`compartment`,
  `EPICProviderClass`/`name`, `EPICUnit`/`interface-id`), `parse_epic_service_init()` returns
  `-ENOENT` (`-2`). `afk_recv_handle_init()` already falls back to matching by the announced
  service `name` on `-ENOENT` in `DCP_FIRMWARE_V_27_0` whenever `dcp_has_external_output(ep->dcp)`
  is true (`dcp->dcpext || dcp->nr_typec_routes || dcp->fixed_phy`), which is why all four
  `apple,t6041-dcpext` instances bind both `system` and `powerlog-service` without error. On the
  internal DCP (`apple_dcp_hw_t6041`), `dcp->dcpext`, `dcp->nr_typec_routes`, and `dcp->fixed_phy`
  are all false/zero, so `dcp_has_external_output()` returns false, none of the other `-ENOENT`
  fallback clauses match, and `afk_recv_handle_init()` prints
  `AFK[ep:20]: failed to extract init props: -2` and returns with the service unbound. In addition,
  unpatched `drivers/gpu/drm/apple/parser.c::parse_epic_service_init()` checked
  `if (!parsed_unit || !parsed_name || !parsed_class) ret = -ENOENT;` unconditionally after the
  loop, overwriting a real parse error (such as `-EINVAL` on a non-integer `EPICUnit`) with
  `-ENOENT` so it could masquerade as an absent identity.
- **Upstream PR status (`aurora-silicon/linux#3768`, checked 2026-12-02):**
  [aurora-silicon/linux#3768](https://github.com/aurora-silicon/linux/pull/3768) (`"drm/apple: dcp:
  enable AFK init-prop name fallback on T6030 internal DCP"`, Diljit Singh / `DjDeveloperr`, head
  `a57f97381dc51ffd1f23ec85a2e88053c325f51e`, 5 commits, 7 files) is still **open** (`draft: false`,
  15/15 CI checks passing, no conflicts on `main`). It adds `bool afk_name_fallback` to
  `struct apple_dcp_hw_data` (`dcp-internal.h`), extends `afk_recv_handle_init()` (`afk.c`) to
  check `dcp_has_external_output(ep->dcp) || ep->dcp->hw.afk_name_fallback` under
  `DCP_FIRMWARE_V_27_0`, guards `if (!ret && ...)` in `parse_epic_service_init()` (`parser.c`),
  sets `.afk_name_fallback = true` on `apple_dcp_hw_t6030` (`dcp.c`), and updates the AFK/DCP
  host fixtures (`tools/asahi/dcpext26-startup-tests.py`,
  `tools/testing/selftests/drivers/gpu/apple-dcp/{boot,edid}.py`) including a malformed
  `EPICUnit` `-EINVAL` regression test. A maintainer `hold` asked for a second DCP generation
  hardware receipt for the shared `parser.c` change; both a J516s (T6030, 2-cycle deep sleep, 0
  AFK errors) and a J714s (M5 Pro / T6050, peer-control S2R at exact head `a57f97381dc5`,
  2026-12-02) hardware row are now posted, leaving `#3768` awaiting `hold` removal and one
  approving review from Core or Omarchy Mac.
- **Patch, verification, and `linux-aurora 7.3.0.aurora1-3.1` binary check:** stored as
  `patches/linux-t6041-dcp-afk-name-fallback.patch` (carrying `#3768` rebased onto
  `aurora-silicon/linux` `db6da7821954` plus `.afk_name_fallback = true` on `apple_dcp_hw_t6041`
  and the `afk.c` comment update, with human-only `Signed-off-by` trailers for Diljit Singh and
  Allan Clempe):
  - `git apply --check` and `git am` pass with zero fuzz against pristine `db6da7821954`.
  - `scripts/checkpatch.pl --strict --no-tree`: 0 errors, 0 warnings, 0 checks (93 lines checked).
  - Host Python tests on the patched `db6da7821954` tree (`~/build/oms57/k-audit/src/linux`):
    `tools/asahi/dcpext26-startup-tests.py` PASS (including malformed `EPICUnit` `-EINVAL`),
    `tools/testing/selftests/drivers/gpu/apple-dcp/run.py --group boot` 6/6 PASS (including
    `v27-panel-handoff` and `t6041-v27-admission`), `--group edid` 4/4 PASS (including
    `service-rebind`), `tools/asahi/run-host-tests.py --only afk` 13/13 PASS, and
    `--only dcpext26` 23/23 PASS.
  - Binary verification of staged `linux-aurora 7.3.0.aurora1-3.1`
    (`~/build/oms57/k-audit/linux-aurora-7.3.0.aurora1-3.1-aarch64.pkg.tar.xz`, sha256
    `1fe7c524…c1afc`; `appledrm.ko`): `.rodata` inspection of the 96-byte `apple_dcp_hw_data`
    tables confirms byte offset `85` (`afk_name_fallback`) is `1` on `apple_dcp_hw_t6041`
    (`num_dptx_ports=2`) and `apple_dcp_hw_t6030` (`num_dptx_ports=1`) and `0` on
    `apple_dcp_hw_t6031` and `apple_dcp_hw_t6041_dcpext`; disassembly of `afk_recv_handle_init`
    confirms the `-ENOENT` firmware-27 branch tests `dcp->hw.afk_name_fallback` (`ldrb w10, [x8, #733]`,
    immediately after `afk_announced_names` at offset `732`) before logging
    `AFK[ep:%02x]: failed to extract init props: %d`.
  - Live boot and deep-sleep wake acceptance on `3.1` belongs to OMS-57; promoting
    `tools/derive-j616c-image`'s kernel pin stays in OMS-51.
- **Upstream PR plan:** do not duplicate `#3768`. Once `aurora-silicon/linux#3768` merges, open a
  minimal follow-up PR on `aurora-silicon/linux` adding only `.afk_name_fallback = true` on
  `apple_dcp_hw_t6041` in `drivers/gpu/drm/apple/dcp.c` (plus updating the comment in `afk.c`)
  with the J616c `3.1` boot/wake hardware receipt from OMS-57. For `omacom/omarchy-pkgs`
  (`pkgbuilds/linux-aurora`), edge's `7.3.0.aurora4-1` (`omacom/linux-aurora` `ea21b9af9a4c`)
  predates `#3768`; request intake after `#3768` and the T6041 follow-up merge (or carry
  `patches/linux-t6041-dcp-afk-name-fallback.patch` in the interim).
- **Check helper and host tests:** added read-only `tools/dcp-afk-check.sh` and 40 host tests in
  `tools/tests/dcp-afk-check-test.sh` (covering patched boot and wake logs, the exact live `2.3`
  `402e00000.dcp` `-2` line, post-wake `-2` regressions, `-22`/`-EINVAL` malformed EPIC errors,
  AFK parse errors, missing `powerlog-service`/`system` bindings, >256 KiB logs without SIGPIPE,
  exit-2 input/source errors, and patch fixture checks). Live on the J616c `2.3`,
  `bash tools/dcp-afk-check.sh` exits `1` reporting `402e00000.dcp:ep:20:-2(x1)` (`system=4
  powerlog_service=5 disp0_service=4` across 5 DCPs), `--device 402e00000.dcp --require-system`
  exits `1` flagging both the `-2` error and `system=0`, and `--device 3a2e00000.dcp
  --require-system` exits `0`.

### 9.105 Post-wake EDAC `event-log source 9`, PCIe/SDHCI/Bluetooth resume, and kernel cmdline remnants (OMS-65, 2026-12-02)
- **Scope:** audit the three remaining sleep/boot hygiene items noted after OMS-53 (9.94, 9.98, 9.99)
  against live J616c kernel logs across all 22 retained boots (`journalctl -k -b -21..0`), the
  running `2.3` kernel (`7.3.0-1-2.3-ARCH`, `~/build/oms47/k-ane`), the earlier `1.16` build
  (`~/build/oms53/k-s2r11`), and the staged `3.1` kernel (`aurora-silicon/linux` `db6da7821954`,
  `~/build/oms57/k-audit`). No speculative kernel patch is invented here; each item is root-caused
  from source and live logs.
- **1. Post-wake `apple_soc_edac` `event-log source 9` (`AIC_IRQ 476`):**
  - **Live J616c evidence across all 22 boots:** `event-log source 9` (`IRQ 249` on `1.13`..`1.16`,
    `2.2`, `2.3`; `IRQ 268` on `2.1`; AIC2 hwirq `66012` = `AIC_EVENT_TYPE_IRQ (0x10000) | 476`)
    fired **0 times** before sleep across all 22 boots and **0 times** on all 3 refused deep sleeps
    (boots `-21`, `-17`, `-14`, where `t6041_sleep_enter()` returned before commit). It fired on
    **6 of 6** completed deep-sleep wakes (`-20`, `-19`, `-18`, `-15`, `-12`, `-11`). On boot `-11`
    (`7.3.0-1-2.3-ARCH`), the first assertion landed at `[978.648678]`, 0.061 ms after `pcie-apple`
    finished its noirq link bring-up (`[978.648617]`) and before any normal device `resume()` callback
    ran (`apple_pmp` started at `[978.677014]`, `PM: suspend exit` at `[978.699701]`). It then
    repeated across every exponential backoff (`1s, 2s, 4s, 8s, 16s, 32s, 60s, 60s` — 9 UEs over
    ~185.6 s) until `apple_soc_edac` hit `APPLE_SOC_EDAC_MAX_RETRIES` (8) and logged
    `apple_soc_edac event-log-handler: event-log source 9 stays asserted, leaving IRQ 249 masked`.
  - **Source root cause (two interacting gaps, both still present in `3.1` `db6da7821954`):**
    1. **Leading suspect in `drivers/soc/apple/t6041-sleep.c`:** `t6041_sleep_commit()` (lines
       910–913) writes `0xa0100000` to `s->clkgen + {0x60, 0x64, 0x54, 0x50}` and
       `t6041_sleep_return()` (lines 1331–1333) writes `s->pre_clk[i]` back on wake, before IRQs
       unmask. In `arch/arm64/boot/dts/apple/t6041.dtsi` (lines 538, 573), `clk-mux` maps
       `0x500038000` inside the ClkGen SOC bank (`0x500000000..0x500080000`, `reg[3]` of
       `clock-controller@502800000`). Sibling `drivers/soc/apple/sleep-t6040.h` (lines 79–80, same
       `t604x` family and same `event-log-handler` node) explicitly documents: *"The clock mux words
       of ClkGen SOC are left alone: the PMGR drops AP writes to them and reports each through the
       event-log handler, and the wake finds them as they were."*
    2. **Missing DT status words and wake-latch metadata in `arch/arm64/boot/dts/apple/t604x.dtsi`:**
       between `2.3` and `3.1` (`db6da7821954`), `drivers/edac/apple_soc_edac.c` gained both
       `apple,wake-latched-sources` + `apple_soc_edac_resume_noirq()` (`aurora-silicon/linux#3659`,
       merged `45648c63f0bc`) and DT-driven W1C status decode/ack via `apple,event-logs`
       (`apple_soc_edac_event_log_status()`, see `#3825`; both confirmed present in staged `3.1`
       `apple_soc_edac.ko`). However, `t604x.dtsi` `event-log-handler` (`compatible =
       "apple,t6041-event-log", "apple,soc-event-log"`, verified in staged `3.1` `t6041-j616c.dtb`)
       still carries only the 21 interrupts (index 9 = `<AIC_IRQ 476 IRQ_TYPE_LEVEL_HIGH>` / `0x1dc`)
       with no `reg` apertures, no `apple,event-logs`, and no `apple,wake-latched-sources`. With no
       status register mapped, `apple_soc_edac_irq_thread()` cannot decode which block raised source
       9 or W1C-clear it, so it loops through 8 backoffs and masks IRQ 249.
  - **Why no patch yet & upstream plan (`aurora-silicon/linux`):** adding
    `apple,wake-latched-sources = <9>` without first inspecting the J616c ADT would silence a
    potentially real AP-write fault from `t6041-sleep.c`, while dropping the `s->clkgen` writes in
    `t6041-sleep.c` needs ADT confirmation of index 9 plus a live T6041 sleep/wake check that
    `s->pre_clk[]` survives sleep intact. Next steps: (a) dump `/arm-io/event-log-handler` (`reg`,
    `interrupts`, `event-logs`) from the J616c ADT in macOS/m1n1; (b) wire `reg` + `apple,event-logs`
    on `t604x.dtsi` `event-log-handler` so `apple_soc_edac` decodes and W1C-clears source 9; (c) test
    on J616c whether omitting `s->clkgen` writes in `t6041-sleep.c` (matching `sleep-t6040.h`)
    eliminates the assertion cleanly (or, if source 9 proves to be an unavoidable hardware wake-latch
    like T8112 source 2, mark `apple,wake-latched-sources = <9>`); (d) open the verified PR(s) on
    `aurora-silicon/linux`.
- **2. Post-wake PCIe / `sdhci-pci` / `hci_bcm4377` / `brcmfmac` resume errors — already fixed in `2.1`..`2.3` and hardened further in `3.1`:**
  - **Why earlier boots failed (`1.13`..`1.16`, boots `-20`, `-19`, `-18`, JOURNEY 9.98):**
    `drivers/pci/controller/pcie-apple.c` matched `apple,t6041-pcie` to `t602x_hw` (no `s2r_noirq`),
    so `/pcie@1cb0000000/pci@0,0` (BCM4388 Wi-Fi+BT) and `/pcie@1cb0000000/pci@1,0` (Genesys Logic
    GL9755 SD reader `17a0:9755`) retrained only after child endpoints tried D3hot/unknown -> D0,
    producing 6 errors per wake (`brcmfmac 0000:01:00.0`, `sdhci-pci 0000:02:00.0`, and `hci_bcm4377
    0000:01:00.1` `Unable to change power state ... device inaccessible`, `Bluetooth: hci0: power
    lost in the sleep, rebinding the driver`, `hci_bcm4377 0000:01:00.1: transport needs hardware
    reset on next open`, and `pci 0000:01:00.1: reprobe after command timeout deferred`). `sdhci_gl9755`
    also lacked vendor-register restore after power loss.
  - **Already fixed between `1.16` (`07ab25e0`) and `2.1`/`2.3` (`42169a04`), verified in source diffs
    and live boots `-15`, `-12`, `-11`:**
    - `drivers/pci/controller/pcie-apple.c`: `t6041_hw` with `.s2r_noirq = true`, stateless
      `apple_pcie_link_pwren()` device link to the SMC PWREN GPIO provider, `IRQF_NO_SUSPEND` on port
      IRQs, phased noirq bring-up `apple_pcie_hib_ports_up_noirq()` / `apple_pcie_hib_ports_phased()`
      with PCIe r5.0 100 ms settle before child functions resume, and `apple_pcie_hib_no_l1_2()` to
      keep L1.2 off on retrained links.
    - `drivers/mmc/host/sdhci-pci-gli.c`: `gl9755_resume()` restoring `gl9755_hw_setting()` and
      `gl9755_vendor_init()` before `sdhci_pci_gli_resume()`.
    - `drivers/bluetooth/hci_bcm4377.c`: `power_lost` + `bcm4377_power_lost_work()` asynchronously
      rebooting BCM4388 BT firmware after wake without a redundant FLR or timeout reprobe.
    - **Live J616c result on boots `-15` (`2.1`), `-12` (`2.2`), `-11` (`2.3`):** `0` PCIe/SDHCI/BT
      resume errors; both links report `S2R: /pcie@1cb0000000/pci@{0,1},0 link back before its
      functions resume` and `S2R: L1.2 off on the link set up again`; `hci_bcm4377` completes hardware
      reset recovery in ~320 ms and logs `Bluetooth: hci0: firmware booted again after the sleep`;
      `brcmfmac` reloads BCM4388/6 firmware cleanly.
  - **Additional `3.1` (`db6da7821954`) hardening verified in source and staged binaries (`System.map`,
    `t6041-sleep.o`, `hci_bcm4377.ko`, `sdhci-pci.ko`):** `t6041-sleep.c` adds `t6041_gp_ports_stop()`
    (entering L2 and asserting PERST# cleanly before GP PCIe power-off, matching `sleep-t6040.h`),
    `brcmfmac/pcie.c` adds `brcmf_pcie_intr_quiesce()` (`irq_ready` ordering fix), and
    `hci_bcm4377.c` adds `bcm4377_fixup_codecs_v2()` for BCM4388. No new kernel patch is needed in
    OMS-65; remaining OMS-57 hardware checks on `3.1` are 2 back-to-back deep sleeps in one boot and
    an SD card mount/read before and after wake. Track open upstream `hci_bcm4377` PRs
    `aurora-silicon/linux#3763` and `#3923` (boot-ROM check / nonzero-bootstage FLR after sleep) for
    multi-cycle edge cases.
- **3. Kernel cmdline remnant (`log_buf_len=16M`):**
  - **Exact source:** live `/proc/cmdline` ends with `log_buf_len=16M`. Read-only diffs of
    `/etc/default/grub.oms53-bak` vs `/etc/default/grub` and `/etc/default/limine.oms53-bak` vs
    `/etc/default/limine` confirm `log_buf_len=16M` is the sole difference — left behind from the
    OMS-53 bisect (9.94) in `GRUB_CMDLINE_LINUX_DEFAULT`, then propagated into `/etc/default/limine`
    (`KERNEL_CMDLINE[default]`) by `/etc/boot/hooks/pre.d/20-omarchy-mac-cmdline`
    (`/usr/bin/omarchy-mac-limine-cmdline`) on every UKI rebuild. Confirmed absent from
    `tools/derive-j616c-image` and `patches/j616c-installer.patch` (fresh installs are unaffected;
    host-only cleanup on this Mac).
  - **Host cleanup (needs Allan's approval; fold into OMS-57's `3.1` install reboot):**
    ```bash
    # Read-only check (expect only +log_buf_len=16M on GRUB_CMDLINE_LINUX_DEFAULT):
    diff -u /etc/default/grub.oms53-bak /etc/default/grub
    # Backup, restore, regenerate Limine + UKI (undo: sudo cp /etc/default/grub.pre-oms65-bak /etc/default/grub && sudo omarchy-mac-limine-cmdline && sudo limine-mkinitcpio):
    sudo cp -a /etc/default/grub /etc/default/grub.pre-oms65-bak &&
      sudo cp /etc/default/grub.oms53-bak /etc/default/grub &&
      sudo omarchy-mac-limine-cmdline &&
      sudo limine-mkinitcpio &&
      { grep -c log_buf_len /etc/default/grub /etc/default/limine || true; }
    ```
    Expected final output: `0` for both files (and after reboot, `bash tools/wake-edac-pcie-check.sh`
    reports `cmdline_debug_flags: none`).
  - **Non-cmdline `modprobe.d` note:** live boots also log two unrelated package-owned module
    parameter warnings (`appledrm: unknown parameter 'show_notch' ignored` from
    `/usr/lib/modprobe.d/asahi-notch.conf` owned by `omarchy-mac 0.2.12-1`, and `apple_sep: unknown
    parameter 'xart_writes' / 'provision_keybag' ignored` from `/etc/modprobe.d/omarchy-mac-touchid.conf`);
    these are outside `/proc/cmdline` and owned by `omarchy-mac` packaging.
- **Check helper and host tests:** added read-only `tools/wake-edac-pcie-check.sh` and 55 host tests
  in `tools/tests/wake-edac-pcie-check-test.sh` (covering suspend/wake/refused cycle accounting,
  `apple_soc_edac` UE/hardware-error deduplication and source grouping, `3.1` wake-latched
  suppression, `pcie-apple`/`sdhci-pci`/`hci_bcm4377`/`brcmfmac` resume errors and healthy noirq
  recovery markers, debug cmdline flag detection without leaking `rd.luks.name` UUIDs, >256 KiB logs
  without SIGPIPE, `dmesg` fallback, and exit-2 error paths). Live on the J616c:
  - `bash tools/wake-edac-pcie-check.sh` (current boot `0`): exits `1` on `cmdline_debug_flags:
    log_buf_len=16M` (`edac_errors: total=0`, `pcie_resume_errors: total=0`).
  - `bash tools/wake-edac-pcie-check.sh --boot -11 --skip-cmdline --require-wake` (`2.3` deep wake):
    exits `1` reporting `edac_errors: total=9 boot=0 wake=9 masked=1 sources=event-log source 9(x9)`,
    `pcie_resume_errors: total=0`, and `pcie_wake_recovery: noirq_links_back=2 l1_2_off=2
    bt_reset_ok=1 bt_fw_rebooted=1`.
  - `bash tools/wake-edac-pcie-check.sh --boot -20 --skip-cmdline` (`1.13` pre-`s2r_noirq` deep wake):
    exits `1` catching both `event-log source 9(x9)` and all 6 PCIe/SDHCI/BT resume errors
    (`brcmfmac:d0-inaccessible`, `sdhci-pci:d0-inaccessible`, `hci_bcm4377:d0-inaccessible`,
    `bluetooth:power-lost-rebind`, `hci_bcm4377:reset-needed`, `pci:reprobe-deferred`).
  - `bash tools/wake-edac-pcie-check.sh --boot -14 --skip-cmdline --require-wake` (refused deep sleep):
    exits `1` reporting `refused=1 completed_wakes=0`.

### 9.106 Early DRM `XR24` fbdev warnings on fw27 & `gpu0..3-thermal` `sustainable-power` fix (OMS-69, 2026-12-03)

Read-only inspection of live J616c (`7.3.0-1-2.3-ARCH`, macOS 27.2 `26B123` stub) kernel logs
(`journalctl -k -b 0` and `-b -1`), `/sys/class/thermal/thermal_zone*`, `/sys/class/hwmon/hwmon0`
(`macsmc_hwmon`), `/sys/class/graphics/fb0`, `modetest -M apple -p`, and source/binary audit of
staged `linux-aurora 7.3.0.aurora1-3.1` (`aurora-silicon/linux` `db6da7821954`) resolved both
boot-time kernel warnings:

- **1. Early DRM `XR24` fbdev probe warnings on DCP firmware 27 — diagnosed (cosmetic; fbdev succeeds as `AR24`; upstream core-DRM design decision, no kernel patch):**
  - **Live evidence (boots `0` and `-1`, `7.3.0-1-2.3-ARCH`; unchanged in staged `3.1` `appledrm.ko`):**
    immediately after `[drm] Initialized apple 1.0.0 for display-subsystem on minor 2`, the kernel
    logs five `apple-drm display-subsystem: [drm] format XR24 little-endian (0x34325258) not
    supported` warnings (one per CRTC/primary plane: internal DCP + four `dcpext`) followed by
    `apple-drm display-subsystem: [drm] No compatible format found`, and then immediately registers
    `apple-drm display-subsystem: [drm] fb0: appledrmfb frame buffer device`. Live
    `/sys/class/graphics/fb0` is healthy (`name=appledrmfb`, `bits_per_pixel=32`,
    `modes=U:3456x2160p-0`, `virtual_size=3456,2160`, `stride=13824`), and Plymouth + fbcon run
    cleanly. `modetest -M apple -p` confirms all five primary planes (IDs `35`, `54`, `74`, `87`,
    `100`) and all five overlay planes advertise the exact same 11 alpha/YUV formats (`AB4H AR30
    AR24 AB24 NV12 NV16 NV24 P010 P210 P030 P230` — no `XR24`/`XB24`/`XR30`) and blend modes
    `Pre-multiplied=0 Coverage=1` (no `None`).
  - **Source-code root cause (two interacting layers in `db6da7821954`):**
    1. **Intentional `XR24` omission in `appledrm`:** `apple_drm_setup_dcp()`
       (`drivers/gpu/drm/apple/apple_drv.c:1891-1914`) sets `xrgb_is_alpha = true` for
       `apple,t6041-dcp`, `apple,t6041-dcpext`, and `apple,t8142-dcp` under `DCP_FIRMWARE_V_27_0`
       (alongside `DCP_IOMFB_METHODS_H17G`), so `apple_plane_init()`
       (`drivers/gpu/drm/apple/plane.c:845-853`) exposes `dcp_overlay_formats` on primary planes.
       DCP firmware 27 ignores `iomfb_enqueue_opaque_x()` (`drivers/gpu/drm/apple/iomfb.c:439-441`)
       and blends the fourth byte of an `XRGB8888` surface as straight alpha (`X = 0` stays black;
       on AGX, `B8G8R8X8` leaves PBE Swizzle A at channel 0, storing `X = R` and turning `R = 0`
       blues/cyans black, as also measured in `aurora-silicon/linux#1873`). Re-advertising `XR24`
       in `appledrm` without a firmware-27 opaque-X control would regress rendering.
    2. **Core DRM integer `color_mode` probe in `drm_fb_helper`:** `apple_drm_bind()`
       (`apple_drv.c:2698`) calls `drm_client_setup_with_fourcc(&apple->drm, DRM_FORMAT_XRGB8888)`.
       Even if `apple_drv.c` passed `DRM_FORMAT_ARGB8888`, `drm_fbdev_client_setup()`
       (`drivers/gpu/drm/clients/drm_fbdev_client.c:140-168`, `/* TODO: Use format info throughout
       DRM */`) collapses any 32-bpp format into `color_mode = 32`, and
       `drm_driver_color_mode_format(dev, 32)` (`drivers/gpu/drm/drm_fourcc.c:158-168`)
       unconditionally maps `32` to `drm_driver_legacy_fb_format(dev, 32, 24)` (`XR24`); no
       `color_mode` value ever maps to `DRM_FORMAT_ARGB8888`. `__drm_fb_helper_find_sizes()`
       (`drivers/gpu/drm/drm_fb_helper.c:1355-1439`) probes `XR24` against each of the 5 CRTCs'
       primary planes (emitting the 5 `format XR24 ... not supported` warnings + `No compatible
       format found`), falls back to `(bpp=32, depth=24)`, and then calls
       `apple_drm_fbdev_probe()` (`apple_drv.c:374-396`, from merged
       `aurora-silicon/linux#1364`, verified in staged `3.1` `appledrm.ko` at `0x2af8..0x2b0c`),
       which immediately overrides `sizes->surface_bpp = 32; sizes->surface_depth = 32` (`AR24`)
       so `drm_fbdev_dma_driver_fbdev_probe()` allocates an opaque-alpha `AR24` framebuffer and
       succeeds. (Verified `drivers/gpu/drm/clients/drm_log.c:185-193` already iterates
       `plane->format_types[]` and picks `AR24` directly without warning.)
  - **Why no patch is carried:** silencing the 6 harmless warnings while keeping `xrgb_is_alpha`
    requires a core Linux DRM change (`drivers/gpu/drm/drm_fb_helper.c` falling back from `XR24` to
    `AR24` in `drm_fb_helper_find_format()`, or completing DRM's `TODO` to pass `struct
    drm_format_info` through `drm_fb_helper` instead of integer `preferred_bpp`). That belongs to
    upstream `dri-devel` / `aurora-silicon/linux` core DRM design rather than an out-of-tree carry.
- **2. `gpu0-thermal`..`gpu3-thermal` `power_allocator: sustainable_power will be estimated` — fixed in `patches/linux-t6041-gpu-thermal-sustainable-power.patch`:**
  - **Live evidence (boots `0` and `-1`, `7.3.0-1-2.3-ARCH`; confirmed still missing in staged `3.1` `t6041-j616c.dtb`):**
    boot logs four `KERN_WARNING` lines: `thermal thermal_zone18..21: power_allocator:
    sustainable_power will be estimated`. In `/sys/class/thermal`, `thermal_zone18..21`
    (`gpu0-thermal`..`gpu3-thermal`, sensors `Tg05`/`Tg1V`/`Tg2Q`/`Tg3q` at `&smc_hwmon` indices
    `23`/`39`/`46`/`54`, all verified exact against the 55 temperature children of `&smc_hwmon`)
    run `policy=power_allocator` with `sustainable_power=0`, `k_po=0`, `k_pu=0`, `k_i=1`, `k_d=0`,
    two passive trips (`90000` mC switch-on, `101000` mC control), a `118000` mC critical trip, and
    three CPU cooling devices (`cooling_device0..2`: P0 `policy0` CPUs `0,5-8`, E `policy1` CPUs
    `1-4`, P1 `policy9` CPUs `9-13` on this 14-core J616c). By contrast, `thermal_zone1`
    (`cpu-die-thermal`) has `sustainable_power=48000`, `k_po=12288`, `k_pu=24576`, `k_i=1228`.
    (Note: `temp` returning `errno=61` / `-ENODATA` on `gpu0..3-thermal` and all 33 `GPU Tg*`
    channels of `hwmon0` while idle is intentional via `apple,no-data-below-millicelsius = <10000>`
    because a power-gated GPU reports ~0 °C.)
  - **Source-code root cause (`arch/arm64/boot/dts/apple/t6041-j614c-j616c.dtsi:1032-1270` and
    `drivers/thermal/gov_power_allocator.c:118-139,208-230,755-764`):**
    `aurora-silicon/linux#1447` added `gpu0..3-thermal` before T6041 had CPU `opp-microwatt` tables
    or measured `sustainable-power`, so it omitted `sustainable-power`. Later, `t6041.dtsi` gained
    CPU `opp-microwatt` and `t6041-j614c-j616c.dtsi` gained J614c-measured `sustainable-power =
    <48000>` on `cpu-die-thermal` (lines 179–196: 48–51 W sustained all-core FMA load on the
    smaller 14-inch J614c chassis, conservative for both J614c and J616c), `2000` on `cpu-e0..e3`,
    and `24000` on `cpu-p00..p15`, but `gpu0..3-thermal` were never updated. Without
    `sustainable-power`, `power_allocator_bind()` logs the four warnings and leaves `k_po=0,
    k_pu=0, k_i=1`, and once any GPU sensor reaches `90 °C`, `estimate_sustainable_power()` sums
    the *minimum-OPP* power of the three CPU clusters (`cpufreq_state2power()` at `instance->upper`:
    `5*513 + 4*81 + 5*561 = 5694 mW` on the 14-core J616c, `6*513 + 4*81 + 6*561 = 6768 mW` on a
    16-core T6041) — collapsing the CPU power budget to ~5.7–6.8 W instead of 48 W (the same
    failure mode that blocked `aurora-silicon/linux#2356`). Sibling `t6040-gpu-thermal.dtsi` sets
    `sustainable-power = <51300>` on all seven `gpu0..6-thermal` zones, matching its
    `cpu-die-thermal`.
  - **Patch and verification (`patches/linux-t6041-gpu-thermal-sustainable-power.patch`):**
    `git format-patch` against `aurora-silicon/linux` `db6da7821954` adding `sustainable-power =
    <48000>;` to `gpu0-thermal`..`gpu3-thermal` in `arch/arm64/boot/dts/apple/t6041-j614c-j616c.dtsi`
    (with human-only `Signed-off-by: Allan Clempe <allan.clempe@gmail.com>`). With `48000` mW and
    `101000 - 90000 = 11000 mC`, `estimate_pid_constants()` initializes `k_po = (48000 << 10) /
    11000 = 4468`, `k_pu = (96000 << 10) / 11000 = 8936`, `k_i = 893`, `k_d = 0` at bind.
    Verified:
    - `git apply --check` and `git am` pass cleanly on pristine `db6da7821954`.
    - `scripts/checkpatch.pl --strict --no-tree`: 0 errors, 0 warnings, 0 checks (36 lines).
    - `cpp` + `dtc` builds of both `t6041-j616c.dtb` and `t6041-j614c.dtb` succeed with zero new
      warnings; `diff -u` of decompiled DTBs (`dtc -I dtb -O dts -s`) confirms the sole change in
      both DTBs is `+sustainable-power = <0xbb80>;` (`48000`) on `gpu0-thermal`..`gpu3-thermal`.
  - **Upstream PR plan:** open a single-commit DT PR on `aurora-silicon/linux` (`fix/` branch
    against `main`) with `patches/linux-t6041-gpu-thermal-sustainable-power.patch` once boot-tested
    on J616c (verifying 0 `sustainable_power will be estimated` warnings and `sustainable_power=48000`,
    `k_po=4468`, `k_pu=8936`, `k_i=893` on `thermal_zone18..21`). Keep `tools/derive-j616c-image`
    untouched here (kernel pin promotion belongs to OMS-51).
- **Check helper and host tests:** added read-only `tools/early-drm-thermal-check.sh` and 64 host
  tests in `tools/tests/early-drm-thermal-check-test.sh` (covering clean patched boot, fw27 `XR24`
  strict failure vs `--allow-xr24-fbdev-warn`, non-masking of missing `appledrmfb` / non-`XR24` /
  fbdev setup failure / DCP format warnings, unpatched J616c log+sysfs cross-annotation,
  `power_allocator` and `thermal_of` log errors, missing cdevs, `step_wise` exemption, numeric zone
  sorting, gated `ENODATA` temp tolerance vs `EIO` temp error, >300 KiB logs without SIGPIPE,
  `dmesg` fallback, exit-2 error paths, and `git apply --check` of the DT patch). Live on J616c:
  - `bash tools/early-drm-thermal-check.sh` (boot `0`): exits `1`, reporting `xr24=5`,
    `drm_no_compat_format: 1`, `drm_fbdev_registered: 1`, `thermal_sustainable_est_warns: total=4`
    (`thermal_zone18(gpu0-thermal)..thermal_zone21(gpu3-thermal)`), `cpu_die_sustainable_power_mw:
    48000`, `zero_sustainable=4`, `uninit_pid=4`, `gated_temp=4`, `temp_errors=0`.
  - `bash tools/early-drm-thermal-check.sh --boot -1 --skip-thermal`: exits `1`, reporting the same
    `xr24=5`, `no_compat_format=1`, `drm_fbdev_registered=1`, and 4 `sustainable_power` warnings.

### 9.110 `systemd-growfs` LUKS2 `crypt_resize()` `EPERM` on every boot: root cause and `omarchy-mac-boot` fix (OMS-68, 2026-12-03)

- **Observed live on the J616c (`systemd 262.2-1`, `cryptsetup 2.8.9-1`, `omarchy-mac-boot 20261129-3`):**
  - Across **all 22 retained boots** (`-21` through `0`: 17 boots at `119.9G` before manual partition
    expansion on boot `-5`, and 5 boots at `247.9G` afterward), `systemd-growfs-root.service` ran on
    every boot and logged a `PRIORITY=3` (`LOG_ERR`) error plus a `PRIORITY=4` (`LOG_WARNING`):
    ```
    PRIORITY=3 src/growfs/growfs.c:80  resize_crypt_luks_device : crypt_resize() of /dev/nvme0n1p6 failed: Operation not permitted
    PRIORITY=4 src/growfs/growfs.c:206 run                      : Unable to resize underlying device of "/", proceeding anyway: Operation not permitted
    PRIORITY=6 src/growfs/growfs.c:227 run                      : Successfully resized "/" to 247.9G bytes.
    ```
  - `systemd-growfs-root.service` itself finishes `active (exited)` (`Result=success`,
    `ExecMainStatus=0`) because `systemd-growfs` treats underlying-device resize failure as
    non-fatal and proceeds to `BTRFS_IOC_RESIZE` (a no-op once full size), so `systemctl --failed`
    shows 0 failed units even while `journalctl -p err` records an error on every boot.
  - On the live J616c, `/dev/nvme0n1p6` is `519933952` sectors (`266206183424` bytes),
    `/dev/mapper/root` (`dm-0`, `CRYPT-LUKS2`) is `519901184` sectors (`266189406208` bytes —
    exactly `32768` sectors / `16.0 MiB` smaller, the LUKS2 header offset), and btrfs `Device size`
    is `266189406208` bytes (`100%` of `dm-0`). Nothing remains to grow.
  - `/etc/fstab` carries the image-builder root row:
    `UUID=4f4d5801-524f-4f54-8000-000000000001  /  btrfs  noatime,compress=zstd:1,x-systemd.growfs,subvol=@  0 0`,
    which causes `systemd-fstab-generator` to link
    `/run/systemd/generator/-.mount.wants/systemd-growfs-root.service` on every boot.
- **Exact root cause (three layers verified directly in upstream C and shell sources):**
  1. **Where `x-systemd.growfs` originates (`omacom/omarchy-mac-installer`):**
     `image-builder/bin/build-mac-image` (`seal_images()` lines 1713–1735) packs `root.img` tight to
     its contents and `write_fstab()` (line 1090; asserted verbatim by `image-builder/bin/mac-image-check`
     `check_fstab()`, line 445) writes `x-systemd.growfs` on `/` so the compact btrfs image fills
     the target GPT partition on first boot.
  2. **Why `omarchy-mac-boot` leaves it behind on encrypted Macs (`omacom/omarchy-mac-pkgs` `05b30d24`, matching installed `omarchy-mac-boot 20261129-3` byte-for-byte):**
     In the initramfs on boot 1, `omarchy-mac-boot/files/usr/lib/omarchy/initcpio/omarchy-mac-encrypt`
     shrinks the compact btrfs by 32 MiB, converts only the compact extent to LUKS2 in place, opens
     `/dev/mapper/root`, and runs `cryptsetup resize --batch-mode --key-file "$BOOT_KEY" ... root`
     (`omarchy_mac_encrypt_resize_luks()`, line 661) to grow the LUKS2 mapping to the full GPT
     partition. However, it deliberately left btrfs growth to `x-systemd.growfs` (and left
     `x-systemd.growfs` in `/etc/fstab` permanently). Likewise, `@factory` is snapshotted at image
     build time before first-boot encryption, so `omarchy-mac-boot/lib/factory-reset.sh`
     (`stage_reset_unlock()`) also restores an `/etc/fstab` carrying `x-systemd.growfs` on an
     encrypted factory reset.
  3. **Why `crypt_resize()` unconditionally returns `-EPERM` (`systemd 262.2` + `cryptsetup 2.8.9`, unchanged on both upstream `main` branches):**
     - `systemd/src/growfs/growfs.c` (`resize_crypt_luks_device()`, lines 65–80) creates a fresh
       `struct crypt_device *cd` via `crypt_init(&cd, "/dev/nvme0n1p6")` + `crypt_load(cd, CRYPT_LUKS, NULL)`
       and immediately calls `crypt_resize(cd, main_devpath, 0)`. It has no passphrase/token and
       never calls any keyslot activation, so `cd->key_in_keyring` is always `0`.
     - `cryptsetup/lib/setup.c` (`crypt_resize()`, lines 3902–3916) queries the active dm-crypt
       device (`dm_query_device()`), which has `CRYPT_ACTIVATE_KEYRING_KEY` set for every LUKS2
       device opened on modern kernels (`systemd-cryptsetup` / `cryptsetup open` store the volume
       key in the kernel keyring as a `logon` key rather than returning raw key hex in dm status).
       Line 3913 then executes:
       ```c
       if ((dmdq.flags & CRYPT_ACTIVATE_KEYRING_KEY) && !crypt_key_in_keyring(cd)) {
               r = -EPERM;
               goto out;
       }
       ```
       Because that check runs **before** the `if (new_size == dmdq.size)` no-op check (line 4027),
       `crypt_resize()` returns `-EPERM` unconditionally on every boot — even when the mapping is
       already at maximum size — and `systemd-growfs` can never resize a keyring-backed LUKS2
       container anyway (contrast `cryptsetup/src/cryptsetup.c:action_resize()`, which unlocks a
       keyslot or token with `CRYPT_ACTIVATE_KEYRING_KEY` before calling `crypt_resize()`, which is
       why manual `cryptsetup resize root` on boot `-5` prompted for the passphrase).
- **Engineering decision (fix in `omacom/omarchy-mac-pkgs`, leave `omarchy-mac-installer` and `tools/derive-j616c-image` untouched):**
  - **Keep `x-systemd.growfs` in the unencrypted disk image (`build-mac-image` / `mac-image-check` / `tools/derive-j616c-image`):**
    On unencrypted (`encrypt=0`) installs, `devno == main_devno` so `systemd-growfs` skips
    `resize_crypt_luks_device()` and grows plaintext btrfs cleanly on boot 1 with zero errors.
    Stripping `x-systemd.growfs` inside `tools/derive-j616c-image` would break `encrypt=0` installs
    (leaving `/` stuck at the compact image size) and break `encrypt=1` installs running an
    unpatched `omarchy-mac-boot`. `tools/derive-j616c-image` (including kernel pins and `IgnorePkg`
    holds for OMS-51) therefore stays untouched.
  - **Fix all three encrypted-root touchpoints in `omacom/omarchy-mac-pkgs` (`omarchy-mac-boot`):**
    1. `omarchy-mac-boot/files/usr/lib/omarchy/initcpio/omarchy-mac-encrypt`: in
       `omarchy_mac_encrypt_finish()` right after `omarchy_mac_encrypt_resize_luks` and
       `omarchy_mac_encrypt_mount_opened`, run `btrfs filesystem resize max "$ROOT_MNT"`
       (`omarchy_mac_encrypt_resize_btrfs()`) and strip `x-systemd.growfs` from active `/` rows in
       `$ROOT_MNT/etc/fstab` (`omarchy_mac_encrypt_drop_growfs()`, using only binaries bundled by
       `files/usr/lib/initcpio/install/omarchy-mac-encrypt`: `btrfs`, `awk`, `chmod`, `sync`, `mv`,
       `rm`; preserving spacing/comments/non-root mounts and falling back to `defaults` if it was
       the only option). Idempotent across `phase=encrypted` retries, gives the chroot UKI/initramfs
       rebuild full partition free space, and eliminates `crypt_resize()` `EPERM` from boot 1 onward.
    2. `omarchy-mac-boot/lib/factory-reset.sh`: add `fstab_drop_growfs()` and call it from
       `stage_reset_unlock()` (encrypted resets only) so a factory reset from the pre-encryption
       `@factory` snapshot does not re-introduce `x-systemd.growfs` on an already full-size LUKS2
       root; unencrypted resets leave `x-systemd.growfs` intact.
    3. `omarchy-mac-boot/bin/omarchy-mac-snapshot-check`: strip `x-systemd.growfs` from `$4` in
       `fstab_root()` when comparing `$root/etc/fstab` against `$restored/etc/fstab`. `x-systemd.growfs`
       is a userspace systemd generator flag, not a kernel/Limine mount option; ignoring it prevents
       already-installed Macs that clean `/etc/fstab` from having pre-cleanup snapper snapshots
       falsely rejected (`mounts / differently`), while preserving refusal of any real device,
       fstype, `subvol=`, or option mismatch.
    4. Update `mac-manual/content/10-boot.md` and `omarchy-mac-boot/test/{mac-encrypt,mac-reset,snapshot-check}-test.sh`
       per `omacom/omarchy-mac-pkgs`'s `AGENTS.md`.
- **Upstream patch (`patches/omarchy-mac-boot-growfs-luks.patch`), check helper, and tests:**
  - Plain `git diff` (standard `a/`/`b/` prefixes) against `omacom/omarchy-mac-pkgs` `main`
    `05b30d24712bd075574d02b4772c684d75b2e461`; documented in `patches/README.md`.
  - Verified cleanly on pristine `05b30d24`: `.github/scripts/check-scope`,
    `.github/scripts/check-architecture-gates`, `bash -n`, `mac-encrypt-test.sh`,
    `mac-encrypt-recovery-test.sh`, `mac-reset-test.sh`, `snapshot-check-test.sh`,
    `mac-limine-cmdline-test.sh`, and `mac-first-boot-test.sh` all pass with exit `0`.
  - Verified the three runtime hunks apply cleanly to temporary copies of installed
    `omarchy-mac-boot 20261129-3` and execute all behaviors cleanly in isolated temp dirs.
  - Added read-only `tools/growfs-luks-check.sh` and 90 host unit tests in
    `tools/tests/growfs-luks-check-test.sh` (patch format/apply, patched upstream script execution,
    healthy/broken/unencrypted/mapper/stale-log/failed-unit/bullet-systemctl/no-root/non-root
    replays, >350 KiB journal streaming without SIGPIPE, decoy UUID/sshfs/keyfile/hostname
    zero-leakage assertions, and exit-2 error paths).
  - Live on the J616c (`2026-12-03`):
    - `bash tools/growfs-luks-check.sh`: exits `1` (2 issues: `x-systemd.growfs` on LUKS-backed `/`,
      and `crypt_resize_eperm=1` on `/dev/nvme0n1p6`), reporting `dm_type=CRYPT-LUKS2`,
      `dm_sectors=519901184`, `slave_sectors=519933952`, `header=16.0MiB`,
      `root_service=loaded/active/exited/success`, `last_resized=247.9G`, and zero private
      UUID/mount leakage.
- **Host remediation & undo for Allan (OMS-57 — not run here):**
  - Note on snapshots: until `omarchy-mac-boot` ships the `omarchy-mac-snapshot-check` `fstab_root()`
    update from `patches/omarchy-mac-boot-growfs-luks.patch`, `omarchy-mac-snapshot-check` compares
    raw `$4` of `/etc/fstab` on restore, so restoring a snapper snapshot taken *before* this edit
    would report `mounts / differently` (snapshots taken after the edit restore cleanly, and
    restoring `/etc/fstab.oms68-bak` puts exact pre-edit parity back if ever needed).
  - Read-only pre-check, backup, atomic removal of `x-systemd.growfs` from `/` only, `findmnt --verify`
    before and after replacement, and `systemctl daemon-reload`:
    ```bash
    # Read-only pre-check (confirm dm-0 and btrfs already fill nvme0n1p6 minus 16 MiB LUKS2 header)
    bash tools/growfs-luks-check.sh || true
    findmnt --verify
    btrfs filesystem usage -b / | grep 'Device size:'

    # Backup /etc/fstab
    sudo cp -a /etc/fstab /etc/fstab.oms68-bak

    # Stage updated fstab removing ONLY x-systemd.growfs from the active / row
    tmp=$(mktemp)
    awk '
      function replace_field4(line, new_val,    pos, rest, fld, s, l) {
        pos = 1; rest = line
        for (fld = 1; fld <= 4; fld++) {
          if (!match(rest, /[^ \t]+/)) return line
          s = pos + RSTART - 1; l = RLENGTH
          if (fld == 4) return substr(line, 1, s - 1) new_val substr(line, s + l)
          pos = s + l; rest = substr(line, pos)
        }
        return line
      }
      $1 !~ /^#/ && $2 == "/" {
        n = split($4, opts, ","); out = ""; removed = 0
        for (i = 1; i <= n; i++) {
          if (opts[i] == "x-systemd.growfs") { removed = 1; continue }
          if (opts[i] != "") out = (out == "" ? opts[i] : out "," opts[i])
        }
        if (removed) {
          if (out == "") out = "defaults"
          print replace_field4($0, out); next
        }
      }
      { print }
    ' /etc/fstab >"$tmp"

    # Inspect diff and validate staged fstab BEFORE replacing /etc/fstab
    diff -u /etc/fstab "$tmp" || true
    findmnt --verify --tab-file "$tmp"

    # Install atomically (same filesystem, root:root 0644) and reload systemd generators
    sudo install -o root -g root -m 0644 "$tmp" /etc/.fstab.oms68-new
    sudo mv -f /etc/.fstab.oms68-new /etc/fstab
    rm -f "$tmp"
    sudo findmnt --verify
    sudo systemctl daemon-reload

    # Verify generator no longer pulls systemd-growfs-root.service
    ls -la /run/systemd/generator/-.mount.wants/ 2>/dev/null || echo "(no -.mount.wants)"
    ```
  - After the next reboot (fresh boot journal with 0 `systemd-growfs` `EPERM` lines), verify:
    `bash tools/growfs-luks-check.sh --require-luks` exits `0` (`root_growfs=no`,
    `crypt_resize_eperm=0`, `result: PASS (0 issues)`), and `journalctl -b 0 -t systemd-growfs`
    prints no entries.
  - **Undo:**
    ```bash
    sudo mv /etc/fstab.oms68-bak /etc/fstab
    sudo findmnt --verify
    sudo systemctl daemon-reload

### 9.112 Durable `pam_aurora_touchid.so` re-arm across lock screen and local root login stacks (OMS-40, 2026-12-03)

Task: **OMS-40** (Clocktopus Goal G-20).

- **Live state on the J616c (`omarchy-mac 0.2.12-1`, `aurora-touchid-rearm 20261128-1`, `omarchy-dev 4.6.0.r8775.g35a994f-1`, `pam 1.7.3-1`):**
  - Since 9.49 (2026-11-21), Omarchy upstream packaged `aurora-touchid-rearm 20261128-1` (`omacom/omarchy-pkgs`, built from `aurora-silicon/aurora-sep-userspace` `068b56677595` `touchid-rearm/`) as a direct dependency of `omarchy-mac 0.2.12-1`, and landed `omarchy-mac/lib/touchid-pam` (`omacom/omarchy-mac-pkgs#168`, `4af2483`).
  - Two deliberate upstream decisions in `omacom/omarchy-pkgs`'s `aurora-touchid-rearm 20261128-1`:
    1. `aurora-touchid-boot.service` and `/etc/aurora/touchid.conf` are omitted from the package, settling 9.49's boot-wait warning so Touch ID works from the first login after boot.
    2. `root-callers-only.patch` (`if (cred.uid != 0) { answer("refused root callers only\n"); return 1; }`) and `SocketMode=0600` (`root:root`) on `/run/aurora-touchid-rearm.sock` restrict the helper to UID `0` callers only, because `/usr/lib/pam.d/aurora-touchid-rearm` verifies via bare `pam_unix.so` without `pam_faillock.so` (`MaxConnections=8`).
  - Live `/etc/pam.d/` inspection (read-only):
    - `/usr/lib/security/pam_aurora_touchid.so` is installed (`0755 root:root`), `aurora-touchid-rearm.socket` is active (`srw------- 1 root root /run/aurora-touchid-rearm.sock`), `/etc/omarchy-mac/touchid-on` and `/dev/sep-bio-rearm` exist, and `aurora-touchid-rearm@.service.d/50-omarchy-mac-touchid.conf` gates activation on both.
    - `/etc/pam.d/sudo` (setuid root) and `/etc/pam.d/polkit-1` (`polkit-agent-helper@.service`, socket-activated as root) already carry `touchid-pam`'s managed block (`# omarchy-mac: a password here re-arms Touch ID; turning Touch ID off removes this` followed by `-auth      optional                    pam_aurora_touchid.so`) straight after `auth include system-auth`, verified working in the journal (`aurora-touchid-rearm[11631]: noted a password authentication of clempe for Touch ID`).
    - **Gap 1 — Local root logins (`greetd` / `omarchy-login` and console `login`) are unwired:** `/etc/pam.d/omarchy-login` -> `auth include greetd` -> `auth include system-local-login` -> `system-login` -> `system-auth` (`greetd` runs as UID `0`), and `/etc/pam.d/login` -> `auth include system-local-login` (runs as UID `0`), have no `pam_aurora_touchid.so`. Because Touch ID lockouts persist across reboots (`/var/lib/aurora-sep-touchid-lockout.bin`), logging in with a password at the greetd login screen or a VT after a reboot does **not** re-arm Touch ID even though both stacks run as root and are accepted by `aurora-touchid-rearm 20261128-1`.
    - **Gap 2 — `/etc/pam.d/omarchy-lock-password` lacks `pam_aurora_touchid.so`, and `/usr/bin/omarchy-apply-lock` overwrites it whole:** `omarchy-apply-lock` writes `/etc/pam.d/omarchy-lock-password` via `tee` without `-auth optional pam_aurora_touchid.so`, wiping any manual line on fingerprint setup/removal or upgrades. In addition, `quickshell` (`omarchy-shell`) runs `PamContext { config: "omarchy-lock-password" }` in-process as UID `1000` (unprivileged; even `/run/faillock` is `drwxr-xr-x root:root`), so against Omarchy's root-only `0600` socket `pam_aurora_touchid.so` gets `EACCES` and returns `PAM_IGNORE` silently with zero impact on unlock. End-to-end lock-screen re-arm works immediately on upstream `aurora-silicon/aurora-sep-userspace` (`0666` socket, as in 9.49) and will work on Omarchy's package once lock-screen PAM delegates to a privileged helper (like `polkit-agent-helper@.service`) or `aurora-touchid-rearm` permits same-UID callers behind `pam_faillock`.
- **Linux-PAM control-flag, jump-offset, and security analysis (empirically verified on `libpam 1.7.3`):**
  - `pam_aurora_touchid.c` reads `PAM_USER`, `PAM_AUTHTOK`, `PAM_SERVICE`, and `PAM_RHOST`, does nothing when `PAM_AUTHTOK` is unset (so `pam_fprintd.so` and `greetd` autologin skip without opening the socket), never prompts, and always returns `PAM_IGNORE`. `aurora-touchid-rearm.c` re-verifies the password via `/usr/lib/pam.d/aurora-touchid-rearm` (`pam_unix.so`) before issuing `SEP_BIO_REARM` on `/dev/sep-bio-rearm`.
  - **Why `omarchy-lock-password` places `-auth optional pam_aurora_touchid.so` after `auth required pam_faillock.so authsucc`:**
    - `omarchy-lock-password` mirrors Arch's `system-auth` jump table: `-auth [success=2 default=ignore] pam_systemd_home.so` skips 2 lines to `pam_permit.so`, and `auth [success=1 default=bad] pam_unix.so` skips 1 line (`auth [default=die] pam_faillock.so authfail`) to `pam_permit.so`. Inserting `pam_aurora_touchid.so` directly after `pam_unix.so` shifts both jumps onto `pam_faillock.so authfail [default=die]` and locks out valid passwords.
    - Placing `-auth optional pam_aurora_touchid.so` after `auth required pam_faillock.so authsucc` (last `auth` line) keeps both jumps intact, aborts wrong passwords at `[default=die]` before `pam_aurora_touchid.so` is ever called, never alters stack results (`PAM_IGNORE`), and silently skips missing modules on non-Apple systems (leading `-`).
  - **Why per-service wiring (`sudo`, `polkit-1`, `greetd`, `login`) is strictly safer than editing `/etc/pam.d/system-auth`:**
    1. `sshd` and `remote` include `system-remote-login` -> `system-login` -> `system-auth`; wiring `system-auth` would let remote SSH passwords re-arm physical Touch ID.
    2. `sudo` and `polkit-1` already carry `touchid-pam`'s block after `auth include system-auth`; wiring `system-auth` too would invoke `pam_aurora_touchid.so` twice per auth.
    3. Per-service checks withdraw `pam_aurora_touchid.so` whenever an administrator appends a trailing second factor (e.g. `pam_u2f.so`) after `include`, whereas putting it inside `system-auth` would re-arm Touch ID before a trailing factor runs.
  - **Real `libpam 1.7.3` test harness proof** (`aurora-sep-userspace/touchid-rearm/tests/pam-stack-check` + `pam_aurora_touchid.so` + `aurora-touchid-rearm-test`, all 46 upstream tests + 6 custom stack cases passing):
    - `omarchy-lock-password` stack: right password -> `PAM_SUCCESS`, `rearmed`, `connections=1`; wrong password -> `PAM_AUTH_ERR`, `locked`, `connections=0`; missing `.so` with leading `-` -> right `PAM_SUCCESS`, wrong `PAM_AUTH_ERR`; misplaced between `pam_unix [success=1]` and `authfail [default=die]` -> right password fails auth!
    - `omarchy-login` -> `greetd` -> `system-local-login` -> `system-login` -> `system-auth` chain: right password -> `PAM_SUCCESS`, `rearmed`, `connections=1`; wrong password -> `PAM_AUTH_ERR`, `locked`, `connections=0` (proving `include` propagates `[default=die]` out of `system-auth`, whereas `substack` leaks wrong passwords to `pam_aurora_touchid` with `connections=1`).
- **Upstream patches, check helper, and verification:**
  1. **Lock-screen `omarchy-apply-lock` wiring (`omacom/omarchy`):** already proposed and closed without merge upstream in [omacom/omarchy#20367](https://github.com/omacom/omarchy/pull/20367) (`Re-arm Apple Touch ID on lock-screen password unlock`, closed 2026-11-27) because `omacom/omarchy-pkgs` intentionally keeps `/run/aurora-touchid-rearm.sock` root-only (`0600`), so unprivileged Quickshell lock-screen PAM cannot reach the helper without a privileged lock PAM helper. No duplicate `omacom/omarchy` patch is carried here.
  2. `patches/omarchy-mac-pkgs-touchid-rearm-pam.patch` against `omacom/omarchy-mac-pkgs` `main` `05b30d24712bd075574d02b4772c684d75b2e461`:
     - Extends `omarchy-mac/lib/touchid-pam` to manage `greetd` and `login` (after their single trailing `auth include system-local-login`) alongside `sudo` and `polkit-1` (`auth include system-auth`), verifies `omarchy-login` and `greetd-greeter` wrappers stay clean before keeping `greetd`'s block, updates `omarchy-mac-touchid-pam.service`, `omarchy-mac/README.md`, and `mac-manual/content/04-security.md`, and adds unit + integration coverage in `omarchy-mac/test/touchid-pam-test.sh` and `test/integration/touchid-pam-test.sh`.
     - Verified on pristine `05b30d24`: `git apply --check`, `.github/scripts/check-scope`, `.github/scripts/check-architecture-gates`, `bash -n`, full `omarchy-mac/test/all`, and `test/integration/touchid-pam-test.sh` all pass with exit `0`.
  3. Added read-only `tools/touchid-rearm-check.sh` and 85 host unit tests in `tools/tests/touchid-rearm-check-test.sh`.
     - Live on the J616c (`2026-12-03`): `bash tools/touchid-rearm-check.sh` exits `1` (4 issues: `pam[greetd]`, `pam[login]`, `pam[omarchy-lock-password]` missing `pam_aurora_touchid.so`, and `apply_lock_durability` non-durable; confirms `module: PASS`, `pam[sudo]: PASS`, `pam[polkit-1]: PASS`, `socket: INFO (mode=600 owner_uid=0 scope=root-only touchid_on=present)`, and emits `lock_socket_note`).
- **Host remediation & undo for Allan (OMS-57 — not run here):**
  - Read-only pre-check, backups, and wiring `/etc/pam.d/{greetd,login}` with `touchid-pam`'s exact managed block (adopted automatically once `omarchy-mac` ships `patches/omarchy-mac-pkgs-touchid-rearm-pam.patch`, and effective immediately for graphical `greetd`/`omarchy-login` and VT `login` password re-arm on `aurora-touchid-rearm 20261128-1`) plus optionally adding `-auth optional pam_aurora_touchid.so` to `/etc/pam.d/omarchy-lock-password`:
    ```bash
    # Read-only pre-check
    bash tools/touchid-rearm-check.sh || true
    cat /etc/pam.d/greetd
    cat /etc/pam.d/login
    cat /etc/pam.d/omarchy-lock-password

    # Backups
    sudo cp -a /etc/pam.d/greetd /etc/pam.d/greetd.oms40-bak
    sudo cp -a /etc/pam.d/login /etc/pam.d/login.oms40-bak
    sudo cp -a /etc/pam.d/omarchy-lock-password /etc/pam.d/omarchy-lock-password.oms40-bak

    # 1. Wire greetd and login straight after 'auth include system-local-login'
    #    using omarchy-mac's exact managed marker/module lines
    for svc in greetd login; do
      awk '
        { print }
        tolower($0) ~ /^[[:space:]]*auth[[:space:]]+include[[:space:]]+system-local-login[[:space:]]*$/ {
          print "# omarchy-mac: a password here re-arms Touch ID; turning Touch ID off removes this"
          print "-auth      optional                    pam_aurora_touchid.so"
        }
      ' "/etc/pam.d/$svc.oms40-bak" | sudo tee "/etc/pam.d/.$svc.oms40-new" >/dev/null
      sudo chown --reference="/etc/pam.d/$svc" "/etc/pam.d/.$svc.oms40-new"
      sudo chmod --reference="/etc/pam.d/$svc" "/etc/pam.d/.$svc.oms40-new"
      sudo mv -fT "/etc/pam.d/.$svc.oms40-new" "/etc/pam.d/$svc"
    done

    # 2. Wire omarchy-lock-password straight after 'auth required pam_faillock.so authsucc'
    awk '
      { print }
      tolower($0) ~ /^[[:space:]]*auth[[:space:]]+required[[:space:]]+pam_faillock\.so[[:space:]]+authsucc[[:space:]]*$/ {
        print "-auth      optional                    pam_aurora_touchid.so"
      }
    ' /etc/pam.d/omarchy-lock-password.oms40-bak | sudo tee /etc/pam.d/.omarchy-lock-password.oms40-new >/dev/null
    sudo chown --reference=/etc/pam.d/omarchy-lock-password /etc/pam.d/.omarchy-lock-password.oms40-new
    sudo chmod --reference=/etc/pam.d/omarchy-lock-password /etc/pam.d/.omarchy-lock-password.oms40-new
    sudo mv -fT /etc/pam.d/.omarchy-lock-password.oms40-new /etc/pam.d/omarchy-lock-password

    # 3. Verify PAM stacks (apply_lock_durability remains FAIL unless omarchy-apply-lock also emits it)
    bash tools/touchid-rearm-check.sh --require-login-stacks || true
    ```
  - Note: keep a root or `sudo` session open in a terminal while verifying PAM edits, and test `greetd` / VT `login` password re-arm after a 5-miss Touch ID lockout (`journalctl -t aurora-touchid-rearm`).
  - **Undo:**
    ```bash
    sudo mv -f /etc/pam.d/greetd.oms40-bak /etc/pam.d/greetd
    sudo mv -f /etc/pam.d/login.oms40-bak /etc/pam.d/login
    sudo mv -f /etc/pam.d/omarchy-lock-password.oms40-bak /etc/pam.d/omarchy-lock-password
    ```

### 9.113 Automatic keyboard backlight from the ambient light sensor (`aop-sensors-als` + `apple::kbd_backlight`) (2026-12-03)

Task: **OMS-66** (Clocktopus Goal G-20).

- **Live read-only J616c hardware and baseline state (`linux-aurora 7.3.0.aurora1-2.3`, `omarchy-dev 4.6.0.r8775.g35a994f-1`, `omarchy-settings-dev 4.6.0.r8775.g35a994f-1`, `omarchy-mac 0.2.12-1`, `omarchy-m-test 0.2.0`):**
  - **Ambient light sensor (`iio:device0`):**
    - `/sys/bus/iio/devices/iio:device0 -> /sys/devices/platform/510c10000.aop/als.6.auto/iio:device0`
    - `name = aop-sensors-als`, `of_node/compatible = apple,t6041-aop-als,apple,aop-als`
    - `in_illuminance_input` reads floating-point lux live (`1.271549`–`1.330559` lux in a dark room; `34.1` lux in the `lab-before-system.json` capture), and `in_colortemp_input` reads colour temperature (`1015.687988`–`1340.407348` K; `5222.8` K in `lab-before-system.json`).
    - Adjacent AOP IIO siblings share the bus: `iio:device1` (`aop-sensors-als-temp`, matches `*als*` by name but exposes no `in_illuminance_*` channel), `iio:device2` (`aop-sensors-accel`), `iio:device3` (`aop-sensors-devmotion6`), `iio:device4` (`aop-sensors-las`), and `iio:device5` (`aop-sensors-gyro`).
  - **Keyboard backlight LED (`apple::kbd_backlight`):**
    - `/sys/class/leds/apple::kbd_backlight -> /sys/devices/platform/led-controller/leds/apple::kbd_backlight`
    - Device tree `/proc/device-tree/led-controller/compatible = pwm-leds`, `led-0/label = apple::kbd_backlight`, `led-0/function = kbd_backlight`.
    - `brightness = 0`, `max_brightness = 255`, `trigger = [none] ...`.
    - Tagged `:seat:systemd:` by `/usr/lib/udev/rules.d/71-seat.rules` (`SUBSYSTEM=="leds", TAG+="seat"`) and `/usr/lib/udev/rules.d/99-systemd.rules` (`systemd-backlight@leds:apple::kbd_backlight.service` active/exited); `brightnessctl --machine-readable -d apple::kbd_backlight info` reads `apple::kbd_backlight,leds,0,0%,255` as a normal user (and `brightnessctl set` writes through `systemd-logind`'s seat `SetBrightness` D-Bus method without `sudo`).
    - Early-boot passphrase lighting already works: `omarchy-mac-boot`'s `/usr/lib/udev/rules.d/90-omarchy-mac-kbd-backlight.rules` uses `KERNEL=="*kbd_backlight"`.
  - **Baseline `lab-before-system.json` symptoms (and why no loop runs):**
    - `input.ambient-light`: `pass` (`ok - the ambient light sensor reads lux`).
    - `input.auto-keyboard-light`: `skip` (`apple-display-check reported nothing for 'the ALS keyboard loop runs'`).
    - `input.keyboard-light-follows-room`: `skip` (`skipped: no keyboard light (brightnessctl lists no kbd_backlight)`).
    - Neither `omarchy-brightness-keyboard-auto` nor `omarchy-brightness-keyboard-auto.service` is installed (`LoadState=not-found`), and `iio-sensor-proxy` is not installed (`inactive`).
- **Root cause verified across upstream repositories (both Case B and Case A):**
  1. **Primary gap — `omacom/omarchy` (`quattro`, `874548a3`, Case B — generic feature Q4 not yet ported from `omacom/omarchy-mac` `quattro-upstream`):**
     - `omacom/omarchy-mac` (`quattro-upstream`) already built and tested the generic IIO-ALS -> `*kbd_backlight*` user loop (`bin/omarchy-brightness-keyboard-auto` + `default/systemd/user/omarchy-brightness-keyboard-auto.service` + manual-level handoff in `bin/omarchy-brightness-keyboard` + first-run enablement + migration + manual section), tracked as generic item **Q4** in `omacom/omarchy-mac/docs/apple-silicon-gap-audit.md`.
     - Per `omacom/omarchy-mac-pkgs/CONTRIBUTING.md` (checked alongside `.github/scripts/check-scope` and `.github/scripts/check-architecture-gates`), desktop/shared hardware helpers that work on any Linux laptop belong in `omacom/omarchy`, not `omarchy-mac-pkgs` (whose `mac-manual/content/06-keyboard.md` and `12-hardware.md` already describe the ambient-light keyboard loop).
     - `omacom/omarchy-pkgs`'s `pkgbuilds/omarchy-settings/PKGBUILD` and `pkgbuilds/omarchy-settings-dev/PKGBUILD` **already carry** the conditional packaging hook (`if [[ -f default/systemd/user/omarchy-brightness-keyboard-auto.service ]]; then install -Dm644 ... "$pkgdir/usr/lib/systemd/user/omarchy-brightness-keyboard-auto.service"; fi`), and `omarchy` / `omarchy-dev` installs all `bin/*` commands automatically.
     - Porting onto current `quattro` also uncovered a subtle interaction bug with `quattro`'s newer flocked `$saved` lock-blank file in `bin/omarchy-brightness-keyboard` (`omarchy-brightness-keyboard-$device`): if a lock blank wrote `$saved` (e.g. `226`) and the user later adjusted the keys manually to `0` without an intervening `restore`, the stale `$saved` stayed on disk so the next lock `off` preserved `226` instead of `0` and `restore` overwrote the user's deliberate `0`. Clearing stale `$saved` on `up`/`down`/`cycle` (under `$saved.lock`) and when auto writes a new level while unlocked fixes this while preserving `quattro`'s repeated-`off` lock-blank protection.
  2. **Secondary gap — `omacom/omarchy-maclab` (`main`, `d868832`, Case A — hardcoded bare `kbd_backlight` LED name):**
     - M1/M2 device trees label the keyboard LED `kbd_backlight`, while M3 Pro/Max name it `white:kbd_backlight` and M4 Max J616c labels it `apple::kbd_backlight`.
     - `cli/omarchy_m_test/display.py` hardcodes `KEYBOARD = "kbd_backlight"` (`if KEYBOARD not in known:`), causing `input.keyboard-light-follows-room` to skip on every M3 Pro/Max and M4 Mac even once the loop is running.
     - Vendored `vendor/omarchy-mac/apple-display-check.sh` line 88 checks `if [[ ! -e /sys/class/leds/kbd_backlight ]]`, mistaking J616c (`apple::kbd_backlight`) and M3 Pro/Max (`white:kbd_backlight`) for a MacBook Neo with no keyboard backlight and skipping both `ALS and keyboard LED are available` and `the ALS keyboard loop runs`. As a result, `input.auto-keyboard-light` returns `skip` instead of reporting the missing tool today or passing once the service runs.
- **Patch, diagnostics, and verification:**
  1. **ALS keyboard backlight service in `omacom/omarchy`:** already handled upstream by open PRs [omacom/omarchy#14557](https://github.com/omacom/omarchy/pull/14557) (`Automatic keyboard lighting from the ambient light sensor`) and [omacom/omarchy#13148](https://github.com/omacom/omarchy/pull/13148) (`Turn the keyboard backlight on in the dark using the ambient light sensor`), so no duplicate `omacom/omarchy` patch is carried here.
  2. `patches/omarchy-m-test-kbd-backlight-name.patch` against `omacom/omarchy-maclab` `main` `d868832dff392154180678f827ac497d38e3ad7f`:
     - Updates `cli/omarchy_m_test/display.py` with `keyboard_light_device()` (preferring exact `kbd_backlight` `leds`, else sorted `*kbd_backlight*` `leds`) and extends `_keyboard_auto()` in `cli/omarchy_m_test/scripts.py` without touching vendored `vendor/omarchy-mac/apple-display-check.sh`.
     - Adds 5 regression tests across `cli/tests/test_audio_display.py` and `cli/tests/test_core_checks.py`.
     - Verified on pristine `d868832`: applies cleanly standalone, passes all `cli` unit tests, and on the live J616c (read-only) resolves `Light(name='apple::kbd_backlight', kind='leds', value=0, top=255)` and reports `input.auto-keyboard-light` as `fail` with `omarchy-brightness-keyboard-auto isn't installed` instead of skipping.
  3. Added read-only `tools/als-kbd-backlight-check.sh` and 54 host unit tests in `tools/tests/als-kbd-backlight-check-test.sh`.
     - Live on the J616c (`2026-12-03`): `bash tools/als-kbd-backlight-check.sh` exits `1` (`als: PASS` on `aop-sensors-als` `1.330559` lux -> `expected_kbd_pct=100%`, `kbd_led: PASS` on `apple::kbd_backlight` `0/255` `naming=prefixed`, `auto_bin: FAIL`, `auto_service: FAIL`, `manual_handoff: INFO`, `iio_sensor_proxy: INFO`); `bash tools/als-kbd-backlight-check.sh --hardware-only` exits `0`.
- **Host verification once `omacom/omarchy#14557` lands:**
  - Run `bash tools/als-kbd-backlight-check.sh --require-manual-handoff` and confirm `result: PASS (0 issues)`, `omarchy-brightness-keyboard-auto.service` `active (running)`, covering the notch lights `apple::kbd_backlight`, and shining light dims it to `0/255`.

### 9.114 Hardware H.264 encode benchmark omits `-pix_fmt nv12` in `omarchy-m-test` (2026-12-03)

Task: **OMS-63** (Clocktopus Goal G-20).

- **Baseline failure on J616c (`linux-aurora 7.3.0.aurora1-2.3`, `ffmpeg 2:9.1-2`, `omarchy-m-test 0.2.0`):**
  - In `lab-before-system.json` (`lab test --unattended --dry-run`), `benchmark.h264-encode` failed despite `apple-ave` probing cleanly:
    - `status`: `fail`, `classification.outcome`: `not-in-asahi` (`feature: video-encoder`).
    - `evidence`: `["encoder device: apple-ave", "hardware encode failed (Conversion failed!)"]`.
  - Reproducing `omarchy_m_test/engines.py`'s exact `ENCODE_ARGV` (`ffmpeg -nostdin -hide_banner -benchmark -f lavfi -i testsrc2=size=1920x1080:rate=30 -t 5 -c:v h264_v4l2m2m -f null -`) live on `/dev/video12` fails immediately with exit `234` (`(-EINVAL) & 0xff`):
    - `testsrc2` produces `yuv420p` frames (`Stream #0:0: Video: wrapped_avframe, yuv420p, 1920x1080`).
    - FFmpeg's `h264_v4l2m2m` opens `/dev/video12` (`driver 'apple-ave' on card 'Apple AVE video encoder' in mplane mode`), requests `output=NV12/yuv420p capture=H264/none`, logs `Encoder requires nv12 pixel format.`, and aborts with `Invalid argument` -> `Conversion failed!` (exit `234`). Because `engines.py`'s `_last_line(done.stderr)` captures only the final stderr line, the report showed only `Conversion failed!`.
- **Kernel driver pixel-format audit (`drivers/media/platform/apple/ave/ave-v4l2.c` and live `/dev/video12`):**
  - Live sysfs and `v4l2-ctl -d /dev/video12`:
    - `/sys/class/video4linux/video12/name = apple-ave`, `/sys/devices/platform/283100000.video-codec`, `DRIVER=apple-ave`, `OF_FULLNAME=/video-codec@283100000`, `OF_COMPATIBLE_0=apple,t6041-ave`.
    - `VIDIOC_ENUM_FMT` OUTPUT_MPLANE: `NV12` (`Y/UV 4:2:0`), `P010` (`10-bit Y/UV 4:2:0`).
    - `VIDIOC_ENUM_FMT` CAPTURE_MPLANE: `H264`, `HEVC`.
  - In `drivers/media/platform/apple/ave/ave-v4l2.c`:
    - `ave_coded_fmts[] = { V4L2_PIX_FMT_H264, V4L2_PIX_FMT_HEVC }`, `ave_raw_fmts[] = { V4L2_PIX_FMT_NV12, V4L2_PIX_FMT_P010 }`.
    - `ave_raw_fmt_ok()` (lines 95–101) accepts `V4L2_PIX_FMT_NV12` for both H.264 and HEVC, and `V4L2_PIX_FMT_P010` only for HEVC Main 10 when `ave_main10_supported(ave)` holds (H.264 has no 10-bit profile in `apple-ave`). Neither `V4L2_PIX_FMT_YUV420` (`yuv420p`) nor 2-buffer `V4L2_PIX_FMT_NV12M` is accepted (`ave_fill_raw()` uses `num_planes = 1` contiguous Y + interleaved CbCr with 64-byte stride alignment).
    - When a client requests an unsupported raw format on `VIDIOC_TRY_FMT` / `VIDIOC_S_FMT`, `ave_fill_raw()` (lines 127–128) coerces `f->pixelformat = V4L2_PIX_FMT_NV12`. Because FFmpeg's generic `v4l2_m2m_enc` wrapper does not restrict its static pixel-format list to `nv12`, FFmpeg passes `testsrc2`'s `yuv420p` directly to `v4l2_m2m_enc` without auto-inserting `format=nv12`, then rejects the driver's `NV12` response at encoder open.
    - `ave-mctf-v4l2.c` (`ave_mctf_formats[]`) likewise accepts only `V4L2_PIX_FMT_NV12` and `V4L2_PIX_FMT_APPLE_L8V0`.
    - Live check of `hevc_v4l2m2m` on `/dev/video12` confirmed the identical failure without `-pix_fmt nv12` (exit `234`, `Encoder requires nv12 pixel format.`) and clean pass with `-pix_fmt nv12` (`150` frames in `0.754 s`, `~199 fps`).
- **Audit of `omacom/omarchy-maclab` (`main` `d868832dff392154180678f827ac497d38e3ad7f`, v0.2.3, moved from `maralcbr/omarchy-m-testing`):**
  - Installed `~/.local/share/omarchy-m-test/omarchy_m_test/engines.py` (`0.2.0`) is byte-identical to upstream `cli/omarchy_m_test/engines.py` (`d868832`).
  - Checked every `ffmpeg` invocation across `omacom/omarchy-maclab`:
    - `cli/omarchy_m_test/engines.py` (`ENCODE_ARGV`, `benchmark.h264-encode`) is the **only** `v4l2m2m` / hardware video encoder command in the repository. No `hevc_v4l2m2m` or AV1 hardware encode check exists yet.
    - `cli/omarchy_m_test/benchmarks.py` (`clip_argv`, `benchmark.{h264,hevc}-decode`) software-encodes input clips with `libx264`/`libx265` and explicit `-pix_fmt yuv420p` for VA-API decode.
    - `cli/omarchy_m_test/video.py` / `testcard/video-card.sh` (`video.{h264,hevc}-on-screen`) software-encodes colour bars (`format=yuv420p`) for `mpv` VA-API decode (both pass on J616c).
    - `cli/omarchy_m_test/camera.py` (`camera.frames`) reads `nv12` frames from `/dev/video0` (`apple-isp`) to `-f null -` (passes on J616c).
  - All recorded corpus/golden fixtures (`cli/tests/corpus/*`, `cli/tests/recordings/*`) have `engines` with `"observed": false` (predating this check), so changing `ENCODE_ARGV` breaks zero recordings. `SUITE = 1` stays unchanged: it is shared with `benchmark.ane`, and `hwread.py` (`_ENCODER = re.compile(r"apple-ave|\bave\b")`) only invokes `benchmark.h264-encode` on `apple-ave`, where it could not produce a passing score prior to this fix.
- **Deliverables & verification:**
  1. `patches/omarchy-m-test-h264-encode-nv12.patch` against `omacom/omarchy-maclab` `main` `d868832dff392154180678f827ac497d38e3ad7f` (upstream PR target: **`omacom/omarchy-maclab` `main`**):
     - Adds `"-pix_fmt", "nv12"` to `ENCODE_ARGV` in `cli/omarchy_m_test/engines.py` (right after `"-c:v", "h264_v4l2m2m"`, matching `benchmarks.py:156`'s option order) with a 1-line comment explaining `apple-ave`'s NV12 requirement.
     - Adds 3 regression tests in `cli/tests/test_engines.py` (`EncodeTest`): asserting `-pix_fmt nv12` appears after `-i` alongside `-c:v h264_v4l2m2m`, validating a realistic `apple-ave` run against the report score schema, and checking exit `234` pixel-format rejection.
     - Verified on pristine `d868832`: applies cleanly standalone, stacks cleanly in both orders with `patches/omarchy-m-test-display-notch-strip.patch` (OMS-62) and `patches/omarchy-m-test-kbd-backlight-name.patch` (OMS-66), and its `engines.py` hunk applies cleanly to installed `omarchy-m-test 0.2.0`.
     - Passes `cli/scripts/check_boundary.py` (`host boundary ok (56 files)`), `42/42` `tests.test_engines`, `976/976` full `cli` unit tests standalone (`5` skipped), and `987/987` full `cli` unit tests with all three patches stacked (`5` skipped).
  2. Live J616c end-to-end verification (read-only on host; temp bitstream written only under `/tmp` and deleted immediately):
     - Patched `engines.run(ctx)` via `RealHost` on J616c: `benchmark.h264-encode` returned `status: "pass"`, `classification.outcome: "works"`, `evidence: ["encoder device: apple-ave", "150 frames of 1080p H.264 in 0.70 s: 213 fps"]`, `score: {"value": 213, "unit": "fps", "tool": "ffmpeg h264_v4l2m2m", "suite": 1}`.
     - Bitstream verification (`ffmpeg -c:v h264_v4l2m2m -pix_fmt nv12 -f h264` + `ffprobe` + `ffmpeg -v error` decode): `codec_name=h264`, `profile=Main`, `1920x1080`, `nb_read_frames=150` (`675 KiB`), `0` decode errors.
  3. Added read-only `tools/ave-encode-check.sh` and 48 host unit tests in `tools/tests/ave-encode-check-test.sh`:
     - Checks `apple-ave` V4L2 device presence and `v4l2-ctl` output/capture formats (`NV12,P010` / `H264,HEVC`), `ffmpeg -h encoder=h264_v4l2m2m`, live `nv12` encode (with optional `--verify-bitstream` `ffprobe` + decode check and `--no-live-encode` dry mode), and `omarchy_m_test/engines.py` `ENCODE_ARGV` for `-pix_fmt nv12`.
     - Live on J616c (`2026-12-03`): default `bash tools/ave-encode-check.sh` exits `1` (`ave_device: PASS`, `ffmpeg_encoder: PASS`, `nv12_encode: PASS` `30/30` frames `178 fps`, `engines_py: FAIL` on unpatched `~/.local/share/omarchy-m-test/omarchy_m_test/engines.py`); `--hardware-only --verify-bitstream` exits `0` (`h264:Main:1920x1080:30frames:0err`); against the patched `engines.py` with `--verify-bitstream --require-engines-fix --seconds 5` exits `0` (`150/150` frames, `0.710 s`, `211 fps`, `h264:Main:1920x1080:150frames:0err`).
- **Host trial & undo for Allan (OMS-57 — not run here):**
  - After `omacom/omarchy-maclab` merges the PR and cuts a release, upgrade `omarchy-m-test` normally; to try locally beforehand without `sudo`:
    ```bash
    # Read-only pre-check
    bash tools/ave-encode-check.sh || true

    # Backup installed engines.py and apply only the engines.py hunk
    cp -a ~/.local/share/omarchy-m-test/omarchy_m_test/engines.py \
      ~/.local/share/omarchy-m-test/omarchy_m_test/engines.py.oms63-bak
    python3 -c '
    import os
    p = os.path.expanduser("~/.local/share/omarchy-m-test/omarchy_m_test/engines.py")
    s = open(p).read()
    old = "\"-c:v\", \"h264_v4l2m2m\", \"-f\", \"null\", \"-\"]"
    new = "\"-c:v\", \"h264_v4l2m2m\", \"-pix_fmt\", \"nv12\", \"-f\", \"null\", \"-\"]"
    assert old in s
    open(p, "w").write(s.replace(old, new, 1))
    '

    # Verify with ave-encode-check.sh and omarchy-m-test
    bash tools/ave-encode-check.sh --verify-bitstream --require-engines-fix --seconds 5
    ```
  - Expected output: `bash tools/ave-encode-check.sh --verify-bitstream --require-engines-fix --seconds 5` exits `0` (`result: PASS (0 issues)`), and `benchmark.h264-encode` passes in `omarchy-m-test` / `lab test --unattended --dry-run` (~200+ fps on `apple-ave`).
  - **Undo:**
    ```bash
    mv -f ~/.local/share/omarchy-m-test/omarchy_m_test/engines.py.oms63-bak \
      ~/.local/share/omarchy-m-test/omarchy_m_test/engines.py
    ```

### 9.115 OMS-64: `lab test --gpu-benchmark` opaque exit 4 on battery (and AC), fail-fast AC preflight, and desktop Mac detection (2026-12-03)

- **Symptom:** During the earlier audit while running on battery (`ac: "offline"`), `lab test --gpu-benchmark` exited `4` with the opaque error `"Benchmark result failed its privacy/schema boundary; nothing was signed, written or uploaded."` instead of refusing cleanly before running workloads with a clear "plug in AC power" message.
- **Root cause (`omacom/omarchy-maclab` `main` `d868832dff392154180678f827ac497d38e3ad7f`, v0.2.3, matching both unpacked `~/.local/share/lab/engine/*/omarchy-m-test/omarchy_m_test` (`0.2.3`) and standalone `~/.local/share/omarchy-m-test/omarchy_m_test` (`0.2.0`)):**
  1. **Stale bundled GPU benchmark schema (`cli/omarchy_m_test/gpu_native/report.schema.json` vs `schema/gpu-benchmark-v1.schema.json`) — exact trigger of exit `4`:**
     - `schema/gpu-benchmark-v1.schema.json` explicitly allows `"ac": {"enum": ["online", "offline", "unknown"]}` and `"status": {"enum": ["pass", "fail", "unsupported", "guard-inconclusive"]}` — `ac == "offline"` itself did **not** violate the schema.
     - Instead, `lab test` launches the embedded Python engine with `LAB_TEST=1` (`internal/labtest/labtest.go`), so `omarchy_m_test/__init__.py` sets `TOOL_NAME = "lab"` and `gpu_benchmark.execute()` writes `"tool": {"name": "lab", ...}`.
     - When `lab test` was introduced, `schema/gpu-benchmark-v1.schema.json:27` was updated to `"enum": ["omarchy-m-test", "lab"]`, **but `cli/omarchy_m_test/gpu_native/report.schema.json:27` (the copy read at runtime by `bundled.gpu_document_schema()`) was left at `"const": "omarchy-m-test"`**.
     - Reproducing against `RealHost` on the J616c confirmed: with `TOOL_NAME = "omarchy-m-test"`, `gpu_schema.errors()` returned `[]` on an offline `guard-inconclusive` document; with `TOOL_NAME = "lab"`, `gpu_schema.errors()` returned `["$.tool.name: must be 'omarchy-m-test'"]` against `report.schema.json` (and `[]` against `schema/gpu-benchmark-v1.schema.json`).
     - Because `gpu_benchmark.cli()` only checks `gpu_schema.errors()` *after* `execute()` returns, this drift broke **every** `lab test --gpu-benchmark` invocation: on battery it masked `ac-not-confirmed` behind exit `4` `"privacy/schema boundary"`, on AC it would run all 65 Vulkan benchmark invocations for minutes and then discard the entire result with exit `4`, and in `lab test --gpu-compare` it rejected any saved document whose `tool.name` was `"lab"`. CI missed it because `test_lab_test.py` tested only normal `--dry-run` reports and no test compared `report.schema.json` with `schema/gpu-benchmark-v1.schema.json`.
  2. **Missing fail-fast AC preflight and opaque error output (`cli/omarchy_m_test/gpu_benchmark.py`):**
     - `gpu_benchmark.cli()` did not check `snapshot(host)` before entering `execute()`, so even with a fixed schema on battery it ran `stack()` (`pacman -Q`, `/proc/config.gz`), spawned `gpu-benchmark compute` (`launcher.py` `guard()` -> `ac-not-confirmed`), wrote an empty `guard-inconclusive` JSON file, and printed only `<workload>: guard-inconclusive` without `case['reason']` or any mention of AC power.
     - On schema validation failure, lines 260–264 discarded `gpu_schema.errors()` completely instead of printing the schema error paths (which in `gpu_schema.py` contain only JSON paths and rule text, never raw field values).
  3. **Desktop Mac AC misclassification (`cli/omarchy_m_test/gpu_native/launcher.py`):**
     - `launcher.py:snapshot()` only globbed `/sys/class/power_supply/*/online`, returning `"unknown"` on a desktop Mac (`Mac mini`, `Mac Studio`, `iMac`, `Mac Pro`) with no `online` files or `"offline"` when idle `tps6598x-source-psy-*` USB-C controllers reported `online=0`.
     - Because `launcher.py:guard()` (pinned by `LauncherGuards.test_own_memory_and_thermal_guards_fail_closed`) and `gpu_benchmark.py:cooled()` both fail closed unless `h['ac'] == 'online'`, desktop Macs would be refused with `ac-not-confirmed`.
- **Deliverables & verification:**
  1. `patches/omarchy-m-test-gpu-benchmark-ac.patch` against `omacom/omarchy-maclab` `main` `d868832dff392154180678f827ac497d38e3ad7f` (upstream PR target: **`omacom/omarchy-maclab` `main`**; leaves the C/GLSL helper sources hashed in `gpu-benchmark-build.json` untouched):
     - Syncs `cli/omarchy_m_test/gpu_native/report.schema.json` (`"enum": ["omarchy-m-test", "lab"]`, byte-identical to `schema/gpu-benchmark-v1.schema.json`).
     - Adds `read_ac()` in `cli/omarchy_m_test/gpu_native/launcher.py`: ignores `scope=Device` peripheral batteries (e.g. `hidpp_battery_0`), treats `type=Mains` (`macsmc-ac`) as authoritative over idle/peripheral USB-C ports, accepts external `online=1` on USB-PD-only systems, confirms wall-powered desktop Macs (`Apple Mac mini`, `Apple Mac Studio`, `Apple iMac`, `Apple Mac Pro`) without a system battery (`present != 0`) as `ac="online"`, and fails closed (`offline`/`unknown`) on laptops (including early bring-up MacBooks lacking a battery driver) and desktop UPS systems.
     - Updates `cli/omarchy_m_test/gpu_benchmark.py`: after argument checks and risk confirmation (keeping `mac.calls == []` on decline), runs `identify(host)` and `snapshot(host)`; refuses `ac == "offline"` (`"GPU benchmarks require AC power, but this Mac is on battery. Plug in AC power and run again. Nothing ran."`) and `ac == "unknown"` with exit `2` before running any workload, `pacman` query, or file write (both normally and under `--dry-run`); passes `machine` and `start` to `execute()` to avoid duplicate host calls; prints up to 5 concrete `gpu_schema.errors()` paths if validation ever fails; and appends `(<reason>)` to non-passing case lines.
     - Adds 9 regression tests in `cli/tests/test_gpu_benchmark.py` covering schema parity, `LAB_TEST=1` AC run + `--gpu-compare` + battery refusal, `--dry-run` on battery and AC, `unknown` AC preflight, mid-run stop reason output, concrete schema-path errors, and laptop/desktop `read_ac()` cases.
     - Verified on pristine `d868832`: `git apply --check` standalone, stacked in forward (`62 -> 66 -> 63 -> 64`) and reverse (`64 -> 63 -> 66 -> 62`) order with OMS-62, OMS-66, and OMS-63 patches, and runtime hunks against temp copies of installed `omarchy-m-test 0.2.0` and unpacked `lab test 0.2.3`.
     - Passes `cli/scripts/check_boundary.py` (`host boundary ok (56 files)`), `29/29` `tests.test_gpu_benchmark` (`33/33` with `tests.test_lab_test`), `982/982` full `cli` unit tests standalone (`5` skipped), and `996/996` full `cli` unit tests stacked with all four `omarchy-m-test` patches (`5` skipped).
  2. Live J616c read-only verification (`2026-12-03`):
     - Patched `launcher.py snapshot` on J616c (`/sys/class/power_supply`: `macsmc-ac` `Mains` `online=1`, `macsmc-battery` `Battery` `scope=System` `present=1`, `tps6598x-source-psy-1-08` `USB` `online=1`, three other `tps6598x` `USB` `online=0`) returned `"ac": "online"`.
     - Patched `app.main(['--gpu-benchmark', '--accept-gpu-risk'], host)` under `LAB_TEST=1` (`TOOL_NAME="lab"`) with simulated `ac="offline"` on `RealHost` exited `2`, ran only `('gpu-benchmark', ['snapshot'])`, wrote no file, and printed `"GPU benchmarks require AC power, but this Mac is on battery. Plug in AC power and run again. Nothing ran."`.
  3. Added read-only `tools/gpu-bench-ac-check.sh` and 53 host unit tests in `tools/tests/gpu-bench-ac-check-test.sh`:
     - Checks AC power readiness (`/sys/class/power_supply/*/{type,scope,present,online}` + `/proc/device-tree/model`, never reading serials, manufacturers, or model names) and inspects installed `lab test` / `omarchy-m-test` copies for the synced `report.schema.json`, pre-benchmark AC preflight in `gpu_benchmark.py`, and desktop-safe `read_ac()` in `launcher.py`.
     - Live on J616c (`2026-12-03`): default exits `1` (`ac_power: PASS (ac=online form_factor=laptop mains=1/1 ext_online=2/5 system_battery=yes)`, flagging all 3 missing fixes in both unpacked `lab test 0.2.3` and standalone `omarchy-m-test 0.2.0`, `6 issues`); `--power-only` exits `0`; `--pkg-dir <patched-tree> --require-cli-fix` exits `0`.
- **Host trial & undo for Allan (OMS-57 — not run here):**
  - The durable fix reaches `lab test` when `omacom/omarchy-maclab` merges the PR and cuts a new `lab` release (whose embedded `engine.tar.gz` unpacks into a fresh `~/.local/share/lab/engine/<hash>/`). Until then, to verify standalone `omarchy-m-test` locally without `sudo`:
    ```bash
    # Read-only pre-check
    bash tools/gpu-bench-ac-check.sh || true

    # Back up the three files in standalone omarchy-m-test
    base=~/.local/share/omarchy-m-test/omarchy_m_test
    cp -a "$base/gpu_benchmark.py" "$base/gpu_benchmark.py.oms64-bak"
    cp -a "$base/gpu_native/launcher.py" "$base/gpu_native/launcher.py.oms64-bak"
    cp -a "$base/gpu_native/report.schema.json" "$base/gpu_native/report.schema.json.oms64-bak"

    # Apply only the runtime hunks from patches/omarchy-m-test-gpu-benchmark-ac.patch
    git -C ~/.local/share/omarchy-m-test apply -p2 \
      --include='omarchy_m_test/*' \
      /home/clempe/Projects/omarchy-m4/patches/omarchy-m-test-gpu-benchmark-ac.patch

    # Verify with gpu-bench-ac-check.sh
    bash tools/gpu-bench-ac-check.sh --pkg-dir "$base" --require-cli-fix
    ```
  - Expected output: `bash tools/gpu-bench-ac-check.sh --pkg-dir ~/.local/share/omarchy-m-test/omarchy_m_test --require-cli-fix` exits `0` (`result: PASS (0 issues)`), running `omarchy-m-test --gpu-benchmark --accept-gpu-risk` on battery exits `2` immediately with `"GPU benchmarks require AC power, but this Mac is on battery. Plug in AC power and run again. Nothing ran."`, and running on AC validates and writes `omarchy-m-test-gpu-benchmark.json` (and likewise for `lab test --gpu-benchmark` once updated).
  - **Undo:**
    ```bash
    base=~/.local/share/omarchy-m-test/omarchy_m_test
    mv -f "$base/gpu_benchmark.py.oms64-bak" "$base/gpu_benchmark.py"
    mv -f "$base/gpu_native/launcher.py.oms64-bak" "$base/gpu_native/launcher.py"
    mv -f "$base/gpu_native/report.schema.json.oms64-bak" "$base/gpu_native/report.schema.json"

### 9.117 OMS-71: MLX Vulkan audit on 32-core J616c — `lab test` `gpu.mlx` venv detection, `gpu_cores: 40` vs 32, FP16 GEMM hardware rate, and GPU memory cap (2026-12-03)

- **Context & baseline (`lab-before-system.json` & `custom-gpu-before.json`, installed `omarchy-mlx 0.7.40-4` / `mlx 0.32.4.dev202611101859+7ec53476`, `omarchy-mlx-vulkan 0.7.40-4`, `vulkan-aurora` / `mesa-aurora 1:26.3.0_devel.20261201.234660.a47a8a6766b-1`, `linux-aurora 7.3.0.aurora1-2.3`):**
  1. `lab test`'s `gpu.mlx` skipped because `omarchy-mlx` installs `mlx` inside `/usr/lib/omarchy-mlx/venv/bin/python`, not system `python3`.
  2. `mx.device_info()` reported `gpu_cores: 40` on this binned 32-core M4 Max (`Mac16,5`, `apple,j616c`, `G16C B1`).
  3. 4096×4096 MLX Vulkan GEMM measured `10.181` TFLOPS FP32 vs `10.861` TFLOPS FP16 (previously flagged as ~42% efficiency against an assumed 25.86 TFLOPS 2× FP16 ceiling).
  4. `mx.device_info()` reported `total_memory = memory_size = max_recommended_working_set_size = 19814940672` bytes (`18,897 MiB`, `18.454 GiB`) while `/sys/class/drm/card1/device/gpu_mem_limit_pct` is `50` and `MemTotal` is `36,128,016 KiB` (`35,281 MiB`, `34.454 GiB`).
  - **Bonus finding (ICD override on M4 Max):** `omarchy-mlx 0.7.40-4` hard-depends on `omarchy-mlx-vulkan=0.7.40-4` (`mesa-git-sha: 439dc032d7`, M1/M2 Honeykrisp fork). Running `env -u VK_DRIVER_FILES /usr/bin/mlx-omarchy-info` fails on the J616c with `[omarchy] no Vulkan physical devices found`; MLX runs here because `~/.config/environment.d/omarchy-mlx-vulkan.conf` sets `VK_DRIVER_FILES=/usr/share/vulkan/icd.d/asahi_icd.aarch64.json` (Borealis `git-a47a8a6766`, `icd_source: override`). Upstream `joshuaswarren/omarchy-mlx` `main` (`db7a2c75`, `device.cpp:380`, `init_with_icd_fallback()`) now falls back automatically from a packaged M1/M2 ICD to the system ICD, and `docs/m4-linux.md:27` notes M4 uses the system Borealis driver rather than `omarchy-mlx-vulkan`.

- **Code-verified + live-verified root cause for all four items:**
  1. **Item 1 — `gpu.mlx` skipped in `omacom/omarchy-maclab` (`d868832dff392154180678f827ac497d38e3ad7f`, v0.2.3, byte-identical to unpacked `lab test 0.2.3` and standalone `omarchy-m-test 0.2.0`):**
     - `cli/omarchy_m_test/compute.py:_mlx()` (line 189) ran only `["python3", "-I", "-c", MLX_SCRIPT]`. `omarchy-mlx` installs MLX exclusively in `/usr/lib/omarchy-mlx/venv/bin/python` (wrapped by `/usr/bin/mlx-omarchy`). Live check confirmed `/usr/lib/omarchy-mlx/venv/bin/python -I -c` preserves `pyvenv.cfg` site-packages and returns `0.32.4.dev202611101859+7ec53476 Device(gpu, 0) 2097152.0`. `compute.py:PACKAGES` also omitted `"vulkan-aurora"`, `"omarchy-mlx"`, and `"omarchy-mlx-vulkan"`.
  2. **Item 2 — `gpu_cores: 40` on 32-core J616c (`joshuaswarren/omarchy-mlx` `main` `db7a2c75`, `overlay/mlx/backend/omarchy/device_info.cpp:69,261–276`):**
     - `device_info.cpp` derives `gpu_cores` purely from static `kChipIdTable` (`{"apple,t6041", "Apple M4 Max", 40}` — the full unbinned die) under the outdated comment `"NOT from Honeykrisp (which does not expose GPU cores)"`.
     - In reality, **both** the kernel/DT and Borealis already report the exact binned count `32`:
       - Kernel log: `aurora 28a600000.gpu: GPU firmware: macOS 27.2 (26B123, ...), 32 cores`; DT `/proc/device-tree/gpu@288000000/apple,core-mask` = `0x000000f6fdbf6fdb` (popcount `32`).
       - Borealis (`aurora-silicon/mesa`, `src/asahi/vulkan/hk_physical_device.c:180–185, 1839`) advertises `VK_AMD_shader_core_properties` and `VK_AMD_shader_core_properties2` with `.activeComputeUnitCount = agx_get_num_cores(dev)` (popcount of kernel `DRM_IOCTL_ASAHI_GET_PARAMS` `core_masks`), verified live via `libvulkan.so.1` on this J616c as **`activeComputeUnitCount = 32`**.
     - Note: `overlay/mlx/backend/omarchy/qmm_prefill_select.h:48–93` (`apple_gpu_cores(device_name)`) carries a separate hardcoded name table that omits `G16C` (returning `0u`) and hardcodes top-bin counts for `G14C`/`G15*`/`G16S`.
  3. **Item 3 — FP16 GEMM `10.861`–`11.142` TFLOPS vs FP32 `10.181`–`10.264` TFLOPS (hardware 1× AGX3B rate, NOT 42% of 25.86 TFLOPS; plus a real `bf16 NT` gap on `G16C`):**
     - `/proc/device-tree/opp-table-gpu` max OPPs on J616c: `opp14 = 1470.0 MHz` (`12.042` TFLOPS at 32 cores × 128 lanes × 2 FLOPs/FMA) and `opp15 = 1578.0 MHz` (`12.927` TFLOPS).
     - Live Vulkan `libvulkan.so.1` probe on Borealis `a47a8a6766` confirmed `VK_KHR_shader_float16_int8`, `VK_KHR_16bit_storage`, `VK_KHR_cooperative_matrix`, `VK_KHR_shader_bfloat16`, `subgroupSize = 32`, and five `8×8×8` subgroup cooperative matrix shapes (`f32→f32`, `f16→f32`, `f16→f16`, `bf16→f32`, `bf16→bf16`). Per `aurora-silicon/mesa` `hk_physical_device.c:2922–2927`, the `16×16` matrix core (`matmad16_agx3`) is M5 (`AGX3C`) only; M4 (`G16C`, `AGX3B`) has only the `8×8×8` `matmad8_agx3` (`f32matmad8x8` / `f16matmad8x8`) instructions.
     - Direct register-resident Vulkan compute microbenchmarks compiled with `glslc --target-env=vulkan1.3 -O` and verified via `MESA_SHADER_CACHE_DISABLE=true AGX_MESA_DEBUG=shaders` on AC power (`performance` profile):
       - `alu_f32` (`ffma`): **11.830 TFLOPS** (`23.24 ms`)
       - `alu_f16_scalar` (`hfma`): **11.839 TFLOPS** (`23.22 ms`) — scalar FP16 is **1× FP32 rate**, not 2× packed FP16!
       - `alu_f16` (`f16vec2`, scalarized to 2× `hfma`): **11.336 TFLOPS** (`48.50 ms` for 2× FLOPs)
       - `alu_mixed` (4× `ffma` + 4× `hfma` dual-issue): **19.241 TFLOPS** (`14.29 ms`, 1.63× single-pipe — proves separate FP32 and FP16 ALU pipes that dual-issue mixed ops, rather than 2× pure FP16)
       - `cmat_f32_f32` (`matmad8_agx3 #0x22`, `f32matmad8x8`): **11.894 TFLOPS** (`23.11 ms`)
       - `cmat_f16_f32` (`matmad8_agx3 #0x11`, `f32matmad8x8`, **exact instruction MLX `matmul_coopmat_direct.comp` emits**): **11.916 TFLOPS** (`23.07 ms`)
       - `cmat_f16_f16` (`matmad8_agx3 #0x111`, `f16matmad8x8`): **11.929 TFLOPS** (`23.04 ms`)
       - `cmat_bf16_f32` (`matmad8_agx3 #0x44`, `f32matmad8x8`): **11.924 TFLOPS** (`23.05 ms`)
     - **Conclusion on FP16 efficiency:** The `25.86` TFLOPS denominator wrongly assumed NVIDIA/AMD-style 2× packed FP16 throughput. On Apple M4 (`G16C`, AGX3B), pure FP16/BF16/FP32 8×8×8 matrix math all share the same **1× ceiling (`12.93` TFLOPS @ 1578 MHz; `11.92` TFLOPS measured hardware `matmad8_agx3` ceiling)**. Live MLX benchmarks (AC, `performance`; `MLX_OMARCHY_TRACE_DISPATCH=1` confirmed `MatmulDirectF32Nn` #532, `MatmulDirectF16Nn` #528, `MatmulDirectBF16Nn` #541; `MLX_OMARCHY_NO_COOPMAT=1` dropped 4096³ NN to `1.52` / `3.81` / `1.48` TFLOPS):
       - `N=2048`: FP32 NN `9.49` / NT `9.40` / TN `9.10`; FP16 NN `10.15` / NT `9.74` / TN `9.71`; BF16 NN `10.11` / NT **`6.07`** / TN `9.68` TFLOPS.
       - `N=4096`: FP32 NN `10.26` / NT `10.15` / TN `9.93`; FP16 NN **`11.00`** (**85.0%** of 12.93 TFLOPS, **92.2%** of 11.92 TFLOPS `matmad8`) / NT `10.57` / TN `10.46`; BF16 NN **`10.99`** / NT **`6.43`** / TN `10.45` TFLOPS.
       - `N=8192`: FP32 NN `9.57`, FP16 NN **`11.14`** (**86.2%** of 12.93 TFLOPS, **93.5%** of `matmad8`), BF16 NN **`11.14`** TFLOPS.
       - FP16's ~1.07×–1.16× advantage over FP32 comes from halving operand load bandwidth (2 B vs 4 B), matching 20-core M4 Pro `G16S` (`receipts/2026-11-15-m4-pro-g16s-direct-rows/mm.txt`: `6.32–6.90 TFLOPS × 32/20 = 10.1–11.0 TFLOPS`). Neither Borealis nor MLX has a broken FP16 NN kernel.
     - **Real `G16C` gap uncovered (`bfloat16 NT` 41% slow):** `bfloat16 a @ b.T` (`NT`, linear-layer prefill layout) drops from `10.99` to **`6.43` TFLOPS (-41.5%)** because `primitives.cpp:1197–1202` routes `bf16 NT` to the direct `MatmulDirectBF16Nt*` kernel only when `kDirectMatmulRows` (`matmul_direct_select.h`) has a measured row for that chip, and neither installed `0.7.40-4` nor upstream `joshuaswarren/omarchy-mlx` `main` (`db7a2c75`) lists `G16C` rows (unlike `G16S`, where adding 6 rows lifted `bf16 NT` by +78%–87% and `f16 NT/TN` by +2%–7%). Per `matmul_direct_select.h:11–12` ("Add a row only with the receipt that measured it"), this belongs in a hardware-receipt PR on `joshuaswarren/omarchy-mlx` once upgraded past `0.7.40-4`, not a speculative unmeasured patch.
  4. **Item 4 — GPU memory / VRAM cap on 36 GiB J616c:**
     - **No TTM:** `/sys/module/ttm/parameters/pages_limit` is absent because `aurora` uses pinned shmem + `memacct::Ledger`, not TTM. `/usr/bin/omarchy-apply-gpu-memory` checks `/sys/bus/pci/devices/*` only for PCI AMD (`0x1002`) and Intel `xe` (`0x8086` `0000:00:02.0`) and writes `ttm.pages_limit=...` to Limine; on Apple Silicon it exits `0` as a silent no-op.
     - **Kernel `aurora` limits (`drivers/gpu/drm/asahi/asahi_core.rs:246–253`, `memacct.rs`, `sysfs.c`):** On `MemTotal = 36,128,016 KiB` (`36,995,088,384 B`, `35,281 MiB`, `34.454 GiB`), defaults are `mem_limit_pct = 67` (`limit = 24,786,709,217 B`, `23,638 MiB` device-wide) and `client_mem_limit_pct = 50` (`client_limit = 18,497,544,192 B`, `17,640 MiB` per client), visible at `/sys/class/drm/card1/device/gpu_mem_limit_pct` (`50`) and `/sys/class/drm/card1/device/gpu_memory` (`refused 0`), and exported via `DRM_IOCTL_ASAHI_GET_PARAMS`. Tunable at runtime by root writing `/sys/class/drm/card1/device/gpu_mem_limit_pct` (sets both limits to `pct%`; `0`/`>=100` disables) or persistently via `aurora.mem_limit_pct=<N> aurora.client_mem_limit_pct=<M>`.
     - **Borealis Vulkan heap (`vulkan-aurora` `a47a8a6766`, `aurora-silicon/mesa` `hk_physical_device.c:2194`, `hk_physical_device.h:176`):** Live `vkGetPhysicalDeviceMemoryProperties2` reports `memoryHeaps[0].size = 18,496,880,640 B` (`17,640 MiB`, `ROUND_DOWN_TO(client_limit, 1 MiB)`) and `VK_EXT_memory_budget` `heapBudget[0] = 11,007,950,848 B` (`10.252 GiB`, tracking free RAM).
     - **Installed `omarchy-mlx 0.7.40-4` over-promise bug (already fixed upstream in `joshuaswarren/omarchy-mlx` `main` `db7a2c75`):** Before Vulkan loads, installed `0.7.40-4` runs `apply_default_hk_sysmem()`, setting `HK_SYSMEM = max(MemTotal/2, MemTotal - 16 GiB)` aligned to 1 MiB = `35,281 - 16,384 = 18,897 MiB` (`19,814,940,672 B`) without checking `gpu_memory`'s `client_limit`. That over-promises by **1,257 MiB** above the kernel's `17,640 MiB` hard cap (`ENOMEM` before MLX's allocator trims cache). Passing `HK_SYSMEM=0` live confirmed `mx.device_info()["total_memory"]` drops cleanly to Borealis's `18,496,880,640 B` (`17,640 MiB`). Upstream `joshuaswarren/omarchy-mlx` `main` (`db7a2c75`, `device.cpp:223–249, 1373–1478`) already caps `HK_SYSMEM`/`BRL_SYSMEM` to `kernel_client_limit_bytes()` (`cap_hk_sysmem_to_kernel_limit()`). Note also that if an owner raises `aurora`'s limit above 50% on a 36 GiB Mac (e.g. `75%` = `25.8 GiB`, leaving an 8.6 GiB desktop reserve like `omarchy-apply-gpu-memory`), `omarchy-mlx`'s `default_hk_sysmem_bytes()` (`MemTotal - 16 GiB = 18.45 GiB`) will still set `HK_SYSMEM`/`BRL_SYSMEM` to `18,897 MiB` unless `HK_SYSMEM`/`BRL_SYSMEM` or drirc `heap_memory_percent` is set — another follow-up for `joshuaswarren/omarchy-mlx` now that Borealis sizes its default heap directly from `client_memory_limit`, alongside adding `aurora` support to `omacom/omarchy`'s `omarchy-apply-gpu-memory`.

- **Deliverables & verification:**
  1. `patches/omarchy-m-test-gpu-mlx-venv.patch` against `omacom/omarchy-maclab` `main` `d868832dff392154180678f827ac497d38e3ad7f` (upstream PR target: **`omacom/omarchy-maclab` `main`**):
     - Adds `OMARCHY_MLX_PYTHON = "/usr/lib/omarchy-mlx/venv/bin/python"` fallback in `cli/omarchy_m_test/compute.py:_mlx()` (preserving `python3 -I` first with zero extra host calls when global `mlx` works or fails), adds `"vulkan-aurora"`, `"omarchy-mlx"`, `"omarchy-mlx-vulkan"` to `PACKAGES`, and adds 5 tests in `cli/tests/test_compute.py`.
     - Verified on pristine `d868832`: `git apply --check` passes standalone, stacked forward (`62 -> 66 -> 63 -> 64 -> 67 -> 71`) and reverse (`71 -> 67 -> 64 -> 63 -> 66 -> 62`), and runtime `compute.py` hunk applies cleanly to temp copies of installed `omarchy-m-test 0.2.0` and unpacked `lab test 0.2.3`.
     - Passes `cli/scripts/check_boundary.py` (`host boundary ok (56 files)`), `55/55` `tests.test_compute`, `978/978` standalone (`5` skipped), and `1008/1008` stacked (`5` skipped) full `cli` unit tests.
     - Live J616c read-only verification (`2026-12-03`): unpatched `lab test 0.2.3` returns `skip`; patched `compute.collect(RealHost())` + `compute.gpu_result()` + `Scrubber.for_host()` returns **`pass`** (`MLX 0.32.4.dev202611101859+7ec53476: default device Device(gpu, 0): a 128x128 matrix product ran on the GPU and summed to 2097152`, listing `mesa-aurora`, `vulkan-aurora`, `linux-aurora`, `omarchy-mlx`, `omarchy-mlx-vulkan`).
  2. `patches/omarchy-mlx-vulkan-gpu-cores.patch` against `joshuaswarren/omarchy-mlx` `main` `db7a2c75f17011dfced2eef06f0cf24d62dc34c5` (upstream PR target: **`joshuaswarren/omarchy-mlx` `main`**):
     - Queries `VK_AMD_shader_core_properties2::activeComputeUnitCount` into `CapabilityReport::shader_core_count` (`device.h`, `device.cpp`), resolves `gpu_cores` via `resolve_gpu_cores()` in `device_info.cpp` (falling back to `kChipIdTable` when 0 or simulated), and adds tests in `test_device_info_real_values.cpp`.
     - Verified `git apply --check` forward and reverse against `db7a2c75`, `g++ -std=c++20 -fsyntax-only` clean on both `device.cpp` and `device_info.cpp` (0 warnings on `device_info.cpp`), and live C++20 `libvulkan.so.1` test returned `activeComputeUnitCount=32 -> resolve_gpu_cores(32, 40)=32`.
  3. Added read-only `tools/mlx-vulkan-check.sh` and 60 host unit tests in `tools/tests/mlx-vulkan-check-test.sh`:
     - Inspects Vulkan capabilities (`libvulkan.so.1` / `vulkaninfo`), `omarchy-mlx` venv & `mx.device_info()`, `gpu_cores` vs `VK_AMD_shader_core_properties2` & DT `apple,core-mask`, TTM `pages_limit` vs `aurora` `gpu_memory`/`gpu_mem_limit_pct` vs `MemTotal` & MLX heap alignment, and installed `lab test` / `omarchy-m-test` `compute.py` venv fallback, with `$HOME` sanitization and zero private info leakage.
     - Live on J616c (`2026-12-03`): default exits `1` (flagging `gpu_cores` `40 != 32`, `gpu_memory` `18897 > 17640`, and both unpatched `compute.py` copies, `4 issues`); `HK_SYSMEM=0 bash tools/mlx-vulkan-check.sh --allow-core-mismatch --pkg-dir <patched-tree> --require-cli-fix` exits `0`.

- **Host trial & undo for Allan (OMS-57 — not run here):**
  - The durable fixes reach `lab test` via `omacom/omarchy-maclab` and `omarchy-mlx` via `joshuaswarren/omarchy-mlx` + `omacom/omarchy-pkgs` package rebuild (upgrading past `0.7.40-4` also brings `cap_hk_sysmem_to_kernel_limit()` and automatic packaged-to-system ICD fallback). Until then, to trial the standalone `omarchy-m-test` `gpu.mlx` venv fix without `sudo`:
    ```bash
    # Read-only pre-check
    bash tools/mlx-vulkan-check.sh || true

    # Back up compute.py in standalone omarchy-m-test
    base=~/.local/share/omarchy-m-test/omarchy_m_test
    cp -a "$base/compute.py" "$base/compute.py.oms71-bak"

    # Apply only the runtime hunk from patches/omarchy-m-test-gpu-mlx-venv.patch
    git -C ~/.local/share/omarchy-m-test apply -p2 \
      --include='omarchy_m_test/*' \
      ~/Projects/omarchy-m4/patches/omarchy-m-test-gpu-mlx-venv.patch

    # Verify read-only
    HK_SYSMEM=0 bash tools/mlx-vulkan-check.sh --allow-core-mismatch --pkg-dir "$base" --require-cli-fix
    ```
  - Expected output: `HK_SYSMEM=0 bash tools/mlx-vulkan-check.sh --allow-core-mismatch --pkg-dir ~/.local/share/omarchy-m-test/omarchy_m_test --require-cli-fix` exits `0` (`result: PASS (0 issues)`), and `gpu.mlx` reports `PASS`.
  - **Undo:**
    ```bash
    base=~/.local/share/omarchy-m-test/omarchy_m_test
    mv -f "$base/compute.py.oms71-bak" "$base/compute.py"
    ```

### 9.118 OMS-51: Promote `linux-aurora 7.3.0.aurora1-3.1` in `tools/derive-j616c-image` and audit every `IgnorePkg` hold and image workaround (2026-12-03)

- **Scope & motivation:** Promote the natively built `linux-aurora 7.3.0.aurora1-3.1` and `linux-aurora-headers 7.3.0.aurora1-3.1` packages into `tools/derive-j616c-image` in place of `7.3.0.aurora1-2.3`, add concrete binary/ELF/BTF/config verification checks that discriminate `3.1` from `2.3` (covering OMS-50, OMS-58, and OMS-59), and audit every `IgnorePkg` hold, `PKGS` input, and image workaround against live `[omarchy]` edge (`pacman -Q` / `pacman -Si`, read-only) and upstream PR status on `2026-12-03`.
- **Promoted `3.1` kernel packages (verified SHA-256 on staged packages):**
  - `linux-aurora-7.3.0.aurora1-3.1-aarch64.pkg.tar.xz`: `1fe7c524b9c9b7395bf252d4aafc76a08d53d4c8ce79b3ec4109946b408c1afc`
  - `linux-aurora-headers-7.3.0.aurora1-3.1-aarch64.pkg.tar.xz`: `be7716055d0ffcd0aaf74cecb6f35d2ade74a5d882eaf32586c4fb82b6cbea3f`
  - Source: `aurora-silicon/linux` `main` `db6da7821954eb92abce57b2ade4e2e31f4d3af5` (carrying merged `#1954`, `#2233`, `#3496`, `#3596`, `#3670`, `#3687`, `#3688`, `#3690`, `#3767`/`#3775`, `#3212`, `#3770`, `#3895`, `#3903`, `#3907`) plus CLPC platform profiles without ACPI (built via `#2549`, now merged upstream as `aurora-silicon/linux#3995`) and `patches/linux-t6041-dcp-afk-name-fallback.patch` (OMS-59, `#3768` + T6041).
  - **Not yet in `3.1`:** `OMS-69` (`patches/linux-t6041-gpu-thermal-sustainable-power.patch`) and `OMS-70` (`patches/linux-t6041-j616c-mtp-touch-states.patch`) were produced later in the G-20 stack and belong to a future `3.2` rebuild or upstream `aurora-silicon/linux` intake.
- **Empirically verified `3.1` vs `2.3` discrimination in `tools/derive-j616c-image --verify-kernel`:**
  - All 6 existing checks (`#1954` ANE `26B123`, `#2233` ISP `isp_setfile_snf_radial`, `#3496` 32-core J616C GPU image, `#3596` AVE 27.2 TEXT CRC `05baded1`, `#3690` 32-core ANE preload, `#3687` DCP T6041 S2R fix) remain enforced and pass on `3.1`.
  - **OMS-50 (`#3767` + `#3775`) in `aurora.ko` (`verify_aurora_stats_and_telemetry()`):**
    - `#3767`: parses ELF64 `.symtab`/`.text` for `Rings::drain_report` (`*5Rings12drain_report`), finds `mov #0x5fff0000` (`STATISTICS_TYPES`) and `movk #0x1, lsl #32` (`m5::STATISTICS_TYPES`), and verifies at least two distinct `ldrb` offsets from `x2` (`&InitData`) selecting the mask (`self.m5` and `self.v26b123`). Real `3.1`: two offsets `[900, 901]` -> **PASS**; real `2.3`: one offset `[876]` (`self.m5` only) -> **FAIL**.
    - `#3775`: parses `.rodata` + `.rela.rodata` for the `Build` whose `name` points to `"macOS 27.2 (26B123, iBoot mBoot-20457.41.3)"`, follows `Build.variant` (`+32`), and verifies `Protocol::PSTATE_8MS` (`struct.pack("<QB", 192000, 1)` within the first 96 bytes). Real `3.1`: `(192000, 1)` at offset 24 -> **PASS**; real `2.3`: `(0, 0)` (`Protocol::NONE`) -> **FAIL**.
  - **CLPC platform profiles (`#3995` merged, built via `#2549`) in `vmlinuz`, `build/.config`, `build/System.map`, and `dtbs/t6041-j616c.dtb`:**
    - `vmlinuz` (plain ARM64 `Image` or gzipped): contains `devm_platform_profile_register` (offset `24090968` in `3.1`, absent in `2.3`) and `apple_clpc_profile_probe` (offset `29049553` in `3.1`, absent in `2.3`).
    - `build/.config`: `CONFIG_ACPI_PLATFORM_PROFILE=y` + `CONFIG_APPLE_CLPC=y` (present in `3.1`, absent in `2.3`).
    - `build/System.map`: `devm_platform_profile_register` + `apple_clpc_profile_probe` (present in `3.1`, absent in `2.3`).
    - `dtbs/t6041-j616c.dtb`: contains `apple,high-power-mode` (guards against DT regression dropping High Power mode).
  - **OMS-59 (`#3768`/`#3815` + T6041) in `appledrm.ko` (`verify_appledrm_t6041_afk_fallback()`):**
    - Parses split `.BTF` without requiring `vmlinux` to find `struct apple_dcp_hw_data` member `afk_name_fallback` (`struct_size=96`, `bit_off=680` -> byte `85` in `3.1`; absent in `2.3`), then reads `apple_dcp_hw_t6041` from `.symtab`/`.rodata` and verifies byte `85 == 1`. Real `3.1`: `1` -> **PASS**; real `2.3`: `.BTF` field absent -> **FAIL**; upstream `#3815`-only (T6030=1, T6041=0): byte `85 == 0` -> **FAIL**.
  - All checks handle plain `.ko` as well as `.ko.zst`, `.ko.xz`, and `.ko.gz` compressed modules.
- **Complete hold & workaround audit (`2026-12-03`, live J616c vs `[omarchy]` edge & upstream PRs):**
  - **Verdict on `IgnorePkg` (`HOLDS`):** **All 6 packages MUST STAY HELD.** Zero `IgnorePkg` holds can safely be dropped today.
  - **Verdict on non-held `PKGS` & Stage 1/2 pins:** Three items (`aura` Stage 1/2 pin + `M1N1=` + `owner-boot-chain`, `omarchy-mac-boot`/`omarchy-mac` `#209` PKGS overrides, and `aurora-userpages` PKGS override) have now landed in `[omarchy]` edge and are **ready to drop at the next purposeful `EDGE_PINS` bump** (kept in `derive-j616c-image` today only while `EDGE_PINS` remains at the tested 2026-11-28 snapshot). `qemu-user-static` / `qemu-user-static-binfmt` and all 7 other image workarounds **MUST STAY**.

  | Item / Hold / Workaround | Image (`derive-j616c-image`) | Live Mac (`-Q` / root) | `[omarchy]` edge (`-Si` / `master`) | Upstream PR / status (2026-12-03) | Decision & concrete drop criterion |
  | --- | --- | --- | --- | --- | --- |
  | `linux-aurora` (`IgnorePkg`) | `7.3.0.aurora1-3.1` (`PKGS`) | `7.3.0.aurora1-2.3` | `7.3.0.aurora4-1` (`omacom/linux-aurora` `ea21b9af9a4c` on `4a42f3105002`, 2026-11-28) | `#3496`/`#3596`/`#3670`/`#3687`/`#3688`/`#3690`/`#3767`/`#3775`/`#3995` merged on `aurora-silicon/linux` `main` (post-`4a42f310`); `#3768` closed as superseded by `#3815` (merged T6030-only, T6041 follow-up PR still needed); OMS-69/70 pending | **MUST HOLD.** Drop once `[omarchy]` ships a `linux-aurora` build that passes all 9 checks in `verify_kernel_tree` (intake past `#3995` + T6041 `afk_name_fallback`). |
  | `linux-aurora-headers` (`IgnorePkg`) | `7.3.0.aurora1-3.1` (`PKGS`) | `7.3.0.aurora1-2.3` | `7.3.0.aurora4-1` | Lockstep split package of `linux-aurora` | **MUST HOLD.** Drop in lockstep with `linux-aurora`. |
  | `aquamarine` (`IgnorePkg`) | `0.16.0-1.4` (`PKGS`) | `0.16.0-1.4` | `0.16.0-1.3` (6 patches; lacks `0005` alpha-variant fallback) | `omacom/omarchy-pkgs#2739` **OPEN** | **MUST HOLD.** Drop once `#2739` (or upstream `hyprwm/aquamarine` release) ships in `[omarchy]` with `"not offered by the scanout plane"` in `libaquamarine.so`, or T6041 fw 27 primary plane exposes `XR24`. |
  | `hyprland` (`IgnorePkg`) | `0.57.2-9.2` (`PKGS`; PR #37 / live Mac carry `0.57.2-11.2`) | `0.57.2-11.2` | `0.57.2-12` (8 patches; lacks `#3854` and direct-scanout fix) | `omacom/omarchy-pkgs#3854` **OPEN**; direct-scanout swapchain fix (PR #37) not yet upstreamed | **MUST HOLD.** Drop once `#3854` and the direct-scanout swapchain fix ship in `[omarchy]` (or primary plane exposes `XR24`). |
  | `hyprpm` (`IgnorePkg`) | held with `hyprland` | not installed | `0.57.2-12` | Split package of `hyprland` | **MUST HOLD.** Drop in lockstep with `hyprland`. |
  | `omarchy-hyprland-titlebars` (`IgnorePkg`) | `0.5.0-1` (`EDGE_PINS`) | `0.5.0-1` | `0.7.2-3` (built against `0.57.2-12`) | Plugin ABI-locked to exact `hyprland` build | **MUST HOLD.** Drop in lockstep with `hyprland`. |
  | `qemu-user-static` + `-binfmt` (`PKGS`, OMS-41) | `1:11.1.3-1` (`#3505`+`#3602`+`#3603`) | `1:11.1.3-1` (2026-11-26 build) | `1:11.1.3-1` (`#3505` `1002` ONLY; built 2026-12-01) | `#3505` **MERGED** (`d4321283050c`); `#3602` (47-bit mmap) **OPEN**; `#3603` (Linux AIO) **OPEN** | **MUST KEEP IN `PKGS`.** Drop only after both `#3602` and `#3603` merge and publish in `[omarchy]`. **Warning on live Mac:** because installed and `[omarchy]` share version `1:11.1.3-1` without an `IgnorePkg` hold, an edge `pkgrel` bump before `#3602`/`#3603` merge would silently drop 47-bit/AIO support. |
  | `aurora-userpages` (`PKGS`, OMS-41) | `7.3.0.aurora1-41` (Aurora build) | `7.3.0.aurora4-1` (`[omarchy]`) | `7.3.0.aurora4-1` (standalone CLI; omits `/etc/default/grub.d` since `omarchy-mac-boot` sets `user4k=on`) | Shipped in `[omarchy]` `pkgbuilds/aurora-userpages` | **READY AT NEXT `EDGE_PINS` BUMP.** Move from `PKGS` to `EDGE_PINS` and drop the `/etc/default/grub.d/50-aurora-user4k.cfg` check (keep `/usr/bin/userpages` + `grub-console.sh` `user4k=on` checks). |
  | `omarchy-mac-boot` `20261128-0.1` + `omarchy-mac` `0.2.8-1.1` (`PKGS`, `#209`) | `20261128-0.1` / `0.2.8-1.1` | `20261129-3` / `0.2.12-1` | `20261129-3` / `0.2.12-1` (`0.2.13` cut on `main`) | `omacom/omarchy-mac-pkgs#209` **MERGED** (`bae005ef677e`, 2026-11-29); live `omarchy-mac-first-boot` enables `greetd.service` | **READY AT NEXT `EDGE_PINS` BUMP.** Drop both from `PATCHED`/`PKG_SHA256` once `EDGE_PINS` bumps past `20261129-3` / `0.2.12-1`. |
  | `aura` Stage 1/2 pin (`5a244b5b`, `M1N1=`, `owner-boot-chain`, OMS-30) | `EDGE_PINS[aura]=1.0.0b13.r20261118-1` + `v1.0.0b17` Stage 1/2 | `1.0.0b17.r20261202-2`; `#M1N1=` commented, `owner-boot-chain.off` | `1.0.0b17.r20261202-2` (`omacom/m1n1` `7feed1009635`: `v1.0.0b17` + `#290/#291/#292/#293/#550/#647`) | Edge `aura` carries `v1.0.0b17` (`aura#265`); live Mac boots edge Stage 2 since 2026-11-29 | **READY AT NEXT `EDGE_PINS` BUMP.** Bump `EDGE_PINS[aura]` to `>= 1.0.0b17.r20261202-2`, verify edge's `stage1.macho` + Stage 2 on a fresh cold boot, then drop `STAGE1`/`STAGE2` overrides, `M1N1=`, and `owner-boot-chain`. |
  | `kmscon --no-drm` (`install/provisioning/kmscon.sh`, OMS-30) | `sed` injects `--no-drm` | `omarchy-dev 4.6.0.r8775.g35a994f-1` (`msmdrmfb` / `i915drmfb` only) | `omacom/omarchy` `quattro` (`msmdrmfb` / `i915drmfb` only) | `omacom/omarchy#20512` merged (Snapdragon/Intel only; no `appledrmfb`) | **STILL NEEDED.** Drop once `omacom/omarchy` adds `appledrmfb` to `kmscon.sh` (or `appledrm` exposes `XR24` on T6041 fw 27) and the edge image carries it. |
  | `tools/image/96-speakersafetyd-j616.rules` (OMS-1) | installed in `/etc/udev/rules.d/` | `/etc/udev/rules.d/96-speakersafetyd-j616.rules` active; vendor `95-` ends at `AppleJ615` | `speakersafetyd 3.0.0-1` (no `AppleJ616`) | `AsahiLinux/speakersafetyd` `main` `95-speakersafetyd.rules` lacks `AppleJ616` | **STILL NEEDED.** Drop once `speakersafetyd`'s `/usr/lib/udev/rules.d/95-speakersafetyd.rules` matches `AppleJ616`. |
  | `tools/image/select-speaker-volume-unlock` + `60-j616c-speaker-volume-unlock.conf` (OMS-48) | installed under `/usr/local/lib/omarchy-j616c/` + `/etc/systemd/system/speakersafetyd.service.d/` | hand copy in `/usr/lib/omarchy-mac/` (unowned by any package) | `omarchy-mac 0.2.12-1` (and `0.2.13` on `main`) omit it | `omacom/omarchy-mac-pkgs#210` **OPEN** | **STILL NEEDED.** Drop both once `#210` merges and `[omarchy]` publishes an `omarchy-mac` release owning `/usr/lib/omarchy-mac/select-speaker-volume-unlock` and its drop-in. |
  | `core/linux-firmware-realtek` (`DONGLE_FIRMWARE`, OMS-7) | installed from `[core]` | `20261124-1` | `core/20261124-1` (edge Mac image ships no `linux-firmware` split) | Not included in base Mac image | **STILL NEEDED.** Drop once the official Mac image-builder or `omarchy-mac` includes USB dongle firmware by default. |
  | `tools/image/containerd-user4k.conf` (OMS-41) | `/etc/systemd/system/containerd.service.d/50-user4k.conf` | active (unowned by any package) | none in `omarchy-mac` / `omarchy-settings` / `aurora-userpages` | No upstream vendor drop-in yet | **STILL NEEDED.** Drop once `omarchy-mac` or `omarchy-settings` ships a `containerd` `userpages 4k` drop-in (or runtimes handle 4 KiB userpages per container). |
  | `tools/image/omarchy-esp-generator` (OMS-12, OMS-15) | `/usr/local/lib/systemd/system-generators/omarchy-esp-generator` | active (unowned by any package) | `omarchy-mac-boot 20261129-3` ships no ESP/Boot generator | Shared `UUID=4F4D-5801` + Boot UUID in `/etc/fstab` | **STILL NEEDED.** Drop once `omarchy-mac-boot` ships a DT-guided ESP/Boot generator or the installer writes unique per-install UUIDs/PARTUUIDs in `/etc/fstab`. |

- **Deliverables & verification:**
  1. Updated `tools/derive-j616c-image`:
     - Promoted `PATCHED[linux-aurora]` and `PATCHED[linux-aurora-headers]` from `7.3.0.aurora1-2.3` to `7.3.0.aurora1-3.1` with exact verified SHA-256s in `PKG_SHA256`.
     - Extracted `verify_kernel_tree ROOT [KVER]` (exposed read-only via `--verify-kernel ROOT [KVER]`) preserving all 6 existing checks and adding `#3767` + `#3775` in `aurora.ko`, `#3995` in `vmlinuz`/`build/.config`/`build/System.map`/`t6041-j616c.dtb`, and OMS-59 (`.BTF` + `.rodata` `apple_dcp_hw_t6041.afk_name_fallback == 1` in `appledrm.ko`).
     - Documented which non-held `PKGS`/Stage 1-2 items are ready to drop on the next `EDGE_PINS` bump while retaining all 6 required `IgnorePkg` holds.
  2. Added read-only `tools/j616c-holds-check.sh` and 57 host unit tests in `tools/tests/derive-j616c-image-test.sh`:
     - Audits `tools/derive-j616c-image` syntax, `3.1` pins, SHA-256 table, `HOLDS`, and all kernel check markers; validates optional `--pkgs-dir` SHA-256s; compares live `pacman.conf` `IgnorePkg` against `HOLDS` (never printing `Server`/`Include`/comments); reports installed vs repo versions and all 9 image workaround states with concrete drop criteria.
     - Verified live on J616c (`2026-12-03`): `bash tools/j616c-holds-check.sh --pkgs-dir /home/clempe/build/oms57/k-audit` exits `0` (`derive_syntax: PASS`, `derive_pins: PASS`, `staged_pkgs: PASS checked=2`, `live_ignorepkg: PASS (count=6)`, `qemu_pkgrel_note: WARN`, `0 issues, 1 warnings`).
     - `tools/tests/derive-j616c-image-test.sh` passes 57/57 tests including synthetic ELF64/BTF/vmlinuz/DTB positive & negative fixtures (plain + `.ko.zst`/`.ko.xz`/`.ko.gz` + gzipped `vmlinuz`), `#3815` T6030-only rejection, real staged `3.1` package SHA-256 and unpacked tree verification, real `2.3` discrimination across `#3767`/`#3995`/OMS-59, privacy redaction check, and workaround transition tests.
  3. Updated `AGENTS.md` hand-fix table (`linux-aurora 7.3.0.aurora1-3.1`) and tool inventory (`tools/j616c-holds-check.sh`).
- **Next steps (OMS-57 & next macOS image build):**
  - Read-only check on the Mac before installing `3.1` (OMS-57):
    ```bash
    bash tools/j616c-holds-check.sh --pkgs-dir /home/clempe/build/oms57/k-audit
    ```
  - On the next macOS/Lima image rebuild (`tools/derive-j616c-image`), bump `EDGE_PINS` to current `[omarchy]` edge, drop the three `READY_AT_NEXT_EDGE_BUMP` items (`omarchy-mac-boot`/`omarchy-mac` `#209` PKGS overrides, `aurora-userpages` PKGS override + `/etc/default/grub.d` check, and `aura` Stage 1/2 pin + `M1N1=` + `owner-boot-chain` after cold-boot verification), and fold in PR #37 (`hyprland 0.57.2-11.2`) and `3.2` (OMS-69/OMS-70) when ready.

### 9.119 OMS-57: J616c audit baseline, reproducible GPU benchmark helper, G-20 stack, and reversible handoff (2026-12-03)

- **Summary & handoff document:** [docs/oms-57-audit-and-handoff.md](docs/oms-57-audit-and-handoff.md) records the complete pre-change `2026-12-02` baseline on the J616c (`linux-aurora 7.3.0.aurora1-2.3`, `lab 0.2.3`: **44 pass, 4 fail, 41 skip** across 89 checks — failures `packages.repositories`, `hardware.drivers`, `display.notch-strip`, `benchmark.h264-encode`, plus `power.idle-draw` warning `16.0 W > 15 W` and skips `gpu.mlx`, `input.auto-keyboard-light`, `input.keyboard-light-follows-room`), the 32-core `G16C B1` GPU roofline analysis (explaining why 100× GPU speedup is physically impossible and cataloging the real GPU/compute fixes across `#3767`/`#3775`, `#3995`, OMS-71, and OMS-69), the staged `linux-aurora 7.3.0.aurora1-3.1` receipt (`db6da7821954` + `#3995` + T6041 `afk_name_fallback`, SHA-256s `1fe7c524…c1afc` and `be771605…ea3f`), the stacked branch and net-new upstream PR routing table, and the reversible host apply, verification, and rollback runbook.
- **Reproducible GPU benchmark & telemetry helper (`tools/j616c-gpu-bench.sh` + `tools/tests/j616c-gpu-bench-test.sh`):**
  - Read-only helper running surfaceless GLES 3.2 FP32 ALU + Mem BW (compiled into an EXIT-cleaned temp dir) and MLX Vulkan `4096³` FP32/FP16/BF16 NN & BF16 NT GEMM while capturing warm under-load `agx_stats` (inside the GPU's 16 ms `idle_off_delay_ms` window), `gpu_memory`, `gpu_mem_limit_pct`, DT `apple,core-mask` popcount (`32`), `powerprofilesctl`, `/sys/class/platform-profile`, and AC/battery state — with `--json`, `--out`, `--skip-gles`, `--skip-mlx`, `--dry-run`, and `--mock-dir` for zero-GPU unit tests (strictly skipping private serial/manufacturer/home fields).
  - Live read-only J616c verification (`2026-12-03`, `7.3.0-1-2.3-ARCH`, AC online, `performance`):
    - GLES 3.2 (`Apple M4 Max (G16C B1)`): **11.602 TFLOPS FP32** (`89.8%` of `12.93 TFLOPS` peak), **371.74 GB/s Mem BW** (`90.7%` of `410 GB/s` DRAM peak) — matching the `2026-12-02` `custom-gpu-before.json` baseline (`11.522 TFLOPS`, `372.14 GB/s`).
    - MLX Vulkan (`4096³`, `10` iters): **10.257 TFLOPS FP32**, **10.915 TFLOPS FP16**, **10.986 TFLOPS BF16 NN**, **6.438 TFLOPS BF16 NT** (-41.4% `G16C` `kDirectMatmulRows` gap).
    - Telemetry flags captured live: `dt_gpu_cores: 32` vs `mlx_gpu_cores: 40` (`gpu_cores_match: false`), `kernel_client_limit_mib: 17640` vs `mlx_memory_size_mib: 18897` (`gpu_memory_overpromise_mib: +1257`), `platform_profiles: []`, and `agx_stats` under load `utilisation_status: stale` / `utilisation_samples: 0` (`agx_stats_healthy: false`).
- **G-20 stack & upstream audit pruning:**
  - After live upstream audit across all five target repositories, four PRs already handled upstream were closed (`OMS-50` -> merged `aurora-silicon/linux#3767`/`#3775`; `OMS-58` -> merged `aurora-silicon/linux#3995`; `OMS-60` -> open `omacom/omarchy#18228`; `OMS-67` -> open `omacom/omarchy-maclab#60`) and three split PRs had their duplicate/declined patches trimmed (`OMS-62` dropped `display.notch-strip` -> `omacom/omarchy-maclab#68`; `OMS-40` dropped `omarchy-apply-lock` -> closed `omacom/omarchy#20367`; `OMS-66` dropped ALS loop -> open `omacom/omarchy#14557`/`#13148`), leaving 14 contiguous branches through `OMS-57` (15 with `OMS-72` on top): `OMS-59` -> `OMS-65` -> `OMS-69` -> `OMS-70` -> `OMS-61` -> `OMS-68` -> `OMS-62` -> `OMS-40` -> `OMS-66` -> `OMS-63` -> `OMS-64` -> `OMS-71` -> `OMS-51` -> `OMS-57` -> `OMS-72`.
- **Staged host handoff (outside git in `~/build/oms57/`, strictly dry-run verified here — no host writes executed):**
  - `apply-oms57-fixes.sh` (`--dry-run` verified): SHA-256-verifies staged `3.1` kernel packages, verifies rollback `2.3` packages, backs up all touched configs into `/var/backups/oms57/` without overwriting existing `.pre-oms57` copies, clears `~/.local/state/omarchy/powerprofiles/battery` + runs `omarchy-powerprofiles-set autodetect` (OMS-61), installs `tools/image/60-omarchy-io-scheduler.rules` + reloads udev (OMS-60), atomically strips `x-systemd.growfs` from `/` in `/etc/fstab` validated by `findmnt --verify --tab-file` first (OMS-68), removes `log_buf_len=16M` from `/etc/default/grub` + runs `omarchy-mac-limine-cmdline` (OMS-65), trims stale `apple_sep` params + masks `asahi-notch.conf` (OMS-62), wires Touch ID PAM re-arm in `greetd`/`login`/`omarchy-lock-password` (OMS-40), and installs `linux-aurora 7.3.0.aurora1-3.1`.
  - `undo-oms57-fixes.sh` (`--dry-run` verified): restores every `/var/backups/oms57/*.pre-oms57` file, restores user battery state, cleans temporary drop-ins, and reverts `linux-aurora 7.3.0.aurora1-2.3`.
  - `run-after-tests.sh`: post-reboot verification runner (`lab test --unattended --dry-run` before/after diff, `tools/j616c-gpu-bench.sh` before/after diff, and all 17 read-only `tools/*-check.sh` scripts).
  - `open-g20-prs.sh` (`--dry-run` verified): validates all 18 entries in `~/build/oms57/pr-specs/manifest.jsonl`, all 18 body files, contiguous `main -> oms-57-audit-baseline-and-handoff` stacking, and remote `origin` branches; in live mode checks `gh` is authenticated as `allanclempe`, creates/reuses all 18 PRs bottom-up, and links them via `gh stack link --base main ...`.
- **Staged `3.1` post-reboot acceptance checklist:**
  1. `uname -r` is `7.3.0-1-3.1-ARCH` and `/sys/class/platform-profile/platform-profile-0/name` is `apple-clpc` (`low-power balanced performance`).
  2. `journalctl -k -b -p err` has 0 boot errors (no `AFK[ep:20]`, no `G17 Primary Statistics ring stopped`, no `systemd-growfs` `EPERM`), 0 `unknown parameter` warnings, and no `log_buf_len=16M` in `/proc/cmdline`.
  3. `nvme0n1` runs `[kyber]`, `nvme0n2`/`nvme0n3` run `[none]`, and `udev` logs 0 `-EBUSY` errors.
  4. `tools/j616c-gpu-bench.sh` matches baseline TFLOPS/BW with `agx_stats` live under load (`utilisation_status: valid`, `utilisation_samples > 0`, `pstate_status: valid`).
  5. Unplugging AC switches to `balanced` (`schedutil` on all 3 policies) with `power.idle-draw <= 15 W`.

### 9.120 Live `3.1` boot verification and fixing `hardware.drivers` T6041 by-design nodes (2026-12-03)

Allan applied `/home/clempe/build/oms57/apply-oms57-fixes.sh`, rebooted the J616c into **`linux-aurora 7.3.0.aurora1-3.1`** (`7.3.0-1-3.1-ARCH`), and ran `lab test --unattended --dry-run` (plus a second run after re-enabling Bluetooth, which had been manually soft-blocked in the first run):

- **Boot cleanliness (`journalctl -k -b 0 -p err..emerg`):** **0 entries (`-- No entries --`)**.
  - `apple-dcp 402e00000.dcp: AFK[ep:20]: new service system on channel 1` (`dcp-afk-check.sh`: `PASS`, `system=5 powerlog_service=5 disp0_service=4`, 0 parse errors; OMS-59).
  - `/sys/class/platform-profile/platform-profile-0`: `name=apple-clpc`, `profile=balanced`, `choices=low-power balanced performance`; `powerprofilesctl` reports `PlatformDriver: platform_profile` across all three profiles (`clpc-platform-profile-check.sh`: `PASS`; OMS-58).
  - `nvme0n1`: `[kyber]`, `nvme0n2`/`nvme0n3`: `[none]`, `0` `-EBUSY` errors (`nvme-scheduler-check.sh`: `PASS`; OMS-60).
  - `systemd-growfs`: `0` `crypt_resize()` `EPERM` errors (`growfs-luks-check.sh`: `PASS`; OMS-68).
  - `modprobe`: `0` `unknown parameter` warnings, runtime notch `card1-eDP-1/notch=shown` (`modprobe-params-check.sh`: `PASS`; OMS-62).
  - `/proc/cmdline`: `log_buf_len=16M` gone (`wake-edac-pcie-check.sh`: `PASS`; OMS-65).
  - All 8 host-applied health checks (`clpc-platform-profile`, `dcp-afk`, `wake-edac-pcie`, `battery-power-profile`, `nvme-scheduler`, `growfs-luks`, `modprobe-params`, `j616c-holds`) exit `0` (`PASS`).
- **Power, thermals, and acoustics on battery:**
  - `power.idle-draw`: dropped **42.5%** from `16.0 W` avg (`11.6–25.0 W`, `> 15 W` warning) to **`9.2 W`** avg (`8.9–11.2 W`, zero warnings; `9.9 W` avg in the quiet patched run).
  - `cpu.frequency-scaling`: all three policies (`policy0`, `policy1`, `policy9`) run `schedutil` (`1260`/`1020 MHz` idle) instead of `performance` (`4512`/`2592 MHz`).
  - `thermal.sensors` & `thermal.fans`: idle `CPU Die Max` dropped from `60.7 °C` to **`47.2 °C`**, and both fans dropped from `1326 / 1428 rpm` to **`0 / 0 rpm`** (silent).
- **GPU & MLX Vulkan (`tools/j616c-gpu-bench.sh` on `3.1`, captured on battery `balanced`):**
  - GLES 3.2 FP32 ALU: **`12.393 TFLOPS`** (`95.9%` of `12.93 TFLOPS` peak, up `+7.6%` from `11.522` on `2.3`); Mem BW `366.32 GB/s`.
  - MLX Vulkan `4096³` (10 iters): **`10.846` FP32** (`+6.5%`), **`11.335` FP16** (`+4.4%`, `95.0%` of `matmad8_agx3` ceiling), **`11.623` BF16 NN** (`+5.8%`), **`6.823` BF16 NT** (`+6.0%`).
  - Under-load `agx_stats`: `utilisation_status: valid`, `util_device_percent: 99`, `pstate_status: valid`, `pstate: 10`, `achieved_frequency_hz: 1578000000`, `busy_ns: 758175703`, `utilisation_source: firmware-statistics-tag-0x13`, `utilisation_samples: 2`, `agx_stats_healthy: true` (`#3767` + `#3775` verified live on hardware).
- **Root-causing and fixing the 4th `lab test` failure (`hardware.drivers`, 14 unclaimed nodes):**
  - On unmodified `lab 0.2.3` with Bluetooth back on (`44 pass, 4 fail, 41 skip`), the 4 failures were `packages.repositories` (OMS-67), `display.notch-strip` (OMS-62), `benchmark.h264-encode` (OMS-63), and `hardware.drivers` (300 claimed, 14 unclaimed).
  - Inspecting all 14 unclaimed nodes against Linux 7.3 kernel source proved all 14 are intentionally unbound by design:
    1. `apple,t6041-cluster-pwrgate` (1 node, `/power-gate@50282c000`, compatible `apple,cluster-pwrgate`): initialized via `early_initcall(apple_cluster_pwrgate_init)` in `drivers/soc/apple/apple-cluster-pwrgate.c` (`CONFIG_APPLE_CLUSTER_PWRGATE=y`, explicitly unclaimed because registers are shared with sleep code).
    2. `apple,t6041-display-power` (2 nodes, `/display-power@502800000` and `/display-power@5048a9c14`): consumed via `of_parse_phandle(..., "apple,display-power", 0)` in `drivers/gpu/drm/apple/dcp.c` for host-driven T6041 suspend-to-RAM.
    3. `cache` (3 nodes, `/l2-cache-cluster0..2`): ARM64 L2 cache descriptor nodes at DT root (outside `/cpus`), consumed by `drivers/base/cacheinfo.c`.
    4. `apple,t6041-pmgr-pwrstate` (8 nodes, `dcs_24`..`dcs_31`, all carrying `apple,auto-managed` without `apple,always-on`): fused-off DRAM channels on the 36 GiB / 384-bit binned J616c die, where `apple_pmgr_ps_probe()` (`drivers/pmdomain/apple/pmgr-pwrstate.c:1063-1071`) returns `-ENODEV` (`auto-managed domain %s is off at boot, skipping`).
  - Added `patches/omarchy-m-test-hardware-drivers-t6041.patch` against `omacom/omarchy-maclab` `d868832` (updating `cli/omarchy_m_test/inventory.py` and `cli/tests/test_inventory.py`), verified cleanly standalone (`974/974` CLI tests) and stacked forward and reverse with all six earlier `omarchy-m-test` patches (`1,009/1,009` CLI tests, `check_boundary.py` clean, zero golden diff).
  - Running the full 7-patch `omarchy-m-test --unattended --dry-run` quietly on `7.3.0-1-3.1-ARCH` flipped **all 4 original failures + `gpu.mlx` to `PASS`** (**49 pass, 1 fail, 39 skip**): `packages.repositories` `PASS`, `hardware.drivers` `PASS` (`300 claimed, 19 by design, 0 unclaimed`), `display.notch-strip` `PASS`, `benchmark.h264-encode` `PASS` (`197 fps`), `gpu.mlx` `PASS` (`Device(gpu, 0)`, sum `2097152`), `network.bluetooth` `PASS`, `power.idle-draw` `PASS` (`9.9 W`). The lone remaining fail is `input.auto-keyboard-light` (`omarchy-brightness-keyboard-auto isn't installed`), exposed by OMS-66's `apple::kbd_backlight` discovery fix and awaiting OMS-66's `omacom/omarchy` PR.

### 9.118 Deep sleep #2 hang in `410000000.iommu` fixed (`apcie_sys_gp` auto-PM) and external display + USB-C dock verified across consecutive deep sleeps (OMS-77, 2026-12-07)

Tested the upstream deep-sleep, external-display, and USB-C stack on the 16-inch 32-core J616c (`Mac16,5`, `apple,j616c`, macOS 27.2 `26B123` stub, Stage 1 `aura 1.0.0b17`, Stage 2 `aura 1.0.0b18-gbddf4541` from edge's `aura 1.0.0b18.r20261203-2` package upgraded via `omarchy update` on `2026-12-07`, continuing the unpinned package-owned Stage 2 line from `1.0.0b17.r20261129-1` in `9.96`):

- **External display (#4907), USB-C dock (#4686), dark-wake/EDAC (#4932), and USB4 routers (#3630):**
  - On `4.3` (base `4305fb57d322` + `aurora-silicon/linux#4907`), active fixed HDMI (`3a2e00000.dcp`) survived deep sleep #1 cleanly (`dcp_fixed_hdmi_reconnect: DP2HDMI HPD connected:1`), but plugging in a Dell USB-C dock (`413c:b06e`/`413c:b06f`) after deep sleep looped `dwc3-apple` soft-reset with `-110` on all three USB-C ports. Traced to `drivers/phy/apple/t6040-usb2.c` lacking `tphy->usb2_cold = true` in `t6040_power_lost()` — already fixed upstream in `aurora-silicon/linux#4686` (`ecda79dc20`, merged `2026-12-07`).
  - Rebuilt `linux-aurora 7.3.0.aurora1-4.4` on `aurora-silicon/linux` `main` `5a5a613b6553` (carrying `#4686`, `#4932`, `#3630`, `#3653`, `#4941`) + `#4907` rebased cleanly (host tests `backlight-coldboot-tests.py --negative-controls` and `dcpext26-retrain-tests.py` positive + negative control passing) + `#4741`'s AMCC/DCS `t6041_ps_clear_auto`/`PS_AUTO_STATE` hunks (`ps_auto`/`ps_auto_clkgate`, `t6041_ps_lower_pair`, and `t6041_ps_restore` only — intentionally excluding `#4741` head `d91a8dd583`'s DT auto-PM and `ps_apcie_sys_gp`/`ps_apcie_phy_sw` hunks). On `4.4`, `rtcwake -d rtc1 -m mem -s 10` woke cleanly on `NUB.SPMI0Sw3IRQ (55)` with 0 EDAC source 9 warnings (`#4932`), USB4/ACIO routers (`#3630`) booted cleanly with 0 errors, and the Dell USB-C dock (DP Alt Mode + keyboard/webcam/USB audio/Realtek GbE) worked cleanly both hot-plugged after deep sleep #1 and staying plugged across deep sleep #1 with 0 `dwc3-apple -110` errors.

- **Root-causing the deterministic deep sleep #2 hang (`4.2`, `4.4`, `4.41`, `4.42`, `4.43`):**
  - On both pristine `main` (`4.2`) and `4.4`, deep sleep #1 succeeded while deep sleep #2 hung indefinitely even completely unplugged (3/3 repros). Under `pm_test=core`, sleep #2 passed 2/2, isolating the failure to real firmware resume (`pm_resume_via_firmware() == true`).
  - Diagnostic build `4.41` logged phase breadcrumbs to Chapel PMU scratch (`0x8308..0x830f`) across `t6041_sleep_enter()` -> `t6041_sleep_commit()` -> `t6041_sleep_return()`: after the sleep #2 hang, scratch read `a5 02 35 04 ff 02 00 00`, proving sleep #2 actually slept, woke through `aura` (`mbox->resumes == 2`), and completed all of `t6041_sleep_return()` (`0x35`) with 0 late CPUs/CPMs/off domains.
  - Diagnostic build `4.42` added post-wake breadcrumbs (`0x40..0x49`) in `kernel/power/suspend.c` and ASCII `dev_name(dev)` into `0x8310..0x831b` inside `drivers/base/power/main.c` (`pm_async=0`): after the sleep #2 hang, scratch read `a5 02 43 51 01 02 00 00  34 31 30 30 30 30 30 30 30 2e 69 6f` (`410000000.io`) — entering `device_resume_noirq()` on **`410000000.iommu`** (`pcie_dart`, GP PCIe port 0 Wi-Fi/BT DART) and never returning.
  - Diagnostic build `4.43` logged `ps_apcie_gp`, `ps_apcie_sys_gp`, `ps_apcie_phy_sw`, `gp_saved`, `gp_up`, port 0 clock/PERST registers, and `apple_dart_resume_noirq()` sub-steps (`0x60..0x69`) to `dmesg` on sleep #1 and `0x8308..0x8319` on sleep #2:
    - Sleep #1 (`dmesg`): `ans_stopped=1 gp_saved=1 gp_up=0x3 ps_gp=0xff ps_sys_gp=0x1f0000ff ps_phy_sw=0xf0002ff` -> wake #1 `t6041_apcie_raise()` enabled `PS_AUTO_ENABLE` on `ps_apcie_phy_sw` (`0x1f0002ff`) and `apple_pmgr_ps_resume_noirq()` re-enabled `PS_AUTO_ENABLE` on `ps_apcie_sys_gp` (`0x1f0003ff`); `410000000.iommu` returned cleanly (`step=0x69`).
    - Sleep #2 (`a5 02 63 01 00 ff 4f ff ff ff ff 6f 76 d3 ee 00 1f ff`): at `t6041_save()`, `ps_apcie_sys_gp` had auto-clock-gated to **`ACTUAL = 4` (`0x4f` low byte, `TARGET = 0xf`)**. Because `t6041_save()` checked `FIELD_GET(PS_ACTUAL, ps_apcie_sys_gp) == 0xf` without clearing auto-PM on active APCIe domains first, it set `s->gp_saved = false` and `s->gp_up = 0` (`flags=0x01`), causing `t6041_gp_ports_stop()` to skip stopping ports 0–1, `t6041_sleep_commit()` to skip disarming `AXI2AF_APCIE`, and wake #2's `t6041_gp_pcie_clk()` to skip restoring port 0/1 clocks (`0xd3`/`0xee`: `PHY_RESET=1`, `APPCLK_EN=0`, `PERST=0`, `STATUS_READY=0`). `410000000.iommu` then hung the fabric on its very first MMIO read (`0x63`, `apple_dart_state_retained()`).

- **Clean fix and verification (`linux-aurora 7.3.0.aurora1-4.5` + upstream PR `aurora-silicon/linux#5004`):**
  - Stripped all debug instrumentation and added `t6041_apcie_wake_auto()` in `drivers/soc/apple/t6041-sleep.c` (called in `t6041_save()` after snapshotting `s->ps_pre[]` and before `s->gp_saved`) to clear `PS_AUTO_ENABLE` and poll `PS_ACTUAL == 0xf` in parent-before-child order for every active (`TARGET == 0xf`) APCIe domain, plus a defensive wake of `apcie_gp` and `apcie_sys_gp` in `t6041_gp_pcie_clk()`.
  - Built clean `linux-aurora 7.3.0.aurora1-4.5` (`d9189590c749909c9e51b79618d5423385f5b8d29590655cb3d79d9d0e3ebbc7`) and verified **7/7 consecutive real deep sleeps** in a single boot on the J616c:
    - 3/3 consecutive unplugged `rtcwake -d rtc1 -m mem -s 10` deep sleeps (0 kernel errors, 0 sleep/PCIe/DART/EDAC warnings).
    - 2/2 consecutive deep sleeps with the Dell USB-C dock plugged (`602e00000.dcp` DP Alt Mode + all USB dock peripherals back cleanly after both wakes, 0 `dwc3-apple -110`).
    - 2/2 consecutive deep sleeps with active fixed HDMI (`3a2e00000.dcp`, `dcp_fixed_hdmi_reconnect: DP2HDMI HPD connected:1` back cleanly after both wakes).
    - `systemctl --failed`: 0 failed units.
  - Opened standalone PR `aurora-silicon/linux#5004` (`e80cc2dc2c71` on `main` `403bd959de38`, adding `apcie_wake_late`/`gp_late` wake-timeout reporting on top of `f6433abb81a6`) with a compiled host regression test (`tools/asahi/t6041-sleep-apcie-auto-tests.{c,py}`, registered in `tools/asahi/run-host-tests.py`: 7/7 passing including `--ref 403bd959de38` and 5 mutations `no-save-wake`, `no-clk-wake`, `no-clear-poll`, `wrong-order`, `wake-gp-order`; 0 `checkpatch.pl --strict` errors/warnings), mirrored as `patches/linux-t6041-sleep-wake-auto-apcie.patch`. Open PR `aurora-silicon/linux#4741` (`d91a8dd583`) also adds a save-side `t6041_ps_clear_auto()` call on `ps_apcie_sys_gp`/`ps_apcie_phy_sw` and a wake-side call on `ps_apcie_sys_gp` alongside its broader T6041 auto-PM/idle-power DT changes (defining `t6041_ps_clear_auto()` as `void` vs `#5004`'s `int`), so whichever PR lands second will rebase onto the other. Exact-head `e80cc2dc2c71` boot and consecutive deep-sleep hardware row on J616c is still pending.

### 9.123 GPU-zone `sustainable-power = <48000>` under 10 min of GPU load on the J616c (OMS-69, 2026-12-10)

`aurora-silicon/linux#4071` (draft, `6e39bd6eb580`) carries 9.106's DT fix. RyanTheTide's batched regression run (2026-12-08) was clean on `J413`, `J616s` and `Neo`, but the T6041 it targets isn't in the lab, so this is the first run on a J614c/J616c.

- **Method:** the J616c ran `linux-aurora` `7.3.0-1-4.4` (without #4071) in its Hyprland session. Instead of booting a new DTB, `sustainable_power` on `thermal_zone18..21` (`gpu0..3-thermal`) was written through sysfs (root, gone at reboot). `power_allocator` compares `tzp->sustainable_power` with its own copy on every pass and re-estimates its PID constants when it changes, so this is what the DT property does after bind. Load: `vkmark --size 1920x1080` looped for 600 s, `vkmark` installed for the test and removed after. A logger sampled every 2 s: the four GPU zone temperatures, `sustainable_power`, `k_po`/`k_pu`, `cur_state` of the zones' cooling devices (`cpufreq-cpu0`, `-cpu1`, `-cpu9`, the three CPU clusters) and each cluster's `scaling_cur_freq`. Both runs started from about 52 °C.
- **Baseline (`0`):** idle shows `k_po=0 k_pu=0`. At t=92 s, the first pass above 90 °C, the zones estimate `sustainable_power=5694`, `k_po=530`, `k_pu=1060`: 9.106's minimum-OPP sum, now seen live. During the first spike (t=92–112 s, peak 105.2 °C) all three clusters drop to their deepest state within 6 s (`cur_state` 17/6/17; cpu0 and cpu9 at 1.8 GHz, cpu1 at 1.02 GHz) and are back at full clock by t=114 s. A second spike (t=222–232 s, 101.8 °C) throttles to 4.1 GHz. CPU throttled for about 32 s in total.
- **With `48000`:** at t=93 s the zones re-estimate `k_po=4468`, `k_pu=8936`, as 9.106 predicted. The CPU clusters are never throttled (`cur_state` 0 throughout; lowest clocks 4.1/2.59/4.51 GHz, cpufreq's own choice).
- **Comparison (600 s each):**

  | | `0` (estimated `5694`) | `48000` |
  | --- | --- | --- |
  | GPU zone peak / mean | 105.2 / 76.1 °C | 104.4 / 75.7 °C |
  | Time at or above 90 / 101 °C | about 44 / 8 s | about 44 / 6 s |
  | CPU throttled | about 32 s, to 1.8/1.02/1.8 GHz | 0 s |
  | vkmark scores (5 rounds) | 17784–20183 | 17302–19565 |
  | Below the 118 °C critical trip by | about 13 °C | about 14 °C |

- **Reading:** GPU temperatures are the same in both runs; the spikes follow vkmark's scene changes, not the CPU clocks. Under GPU-only load the estimated 5.7 W budget throttles the CPUs hard for no thermal gain, and 48 W stops that. #4071 behaves as intended on the J616c.
- **Not covered:** a long combined CPU and GPU load, the case the 48 W budget matters for. The GPU itself is not a cooling device on these zones, so its peaks above the 101 °C trip are the same with or without #4071.
- **Glitch:** two of about 1,200 temperature reads in the `48000` run came back empty (gpu0 at t=575 s, gpu1 at t=585 s, both at about 70 °C during cool-down). That's a sensor read glitch, not #4071's doing.

### 9.119 Firmware 27.2 opaque-X (`0x4f`) measurement on J616c and T6041 DPMS/sleep resend fix (OMS-95, 2026-12-11)

Measured `omacom/linux-aurora#620` (`carry/4715-fw27-xrgb-offer`, carrying `aurora-silicon/linux#4715` on intake `5a097faf8d8d`) on the J616c (`Mac16,5`, T6041, macOS 27.2 `26B123` firmware, Stage 1 `aura 1.0.0b17`, Stage 2 `aura 1.0.0b18-gbddf4541`) using Scott Jones's prebuilt `linux-aurora 7.3.0.aurora13pr620-1` (`7.3.0-13pr620-1-ARCH`, sha256 `60347986d7556cf6bf76d4db003400ed7d62a760ca6745445138fb694b603c69`):

- **Baseline before `#620` (`linux-aurora 7.3.0.aurora1-4.5`):** `modetest -M apple -p` showed internal `eDP-1` primary plane `35` advertising alpha-only formats (`AB4H AR30 AR24 AB24 NV12 NV16 NV24 P010 P210 P030 P230`, no `XR24`/`XB24`).
- **On `7.3.0-13pr620-1-ARCH`:**
  - **Boot (PASS):** `dmesg | grep "opaque X property"` logged `[    0.893362] apple-dcp 402e00000.dcp: opaque X property 0x4f set` with no `refused`. `modetest -M apple -p` confirmed internal `eDP-1` primary plane `35` offered `XR24` and `XB24` (`AB4H AR30 XR24 AR24 XB24 AB24 NV12 NV16 NV24 P010 P210 P030 P230`). Both the internal display (`eDP-1`, `3456x2234@120Hz`, tested in both 10-bit `ARGB2101010` and 8-bit `XRGB8888` with pure truecolor R/G/B/cyan/white blocks) and an external USB-C display (`DP-2`, `602e00000.dcp`, `2560x1440@59.95Hz`, `ARGB8888`) looked normal, and login/passphrase input worked normally. External `t6041-dcpext` primary planes (`61`, `74`, `87`, `100`) stayed alpha-only and did not emit `opaque X property`, matching `iomfb_v27_opaque_x_id()`'s `panel_identity != NULL` gate.
  - **DPMS off/on gap caught on T6041:** after `hyprctl dispatch 'hl.dsp.dpms("off")'` -> 2 s -> `"on"`, `402e00000.dcp` powered down DISP0 and warm-restarted RTKit (`[  318.730998] apple-dcp 402e00000.dcp: RTKit: Initializing (protocol version 12)`, `IOMFB: power off -> on`), but `opaque X property 0x4f set` did **not** re-fire (`dmesg` retained only the single boot line). In `drivers/gpu/drm/apple/dcp.c`, `dcp_s2r_warm_restart()` and `dcp_s2r_light_running()` call `iomfb_opaque_x_restarted(dcp)`, whereas T6041's wake path (`dcp_t6041_start_internal_hw()` -> `apple_rtkit_power_cycled_return()` -> `dcp_t6041_display_poweron()`, shared by J614c, J616c, J614s, and J616s via `apple,sleep-host-stop`) called `iomfb_v27_idle_cache_reset(dcp)` without calling `iomfb_opaque_x_restarted(dcp)`, leaving `opaque_x_state` stuck at `IOMFB_OPAQUE_X_READY` across DPMS/s2idle/sleep restarts.
  - Posted the J616c hardware report on `omacom/linux-aurora#620`.
- **Upstream fix (`aurora-silicon/linux#5580`, `0d48d02a9a86` on `main` `9339a405c7e7`, mirrored in `patches/linux-t6041-opaque-x-restart.patch`):**
  - Calls `iomfb_opaque_x_restarted(dcp)` alongside `iomfb_v27_idle_cache_reset(dcp)` in `dcp_t6041_start_internal_hw()`, and before `iomfb_pause_presentation(dcp, false)` in `dcp_t6041_stop_dev()`'s `err_unwind` when `!external && powered_off`.
  - Adds KUnit case `dcp_t6041_start_internal_hw_resets_opaque_x` in `drivers/gpu/drm/apple/dcp_t6041_wake_test.c` (`apple-dcp-t6041-wake`: 6/6 passed; full `dcp-display` KUnit suite on `ARCH=arm64 LLVM=1`: 455 passed, 1 skipped, 0 failed).
  - Built exact-head test kernel `linux-aurora 7.3.0.aurora13oms95-1` (`7.3.0-13oms95-1-ARCH`, sha256 `3e082492299eb8cad821243fffb14318b610d2b85adf20ef4a95dd0fd52b4721`, headers `251cb686e56fd5e70139e54a05de5fdfb6273f20a01f5810cb2682d955fe2e07`) natively on the J616c (`~/build/oms95-opaque-x`).
  - Live verification on J616c (`7.3.0-13oms95-1-ARCH`): `eDP-1` primary plane `35` advertises `XR24`/`XB24`, `systemctl --failed` shows `0 loaded units listed.`, and `dmesg | grep "opaque X property"` logs `0x4f set` at boot and after 2/2 consecutive DPMS off/on cycles with no `refused`:
    ```
    [    0.890251] apple-dcp 402e00000.dcp: opaque X property 0x4f set
    [   37.990875] apple-dcp 402e00000.dcp: opaque X property 0x4f set
    [   52.275461] apple-dcp 402e00000.dcp: opaque X property 0x4f set
    ```
  - Opened [aurora-silicon/linux#5580](https://github.com/aurora-silicon/linux/pull/5580) (`fix/t6041-opaque-x-restart` at `0d48d02a9a86`) and cross-linked it on `omacom/linux-aurora#620`.

### 9.120 macOS 27.2 camera parity investigation: ANE MLVNR, AVE MCTF (#5685), uncropped active frame (#5686), lens distortion (#5687), H17 FES auto-adjust + histogram + 1080p60, and PipeWire userspace stack (OMS-100, 2026-12-12)

Root-caused the remaining camera quality gap between Omarchy Linux (`7.3.0-11-1.1-ARCH`, `apple,j616c`, T6041, macOS 27.2 `26B123` firmware, `IMX958`) and native macOS 27.2 on the same MacBook Pro 16-inch M4 Max (`m4-max-16`), verified three open upstream camera PRs at their exact heads, ran two isolated clean-room H17 ISP hardware ablations, produced two minimal zero-`module_param` kernel patches plus a `camera-denoise` board-profile patch, and upgraded the userspace PipeWire + browser stack on `m4-max-16`:

- **Native macOS 27.2 reference vs Linux baseline & ANE MLVNR (`ispane-j616c.afpp`):**
  - Captured a lossless 45-frame `1920x1080` NV12 (`420v`, 30.0 fps) reference clip natively under macOS 27.2 on the same Mac (stored privately outside git): `Y mean=98.9` (`p5..p95 = 29..166`, `clip>=230 = 0.00%`), median temporal noise `Y=0.46 / U=0.00 / V=0.00`, `lap_var=13.3`, dark specks `0`, warm neutral white balance `R/G=1.188, B/G=0.815`.
  - Installed `/usr/lib/firmware/apple/ispane-j616c.afpp` (9,480,576 B, sha256 `7a5d4f27e594b852…`, extracted from macOS 27.2 `26B123` on the same Mac; undo: `sudo rm /usr/lib/firmware/apple/ispane-j616c.afpp`) on `m4-max-16`. Upstream extraction still awaits `omacom/omarchy-pkgs#3141`.
  - Measured `1920x1080` NV12 on `7.3.0-11-1.1-ARCH` in daylight before and after MLVNR:
    - Without `ispane-j616c.afpp` (`gain=755`): `tY=4.54 / tU=1.36 / tV=1.83`, `lap_var=468.6`, dark specks `~4,836`.
    - With `ispane-j616c.afpp` (`ANE endpoint set`, `gain=854`): `tY=0.67 / tU=0.40 / tV=0.46`, `lap_var=52.5`, dark specks `~168`, `R/G=1.032, B/G=0.887` (still cooler/flatter and softer/noisier than native macOS).

- **Exact-head hardware verification of open `aurora-silicon/linux` camera PRs on `m4-max-16`:**
  - **`aurora-silicon/linux#5685` (`14c8b2b89666`, T6041 `26B123` AVE MCTF, build `b1212-155522-c1d0`, jobs `j1212-155521-2251` and `j1212-164238-4a8a`):** both hardware MCTF V4L2 M2M nodes registered cleanly (`/dev/video20` on `283100000.video-codec`, `/dev/video22` on `285100000.video-codec`, sysfs name `apple-ave-mctf`, `VIDIOC_QUERYCAP` card `Apple AVE MCTF`). `aurora-camera-denoise-bench -b ave 1920x1080` (90 frames, `strength=1.00`): `latency_ms p50=9.87, p95=10.42, max=10.60` (~99 fps), `cpu_ms_per_frame=0.39 ms` (`1.2%` CPU at 30 fps vs `9.4%` CPU NEON, 8× lower CPU). On live settled camera frames (`gain=1610, exp=300, 30.6 fps`): `RAW tY=0.70, p90=1.43, lap=33.0` -> `+AVE MCTF tY=0.64, p90=1.30, lap=30.8` (`psnr_y=30.08, psnr_c=46.70, ssim_y=0.9822`), 0 AVE/DART/IOMMU errors. (Note: `m4-max-16` did not come back on reboot out of `j1212-164238-4a8a` and needed a power cycle; `j1212-163756-e611` on the same AVE MCTF code had rebooted cleanly in 36 s.)
  - **`aurora-silicon/linux#5686` (`e1dc7173ca55`, uncropped `3040x2880` active sensor frame, build `b1212-155522-e373`, job `j1212-162527-5874`):** `test-pr5686-uncropped` PASS: `3040x2880` NV12 streamed 45 frames at `31.15 fps` (`sizeimage=13271040`, 64-byte aligned stride `3072`, `597196800` B exact), `1920x1080` NV12 at `29.85 fps`, `camera.isp PASS`, `camera.frames PASS`, 0 ISP/DART errors.
  - **`aurora-silicon/linux#5687` (`808b3ec082d3`, factory `distortion_data` sysfs, build `b1212-155523-3407`, job `j1212-163833-125c`):** **3/3 PASS (`outcome: pass`)** (`boot-health PASS`, `test-pr5687-distortion PASS`, `omarchy-m-test PASS`): `apple-isp 580000000.isp: ch 0: factory distortion data cached (ver 0xc306, 4376 bytes)`, `/sys/devices/platform/580000000.isp/distortion_data` readable (4,376 B, 214 non-zero bytes), `1920x1080` NV12 `29.64 fps`, 0 ISP errors.

- **Clean-room H17 ISP hardware ablations (Round-1 `j1212-163756-e611` and Round-2 `j1212-165407-3e5a`):**
  - Round-1 (`7.3.0-laba697cd3d-9c34`, afternoon light, 27 cases) tested clean-room H17 firmware feature switches individually and cumulatively with zero copied tuning tables. Fourteen individual bits (`SIF_FMT`, `SIFR_HR`, `LTM`, `SEMANTIC`, `CPP`, `CAR`, `TNR_FUSION1`, `TNR_HIGH`, `MBNR_NOCHROMA`, `BODY_FD`, `CHROMA_OFF`, `PREVIEW3`, `AWB_TSTAB`, `AWB_CS`) produced negligible standalone change (`R/G 1.007..1.024, B/G 0.890..0.920, gain 1833..1959`). Enabling `CISP_CMD_CH_FES_OUTPUT_SIZE_AUTO_ADJUST_ENABLE` (`0x0903`) + `CISP_CMD_CH_HISTOGRAM_ENABLE` (`0x0a0f`) immediately snapped white balance warm (`R/G 1.007 -> 1.094`, `B/G 0.902 -> 0.851`), dropped gain (`1912 -> 1681`), lifted shadows (`p5 33 -> 43`), and doubled Laplacian variance (`31.5 -> 57.0` at `0xc0`, `36.2` at `0x80`).
  - Round-1 also caught that `.desk_view = true` fails on T6041 `26B123` (`IO: failed to send OPCODE 0x0a42 ... desk view setup refused: -62`), so `.desk_view` must stay off on `apple_isp_hw_t6041`.
  - Round-2 (`7.3.0-labc72e47d0-9dff`, dusk indoor light, `skip=60` 2 s settle, 22 cases) split `0x0903` (`FES_AUTO`) from `0x0a0f` (`HISTOGRAM`) and measured frame-to-frame noise `dfY` separately from AE drift `tY`:
    - `0x0a0f` alone matched baseline identically (`gain=2377`, `exp=400`, `p5=24`, `dfY=0.70`, `lap=22.7`, `specks=100`).
    - `0x0903` alone drove the entire transformation: lifted shadows (`p5 24 -> 30`), removed the blue cast (`B/G 0.963 -> 0.931`), held exposure at `300` (30 ms), and doubled optical sharpness (`lap 23.3 -> 49.4` at `0xc0`; `15.0 -> 28.8` at `0x80`).
    - Adding `0x0a0f` on top of `0x0903` consistently reduced AE gain by ~108 counts (`2770 -> 2663` at `0xc0`, `2851 -> 2742` at `0x80`) and trimmed temporal variance (`tY 3.01 -> 2.70`).
    - Keeping neutral `0x80` sharpness (`ISP_DEFAULT_SHARPNESS`) instead of boosting to `0xc0` once `0x0903` is active remained sharper than the old `0xc0` baseline (`lap 28.6 vs 23.3`) while cutting `dfY` by 16% (`0.89 -> 0.75`), `p90df` by 19% (`1.55 -> 1.25`), and dark ringing specks by 73% (`815 -> 221`).
    - Chaining hardware AVE MCTF (`aurora-camera-denoise-bench -b ave`) onto the H17 output lowered `dfY 0.75 -> 0.58`, `p90df 1.23 -> 0.83` (-33%), and specks `350 -> 222` (-37%) at `9.85 ms` p50 / `0.38 ms` CPU/frame (`1.2%` CPU at 30 fps) with identical `Y`, `R/G`, and `B/G`.
    - Note on `AWB_RGB_COLORSPACE_SET` (`0x831d`): `isp-v4l2.c` advertises `V4L2_COLORSPACE_REC709` (`BT.709`), so setting Display-P3 (`1`) without changing V4L2 colorimetry would mismatch primaries; left untouched.

- **Clean zero-`module_param` kernel patches & exact-head verification (`j1212-173926-899e`, `j1212-174425-b7a7`):**
  - Exported two independent `git format-patch` commits off `aurora-silicon/linux` `main` (`c68151e69afd`), both passing `scripts/checkpatch.pl --strict` (`0 errors, 0 warnings, 0 checks`), `tools/aurora-fwabi/isp-fw-gen.py --check`, and all `tools/asahi/isp-*.py` host tests (not yet sent upstream):
    - `patches/linux-h17-isp-fes-auto-adjust.patch` (`ff039795719e`): enables `0x0903` before crop setup and non-fatal `0x0a0f` on start for H17 NV12 capture (leaving P010 and legacy untouched), keeps `ISP_DEFAULT_SHARPNESS` (`0x80`) on MLVNR, and updates `isp-cam-test.c` + `tools/asahi/isp-preview-flow-tests.py`.
    - `patches/linux-t6041-isp-fps60.patch` (`8454e1461d19`): sets `.fps60 = true` on `apple_isp_hw_t6041` and updates `MODULE_PARM_DESC(fps60, ...)`.
  - Same-evening apples-to-apples comparison on `m4-max-16` (`1920x1080` NV12, `skip=60`, `count=50`, `exposure_dynamic_framerate=1`, 3 minutes apart in dim room light):

    | Build | Gain | Exp / live fps | `y0->y1` (`p5..p95`) | `tY` | `dfY` / `p90df` | `dfU` / `dfV` | `R/G` / `B/G` | `lap_var` (sharpness) |
    | --- | ---: | --- | --- | ---: | --- | --- | --- | --- |
    | Stock `7.3.0-11-1.1-ARCH` | `2784` | `400` (`25.45 fps`) | `79.0->69.8` (`22..132`) | `3.27` | `0.78` / `1.23` | `0.36` / `0.40` | `0.940` / `0.982` | `22.0` (`0xc0`) |
    | Clean stack `7.3.0-lab5d01a863-bb5c` (`j1212-173926-899e`) | **`2475`** | `400` (`25.44 fps`) | **`81.6->72.9` (`27..134`)** | **`2.65`** | **`0.60` / `0.99`** | **`0.27` / `0.33`** | **`0.986` / `0.944`** | **`25.0` (`0x80`)** |

  - Multi-mode & 60 fps wall-clock verification (`j1212-174425-b7a7`, `test-oms100-clean`: **7/7 PASS**, 0 ISP errors in `dmesg`, `camera.isp PASS`, `camera.frames PASS`, restored cleanly to `7.3.0-11-1.1-ARCH`):
    - `1920x1080` NV12 @ 30 fps (`dyn=0`): `30.12 fps` (`exp=300`, `bytes=155520000/155520000`)
    - `1920x1080` NV12 @ 60 fps (`dyn=0`): **`60.07 fps`** (`exp=100`, `bytes=373248000/373248000`)
    - `1280x720` NV12 @ 60 fps (`dyn=0`): **`59.97 fps`** (`exp=100`, `bytes=124416000/124416000`)
    - `1920x1080` P010 @ 30 fps (`dyn=0`): `30.33 fps` (`bytes=186624000/186624000`)
    - `3040x2880` NV12 @ 30 fps (`dyn=0`): `30.45 fps` (`bytes=398131200/398131200`)
    - Return to `1920x1080` NV12 @ 30 fps (`dyn=1`): `25.82 fps` (`dfY=0.61`, `R/G=0.971, B/G=0.941`, `lap=24.9`).

- **Userspace PipeWire denoise & browser integration on `m4-max-16`:**
  - Upgraded `aurora-camera-denoise` from `0.1.0-9` (backup `/var/backups/aurora-camera-denoise-0.1.0-9.tar.zst`) to `0.1.0-14` from Aurora's official testing repo (sha256 `8547997ab29d2c154b5baaa50e356449d7ea08a73fffe8003b356298e9181a2f`). Logs switched from `board (no board data), enter gain >= 0` to `board sensor:imx958-uw, enter gain >= 3584, exit < 2816, noise 7.00/5.00`, and `wpctl status` now exposes a single PipeWire source (`MacBook Pro Camera`) with the raw V4L2 node hidden.
  - Enabled `WebRtcPipeWireCamera` in `/home/clempe/.config/{brave,chrome,chromium}-flags.conf` (`.bak-oms100` backups preserved) so Chromium-family browsers route WebRTC capture through PipeWire (`aurora-camera-denoise`) instead of raw V4L2.
  - Exported `patches/camera-denoise-j616c-j614c-boards.patch` against `aurora-silicon/camera-denoise` `3e9afc4` (`tests/test_config.c` PASS) and added read-only verifier `tools/j616c-camera-parity-check.sh` (5/5 offline tests PASS; 13/13 required checks PASS live on `m4-max-16`).


### 9.121 Retraction of `0x0903` FES auto-adjust and deep low-light camera parity root-cause analysis on J616c (OMS-100, 2026-12-12)

Live evening visual comparison on `m4-max-16` (low-light room, black garment, direct comparison against macOS 27.2 QuickTime on the same Mac) invalidated 9.120's `0x0903` FES auto-adjust patch and drove a systematic 38-case ISP + AVE MCTF + PipeWire root-cause probe (`7.3.0-laba62f4a0c-0d4f`, cached artifact `8a7e1f9714b927d6bee8466f7939042cd17707d6a129ebee62014618e845d7c7`, jobs `j1212-204913-0954` and `j1212-205631-2bb0`):

- **Retraction of `patches/linux-h17-isp-fes-auto-adjust.patch` (`0x0903`):**
  - On live low-light camera viewing, enabling `CISP_CMD_CH_FES_OUTPUT_SIZE_AUTO_ADJUST_ENABLE` (`0x0903`) introduced a 10-pixel vertical red artifact stripe on the right edge (`V=233`), milky highlight washout, and a ~10× increase in shadow histogram combing. Removed `patches/linux-h17-isp-fes-auto-adjust.patch` from this repo; pure `aurora-silicon/linux#5685` (`14c8b2b89666`, artifact `2a54a8a119a62bb76b6c8e14adbce6ac0d867f2696d084660ae6267d0bd674de`) remains the clean baseline.
- **Confirmed healthy ISP stages on J616c (`7.3.0-laba62f4a0c-0d4f`, settled 140–180 frames in dim indoor light, `exp=29986 us` at 50 Hz / `33322 us` at 60 Hz):**
  - **ISP TNR + ANE MLVNR (`ispane-j616c.afpp`):** turning TNR off without MLVNR increases dark frame-to-frame diff 4× (`dDk 2.65 -> 10.78`); enabling MLVNR on top of TNR cuts midtone noise 10.7× (`dMd 8.11 -> 0.76`), dark noise 3.7× (`dDk 2.71 -> 0.74`), and chroma temporal noise 7× (`dTU 1.488 -> 0.214`, `dTV 1.734 -> 0.228`), while converging to the same settled exposure/tone (`Y=104.2` vs `103.1`, `p5=42` vs `42`, `p95=148` vs `149`; earlier frame-40 brightness differences were AE/LTM convergence overshoot).
  - **LTM (`0x2004` / `0x200a`):** LTM is already enabled by default (`mode=1, gamma=0`); `mode=0` crushes output flat (`Y 119.6 -> 81.5`, `span 116 -> 60`), while `gamma=2` deepens shadows (`p5 42 -> 27`) at the cost of darkening the entire frame (`Y 104.2 -> 62.9`).
  - **Null ISP switches in dim light:** `MBNR` (`off`/`bypass`/`enableChroma=0`), `TNR HIGH` + `band0` modulation (threshold `30720` > `15200` gain), `CNR off`, `SIFR=0`, `YCCHISTOGRAM_ENABLE`, `LSC_STRENGTH_SET (-1.0)`, `CAMERA_CONTROL (3=1, 4=0)`, `PREVIEW_FRAME_RATE_SET` + `AE_INTEGRATION_TABLE_SET`, early `FD` start, `KNOB_MANUAL_CONTROL_DISABLE` (`0x0a14`), skipping `isp_setfile_unit_shading` / `isp_setfile_snf_radial`, fixed `15 fps` (`vFrSz=12390` still held `29986 us` exposure), and `3040x2880` (`stride=3072`) crop/2×2 downscale all produced equivalent settled dark-room output.
  - **`AWB_RGB_COLORSPACE_SET` (`0x831d`):** `cs=1` narrowed overall `Cr`/`V` std by ~21% (`2.4 -> 1.9`) and `dTV` by 21% (`0.228 -> 0.179`) — consistent with Display P3 primaries vs Rec.709 (`V4L2_COLORSPACE_REC709`), so `cs=0` (default) remains correct for Rec.709 output.
  - **`LCE_KNOB_SET` (`0x0a40`):** not a single `u32` scalar (sending `val=128` via `cmd_ch_u32` timed out ISP IPC with `-62` `-ETIME`).
  - **`ISP_MLVNR_SHARPNESS` (`0xc0` vs `0x80`):** keeping `0xc0` (192) amplifies dark residual temporal jitter by +38% vs neutral `0x80` (128) (`dkT 0.95 -> 0.69`, `dDk 0.96 -> 0.81`, `sp 1.12 -> 0.87`).
- **Root Cause 1 — Non-recursive 4-frame AVE MCTF (`#5685`) leaves ±1 LSB boiling, slow fog, and chroma flicker:**
  - Direct `/dev/video21` (scaler) -> `/dev/video14` (`Apple AVE MCTF`) -> `/dev/video21` sweeps confirmed `#5685` works cleanly on T6041 `26B123` (zero DMA faults; on synthetic static `sigma=12` Gaussian noise, `strength=24, level=-1` cuts noise 63% from `sd=11.49/dT=12.99` to `sd=4.37/dT=4.77`, while `level > 24` falls back near passthrough).
  - However, `#5685` uses the VideoToolbox 4-frame non-recursive FIR session (`delta POCs -1..-4`, slot 1 output never fed back as history). On settled post-MLVNR dark ISP frames (`dDk=0.775, dMd=0.809, d5=0.992, d15=1.169`), even **two chained passes** of `AVE MCTF` wipe out `>=2 LSB` spikes (`4.3% -> 0.2%`) but leave `45%–52%` of static dark pixels toggling `±1 LSB` every frame (`eq1=0.554`, sampled dark pixels 16/16 frames identical to raw ISP), barely touch slow 5–15 frame drift (`d5 0.992 -> 0.873`, `d15 1.169 -> 1.069`), and perform `0%` chroma temporal reduction (`dTU 0.226 -> 0.226`, `dTV 0.250 -> 0.249`).
  - By contrast, static dark tiles in the macOS 27.2 reference (`raw.nv12`, where `BWTemporalFilterNode` runs with `lowLightBandingMitigationEnabled`) lock `97.3%–98.9%` of pixels at `0` frame-to-frame diff (`d1=0.011..0.027`, `d5=0.059..0.125`, chroma `~0.01`) while keeping full sharpness (`sp=1.16..1.31`).
- **Root Cause 2 — H17 `V4L2_CID_GAIN` 8× under-report and `aurora-camera-denoise` double-ML-denoise trap:**
  - Hex dumps of H17 `meta sec3` (`off=0x1874`) on J616c decoded `+0x00` (`u32`) exposure us (`29986`), `+0x04` (`u16`) sensor analog gain Q8 (`aGain`, saturates at `+0x3c = 0x0800 = 8.0×`), `+0x06` (`u16`) overflow digital gain Q8 (`dGain`, `0x0104` in moderate light, `0x0794` in dim evening), and `+0x08` (`u16`) ISP gain Q8 (`0x0100`).
  - `isp_meta_read_exposure()` in `drivers/media/platform/apple/isp/isp-v4l2.c` currently reads `+0x06` alone (`1861..1940`), under-reporting total sensor gain `((u64)aGain * dGain) >> 8` (`14,288..15,520`, verified with `hr_total_gain=1`) by up to 8× once `aGain` saturates.
  - Live PipeWire testing on `m4-max-16` revealed a critical interaction: `aurora-camera-denoise`'s `[sensor:imx958-uw]` profile sets `enter-gain = 3584` to launch its half-resolution `h16g-960x540` ANE UNet (trained on MacBook Neo without ISP MLVNR). When triggered on top of J616c's active ISP ANE MLVNR (`mode = on`), `ave_plus_ane` halves spatial sharpness (`sp 0.92 -> 0.45`) and nearly doubles histogram combing (`cAll 0.019 -> 0.031`). Fixing `isp-v4l2.c`'s gain report therefore requires coordinating with `aurora-camera-denoise` so boards running native ISP ANE MLVNR do not stack `h16g-960x540` on top. Likewise, `aurora-camera-denoise`'s `cpu` backend (`denoise_cpu.c`) achieves strong temporal lock (`dDk=0.11, dMd=0.07, dTU=0.042`) via its 12-bit recursive history, but its unconditional `tfloor` in `pass_spatial_y` blurs static scenes down to `sp=0.33`.
- **Root Cause 3 — Black-shirt contour bands and lifted shadow floor:**
  - After MLVNR removes high-frequency sensor grain, 8-bit `NV12` shadows quantize into flat plateaus (`cSh=0.037`) whose `±1` LSB edges crawl frame-to-frame; in addition, settled Linux dim-room frames sit higher in the shadows (`p5=41..42, p50=99..104, p95=144..148, span=103..106`) than native macOS (`p5=29, p50=103, p95=166, span=137`). In a blind A/B/C viewing test on `eDP-1`, lowering the shadow floor (Option B, `range=0` decoded as limited) made the black-shirt contour layers disappear visually while `mpv --deband` on lifted `range=1` (Option C) did not (though Option B itself is unshippable because it clips highlights `236..255` and crushes `0..15`).
- **Clean-room post-MCTF stabilizer prototype verified offline on `m4-max-16` (pending live visual A/B/C):**
  - Chaining a 4-thread zero-blur 12-bit (`8.4` fixed-point) motion-adaptive recursive temporal stabilizer (3×3 `|d|` + 5×5 `|sum d|` motion reset, zero spatial blur) with static 64×64 Interleaved Gradient Noise (IGN) sub-LSB dithering after `#5685` AVE MCTF (`~6.2 ms/frame` at 1080p NV12) improved settled dim-room captures from `dDk=0.598, dMd=0.593, d5=0.859, dTU=0.215, dTV=0.240, eq1=0.542` to **`dDk=0.173` (3.5×), `dMd=0.108` (5.5×), `d5=0.383` (2.2×), `dTU=0.039 / dTV=0.044` (5.5×), `eq1=0.895`**, with zero ghosting on a synthetic moving dark-on-dark test (`Y=38` block crossing `Y=28` background at 12 px/frame). Adding a smooth 12-bit shadow-toe curve (`Y=16 -> 16.0`, `Y=42 -> 35.1`, `Y>=120` identity, zero highlight clipping or black crushing) deepened `p5 41 -> 34` (`span 103 -> 110`). Staged `/tmp/oms100-abc-live.sh` on the held probe kernel for live visual A/B/C comparison when Allan returns.

### 9.122 Hypervisor-guided H17 ISP parity, live visual sign-off, and clean upstream-ready kernel series (OMS-100, 2026-12-13)

After live visual comparison against native macOS 27.2 showed the userspace stabilizer alone still did not match macOS's warm skin tone, highlight rolloff under direct lighting, and clean shadows, we booted macOS 27.2 (`26B123`) as a 16-core `FEAT_NV2` guest under `aura` (`SPTM_VIRT=1 AURACTL=1 LAB_PROXY=1`), traced the hardware ISP and AVE command rings over `auractl-dcc`, cleanly restored Full Security + FileVault + Omarchy (removing `/boot/efi/aura-boot-lab.macho`), documented the reproducible workflow in `docs/sptm-virt-j616c-runbook.md` (with all extracted guest blobs and traces kept privately outside git), isolated every pipeline delta on `m4-max-16`, obtained visual sign-off against native macOS 27.2 in both natural light and direct overhead lighting, and distilled the result into a clean, zero-knob upstream-ready kernel series:

- **What the hardware command comparison and targeted ablations proved:**
  - **Right-edge UV stripe root-caused strictly to `0x0903` (`CISP_CMD_CH_FES_OUTPUT_SIZE_AUTO_ADJUST_ENABLE`) on cropped output:** isolated ablation (`j1213-123546-23d1`, build `b1213-123546-1b69`) showed toggling `0x0903` alone drove right-edge chroma error from `edgeUV=5.2/2.5` to `39.6/23.9`, while streaming full uncropped `3040x2880` with `0x0903` enabled (`j1213-125509-e4da`) produced `edgeUV=1.6/1.0`. macOS streams uncropped `3040x2880` safely with `0x0903`; Linux V4L2 apps stream cropped `1920x1080` and must keep `0x0903` off.
  - **MLVNR `enter_gain=0` must remain always-on when ANE is up:** gating ISP MLVNR at `enter_gain=3584` (`j1213-125509-e4da`, `05_parity_m1_pw_ave`) caused heavy grain (`dY=1.385, eq0=24.0%`) on Linux `1920x1080` + AVE MCTF, confirming Linux should keep `enter_gain=0` whenever the ANE endpoint is active.
  - **Missing H17 ISP configuration across three layers drove the visual gap:**
    1. *Noise reduction, sharpening, and MBNR:* keeping neutral `0x80` sharpness (`ISP_DEFAULT_SHARPNESS`) with MLVNR (instead of `0xc0`), sending RNF (`0x0a3d`, `0x14` B), sharpness (`0x0a09=0x80`), and LCE (`0x0a40`, `0x14` B) inside manual knob control (`0x0a13`/`0x0a14`), enabling MBNR (`0x0a3a` with `enable_chroma=0`, `0x0a3b` `0x20`-byte neutral config) with YCC histogram disable (`0x0a38`) and backend lookahead (`0x0a15`, `0x2c` B), and enabling H17 TNR (`0xc100` `unk_10=1` + `0xc120=1`).
    2. *Tone mapping, highlight recovery, and semantic AWB:* LTM gamma (`0x200a=0`) and mode (`0x2004=1`), HDRC disable (`0x0a48=0`), Rec.709 AWB RGB colorspace (`0x831d=0`), CAR (`0x0164=1`), ANE-gated semantic video (`0x0b17=1`) and semantic AWB (`0x0b18=1`, skipped in Desk View), CPP (`0x0a4b=1`), auto LSC strength (`0x0a4c=0xbf800000`), 30 fps highlight recovery (`0x1008(1)`, `0x1005(0,1)`, `0x1007(0)`, `0x1006(0)`), AWB temporal stabilizer (`0x8327=1`), stats controls (`0x0411=1`/`0x040f=1`), and post-start histogram (`0x0a0f=1`).
    3. *Face/body detection and face-aware AE:* H17 AE gain cap (`0x020c=0x6000`), integration table (`0x0240=4`, `0xd4` B), FD scene metering (`0x820e`), metering mode 3 (`0x8206=3`), exposure bias (`0x0204`), stability (`16/8`), 2-way speed (`0x0243=0x1c1c`), `0x0255=1`, `0x0242(1, 0x7a120)`, post-start `0x820e`/`0x8206` refresh, body detection (`0x5006=1`, `0x0249=1`), and face detection lifecycle (`0x0d03(10,0,1)`, `0x0d05=1`, pre-start `0x0d00` `0xc` B, stop-capture `0x0d01` + `0x0d04` `0xc` B). Because skin-tone semantic AWB and face-weighted AE engage when a subject is in frame, empty-room runs alone could not reveal their full effect.

- **Live hardware ablation and visual parity sign-off on `m4-max-16`:**
  - Subject-in-frame ablation (`j1213-125509-e4da`): pairing the full H17 ISP configuration (`[B]`) with `aurora-camera-denoise` hardware `Apple AVE MCTF` (`temporal ave, low light ane`) cut static wall temporal noise **36%** vs stock (`dY 0.215 -> 0.138`, `eq0 79.2% -> 86.2%`, `le1 = 100.0%`), aligned white balance (`U 124.0 -> 125.0, V 128.8 -> 128.5`, matching native macOS daytime `125.5 / 128.9`), lifted face brightness (`137.6 -> 140.6`) and dark shirt detail, with clean right edge (`edgeUV 5.1/1.7`).
  - Live interactive 30.00 fps Wayland preview (`videoconvert ! waylandsink sync=false`, 0 dropped frames, 60 scaler IRQs/s through hardware AVE MCTF; `j1213-131917-355d`) followed by matched natural-light and direct-overhead-lights-on snapshots on both Omarchy Linux (`[B]`) and native macOS 27.2 (kept privately outside git): confirmed matching skin warmth, overhead glare rolloff, and deep blacks, with lower spatial noise under direct lighting (`wall/shirt hf 0.61/0.37` vs macOS `0.75/0.89`). Allan signed off on `[B]` as visual parity.

- **Clean upstream-ready kernel commit series & final hardware verification:**
  - Stripped all temporary debug `module_param`s on `allanclempe/linux` (`oms100-hr-ae`, head `6cf62bb85d907416c26a2badac8647279fb32c09` above `aurora-silicon/linux` `main` `c68151e69afd`): `#5685` AVE MCTF (`381cfb88df6c`) + `linux-t6041-isp-fps60.patch` (`60be22c71fbe`) + 3 standalone clean-room H17 ISP parity commits (`d3409dc858fb`, `7a645660519f`, `6cf62bb85d90`), exported as `patches/linux-h17-isp-camera-parity.patch` (verified `git am` directly onto `c68151e69afd` and stacked with `linux-t6041-isp-fps60.patch`). Optional newer H17 commands warn non-fatally on rejection so older H17 firmware revisions keep working; legacy (`!h17`) and `P010` paths are untouched.
  - **Static & unit verification:** `scripts/checkpatch.pl --strict` **0 errors, 0 warnings, 0 checks** on all 5 commits; `ARCH=arm64 LLVM=1 W=1` **0 warnings**; `kunit.py` arm64 LLVM builds clean for both ISP and AVE; UML KUnit (`CONFIG_RANDSTRUCT_NONE=y`) `apple-isp-camera` **41/41 PASS** (`apple-isp-ane` 3/3, `apple-isp-hw` 6/6, `apple-isp-sharedmalloc` 9/9, `apple-isp-v4l2` 17/17, `apple-isp-ipc-layout` 6/6; only 2 UML-only `NO_IOMEM` DAPF cases); all 6 `tools/asahi/{ave-pm,ave-probe-pm,isp-preview-flow,isp-preview,isp-privacy-owner,isp}-tests.py` PASS.
  - **Final clean hardware boot on `m4-max-16` (`j1213-143351-0bce`, build `b1213-143351-4334`, `7.3.0-lab6cf62bb8-729a`):**
    - `ISP module params`: only `fps60` (zero temporary debug knobs); both `apple-ave-mctf` nodes registered (`/dev/video14`, `/dev/video20`); `ANE endpoint set`, `isp_2224_01XX.dat`, and `per-module LSC 19x17 (8-bit)` active.
    - `test-final-clean` **PASS**: raw `1080p30` (`29.92 fps`, `edgeUV=1.1/1.0`), raw `1080p60 -> 1080p30` (`60.11 fps`, `edgeUV=5.2/4.6`, clean return to `30.000 fps`), and PipeWire `aurora_camera_denoise` hardware AVE MCTF (`283100000.video-codec` `+558` IRQs, `521000000.scaler` `+182` IRQs across 90 frames, `Y=107.6, p5/50/95=33/118/182, clip=0.00%, dY=0.483, eq0=54.1%, le1=98.1%, dU=0.347, dV=0.294, edgeUV=1.2/1.4`), with **0 ISP/AVE/ANE warnings or errors** in `dmesg`.
    - `omarchy-m-test`: `PASS` on `camera.isp`, `camera.frames`, `ane.enabled`, `engines.ane`, and `benchmark.h264-encode` (`202 fps`); machine rebooted cleanly back to known-good `7.3.0-11-1.1-ARCH`.
  - **Upstream status (`2026-12-13`):**
    - Opened and **merged** [aurora-silicon/linux#6002](https://github.com/aurora-silicon/linux/pull/6002) (`a2231751fc1b`, `feat/t6041-isp-fps60`, exact head `8be51d807b34` on `main` `60bfc2d08a87`, exact-head J616c run `j1213-150538-44f8`: `59.63 fps` 1080p60, `60.08 fps` 720p60, `29.95 fps` 1080p30, `ANE endpoint set`, `0` ISP errors; approved by `RyanTheTide` and `DjDeveloperr`).
    - `aurora-silicon/camera-denoise#31` merged (2026-12-12) with generic `[of:apple,center-stage]` DT pre-probe fallback (explicitly covering J614c/J616c), superseding `patches/camera-denoise-j616c-j614c-boards.patch`; `aurora-silicon/linux#5686` and `#5687` also merged into `main`.
    - Scrubbed the H17 ISP parity series on `main` (`efaeacb1b225`) to satisfy Aurora's provenance policy and `#5688`'s review feedback: dropped `0x0a15` (`be_lasetting`, measured ~0 difference in `j1213-122914-5893`) and unnamed opcodes (`0x040f`, `0x0411`, `0x0242`, `0x0255`), replaced raw `mbnr_cfg` words with named `band_weights[10]=0x80` and `band_enable[5]=1`, started face detection (`0x0d00`) after privacy approval and before `CH_START` with full unwind on `CH_START` failure, and added `isp_test_h17_ae_and_lifecycle` (including failed `CH_START` unwind) and `isp_test_h17_p010_and_legacy_unchanged`. Verified at exact head `7b8b1e61a713` (`checkpatch --strict` 0/0/0, `ARCH=arm64 LLVM=1 W=1 KCFLAGS="-Werror"` 0 warnings, `run-host-tests.py --only isp` 45/45, UML KUnit `apple-isp-camera` 43/43, J616c run `j1213-163253-87c4`: 2 raw 1080p30 start/stop cycles, 1080p60 at `60.10 fps` -> 1080p30, PipeWire `dY=0.157, eq0=84.3%, le1=100.0%, dU=0.046, dV=0.052, edgeUV=0.7/0.7`, `0` ISP/ANE warnings or errors), refreshed `patches/linux-h17-isp-camera-parity.patch`, and opened [aurora-silicon/linux#6007](https://github.com/aurora-silicon/linux/pull/6007) (relating to `#5688`). Kept `m4-max-16` lease held as requested.

### 9.124 Limine UKI rebuilds on modprobe.d, udevd, and cryptsetup updates (OMS-102, 2026-12-16)

On Limine-booted Apple Silicon Macs ([omacom/omarchy-pkgs#2196](https://github.com/omacom/omarchy-pkgs/issues/2196)), `limine-mkinitcpio-hook` installs two PostTransaction initramfs hooks: `90-mkinitcpio-apple-install.hook` (from mkinitcpio 42's `mkinitcpio-install.hook`) rebuilds `/boot/initramfs-*.img`, while `/etc/pacman.d/hooks/90-mkinitcpio-install.hook` (from upstream `limine-entry-tool`) triggers `limine-mkinitcpio-install` to rebuild the Limine UKI on the ESP. Upstream `limine-entry-tool` `1.41.0` stops its first `[Trigger]` block at `usr/bin/lvm` and misses seven first-block `Path` targets that mkinitcpio 42 watches (`usr/lib/systemd/systemd-udevd`, `usr/bin/mdadm`, `usr/bin/pdata_tools`, `usr/lib/libcryptsetup.so`, `usr/lib/libp11-kit.so`, `usr/lib/libpcsclite.so`, `usr/lib/modprobe.d/`). Confirmed in `limine-entry-tool` `1.41.0`'s `limine-mkinitcpio-install` (`collect_kernels()`) that any path target outside `usr/lib/modules/*` sets `rebuild_all=true` and rebuilds every kernel's UKI. An earlier draft PR ([omacom/omarchy-pkgs#2324](https://github.com/omacom/omarchy-pkgs/pull/2324)) remained stuck at `pkgrel=2`, hardcoded the targets, failed `tests/limine-mkinitcpio-hook.sh`'s hook diff check, and lacked hardware validation.

- **Fix (`patches/omarchy-pkgs-limine-uki-hook-targets.patch`, against `omacom/omarchy-pkgs` `07d329e520d9`):**
  - `pkgbuilds/limine-mkinitcpio-hook/PKGBUILD`: adds `_sync_mkinitcpio_targets()` under `if [[ $CARCH == aarch64 ]]` after `_device_tree_targets()`, dynamically syncing all first-block `Path` targets from `mkinitcpio-install.hook` (excluding `vmlinuz`) into `90-mkinitcpio-install.hook`, keeping `boot/dtbs/*` and `usr/lib/systemd/boot/hwids/*` immediately after `usr/lib/firmware/*`, asserting each synced target appears exactly once and `vmlinuz` does not appear, and bumping `pkgrel` (`2 -> 3`). `x86_64` remains byte-for-byte unchanged.
  - `tests/limine-mkinitcpio-hook.sh`: checks the synced target set on `aarch64`, keeps `x86_64` unchanged, updates `modprobe` expectations for `aarch64`, and adds transaction replay cases for `modprobe.d` Install/Remove, `systemd-udevd`, `libcryptsetup.so`, `libp11-kit.so`, and `mdadm`.
  - **Offline verification:** `bash tests/limine-mkinitcpio-hook.sh` **10/10 PASS** in default fixture mode and **10/10 PASS** with `LIMINE_ENTRY_TOOL_SRC` pointed at a real `limine-entry-tool` tag `1.41.0` checkout (`shellcheck` clean).
- **Live hardware verification on `m1-pro` (`apple,j314s`, `7.3.0-14-1-ARCH`, Limine active, ESP 224 MiB free):**
  - Built a harmless comment-only `oms102-modprobe-probe 1.0-1` package owning `/usr/lib/modprobe.d/oms102-probe.conf` and built the patched `limine-mkinitcpio-hook 1.41.0-3` `aarch64` package natively with `makepkg`. Pre-test UKI `/boot/efi/EFI/Linux/omarchy_linux-aurora.efi` sha256: `143d9b05a4fd2c76a1b69609aad1d16290e91eae92ee943fff976ba3e24b6e21` (backed up before testing).
  - **Red test (stock `limine-mkinitcpio-hook 1.41.0-2`):** installing `oms102-modprobe-probe` ran only `90-mkinitcpio-apple-install.hook` (`Updating linux initcpios under /boot (Apple Silicon)...`), updating `/boot/initramfs-linux-aurora.img` (`ff5201fc...` -> `c34add35...`, containing `usr/lib/modprobe.d/oms102-probe.conf`), while `90-mkinitcpio-install.hook` did not run, UKI sha256 stayed `143d9b05a4fd2c76a1b69609aad1d16290e91eae92ee943fff976ba3e24b6e21`, and `objcopy --only-section=.initrd` + `lsinitcpio` confirmed `oms102-probe` was absent from the UKI.
  - **Green test (patched `limine-mkinitcpio-hook 1.41.0-3`):** installing `oms102-modprobe-probe` ran both `90-mkinitcpio-apple-install.hook` and `90-mkinitcpio-install.hook` in order, rebuilding the UKI to sha256 `7ffda8a8eb90aea3273697dfcb40fab6438d44a33cb20e605fcc427111130059` with `usr/lib/modprobe.d/oms102-probe.conf` present in `.initrd` (`lsinitcpio`). Removing `oms102-modprobe-probe` ran both hooks in order again, removing `oms102-probe` from `.initrd` and restoring the UKI bit-for-bit to `143d9b05a4fd2c76a1b69609aad1d16290e91eae92ee943fff976ba3e24b6e21`.
  - **Clean revert:** reinstalled cached stock `limine-mkinitcpio-hook 1.41.0-2`, verified `cmp -s` matched the pre-test UKI backup byte-for-byte (`143d9b05a4fd2c76a1b69609aad1d16290e91eae92ee943fff976ba3e24b6e21`), and removed all temporary probe/build/backup files.

### 9.125 M1 iMac speakersafetyd skips incomplete profiles without crash-looping (OMS-103, 2026-12-16)

On M1 iMacs (`apple,j456` and `apple,j457`, [omacom/omarchy#22520](https://github.com/omacom/omarchy/issues/22520)), `speakersafetyd` 3.0.0 ships `/usr/share/speakersafetyd/apple/j456.conf` and `j457.conf` with `# NO VISENSE! TODO` and no `visense_pcm` key under `[Globals]`. Because `omarchy-mac/lib/speaker-safety-profile` previously accepted any existing `$profiles/$maker/$model.conf`, systemd launched `speakersafetyd.service` on boot and the daemon panicked (`Globals/visense_pcm: Missing key`) in a crash-loop until `start-limit-hit` while speakers stayed locked by the kernel anyway.

- **Fix (`patches/omarchy-mac-pkgs-speakersafetyd-visense-check.patch`, against `omacom/omarchy-mac-pkgs` `40841a48f508`):**
  - `omarchy-mac/lib/speaker-safety-profile`: after confirming `$profiles/$maker/$model.conf` exists and is readable (logging a distinct `unreadable profile` message if `-f` holds but `-r` fails), parses the INI file in pure Bash (`profile_has_visense_pcm()`) to require a valid non-negative integer `visense_pcm` under `[Globals]` (case-sensitive section/key matching `speakersafetyd`'s `Ini::new_cs()` and `parse_int::<usize>`, stripping `#` and `;` full-line and inline comments, last-key-wins, handling `=` and `:` separators, optional whitespace, CRLF, and missing trailing newline). When missing or invalid, prints one clear stderr line (`speaker-safety-profile: skipping <path>: missing [Globals]/visense_pcm; speakers remain locked by kernel`) and exits `1` so systemd skips `speakersafetyd.service` cleanly and `speaker-protection-select` never runs; avoids hard-coding `j456`/`j457` so M1 iMacs auto-recover once upstream completes the profile (`omarchy-mac-pkgs#86`).
  - `omarchy-mac/vendor/systemd/system/speakersafetyd.service.d/50-omarchy-mac-profile.conf` and `omarchy-mac/README.md`: updated to reflect the loadable-profile check and reference `omarchy-mac-pkgs#86`.
  - `omarchy-mac/test/speaker-safety-test.sh`: updated existing fixtures to include `[Globals]` + `visense_pcm = 2`, added `j456`/`j457` fixtures matching the shipped profiles plus INI parser edge cases (commented `#`/`;` keys, wrong section, empty value, empty file, wrong-case `[GLOBALS]`/`VISENSE_PCM`, inline-comment-only and non-integer values, duplicate last-key-wins overrides, unreadable profile, `:` separator, inline comments on headers/values, CRLF, missing trailing newline, extra whitespace), and added a section-aware corpus check (with explicit `if`/`else` and no silent skips) when `/usr/share/speakersafetyd/apple/` is present.
  - **Offline verification:** `bash omarchy-mac/test/speaker-safety-test.sh` (9/9 assertions), `bash omarchy-mac/test/systemd-test.sh`, `bash omarchy-mac/test/all` (100% PASS), `.github/scripts/check-scope`, and `.github/scripts/check-architecture-gates` all passed cleanly.
- **Read-only live lab verification across 5 Macs and all 26 shipped profiles:**
  - Ran the patched `speaker-safety-profile` from `/tmp` (without modifying system packages or stopping `speakersafetyd`, cleaning up `/tmp/oms103*` on exit) against live `/proc/device-tree` and `/usr/share/speakersafetyd` on five Apple Silicon Macs, comparing exit codes with installed `/usr/lib/omarchy-mac/speaker-safety-profile`:
    - `apple,j313` (M1 Air): `orig_rc=0`, `new_rc=0` (empty stderr)
    - `apple,j314s` (M1 Pro): `orig_rc=0`, `new_rc=0` (empty stderr)
    - `apple,j604` (M4 MBP 14"): `orig_rc=0`, `new_rc=0` (empty stderr)
    - `apple,j700` (MacBook Neo, no profile): `orig_rc=1`, `new_rc=1` (empty stderr)
    - `apple,j616c` (M4 Max MBP 16"): `orig_rc=0`, `new_rc=0` (empty stderr)
  - Corpus sweep on `apple,j314s` across all 26 shipped profiles in `/usr/share/speakersafetyd/apple/*.conf` via `OMARCHY_MAC_SPEAKER_TREE`: `24/26` passed (`rc=0`, empty stderr) and only `j456.conf` and `j457.conf` were rejected (`rc=1`, single stderr line `missing [Globals]/visense_pcm; speakers remain locked by kernel`).

### 9.126 Default GSK_RENDERER=gl on Apple Silicon to avoid GTK4 Vulkan swapchain crashes (OMS-104, 2026-12-16)

GTK4 apps (Gliff, Strata, Nautilus, Papers, omamail; [omacom/omarchy#17932](https://github.com/omacom/omarchy/issues/17932)) segfault with `si_addr=0x2d8` on Apple Silicon when Mesa's Honeykrisp Vulkan driver rejects `vkCreateSwapchainKHR` with `VK_ERROR_OUT_OF_DEVICE_MEMORY` under memory pressure and GTK 4.24 calls `vkAcquireNextImageKHR(VK_NULL_HANDLE)`.

- **Fix (`patches/omarchy-apple-gsk-renderer-gl.patch`, against `omacom/omarchy` `58d480eb77e8`):**
  - `default/hypr/apple.lua` (sibling to `default/hypr/nvidia.lua`, required from `default/hypr/envs.lua`): detects Apple Silicon via `o.shell_succeeds(o.shell_quote(paths.omarchy_path .. "/bin/omarchy-hw-aarch64-apple"))` (matching `default/hypr/wide-gamut.lua` and upstream `AGENTS.md`), and calls `hl.env("GSK_RENDERER", "gl")` unconditionally (matching `default/hypr/nvidia.lua`), with a comment gating removal on a fixed `gtk4` release. User overrides live in `~/.config/hypr/hyprland.lua` (`hl.env("GSK_RENDERER", "vulkan")`, loaded after `default.hypr.omarchy`), and removing the override restores `gl` cleanly on reload.
  - `bin/omarchy-system-session` verified unchanged by code inspection: `cmd_finalize()` already runs `dbus-update-activation-environment --systemd --all`, propagating Hyprland's environment variables to `systemd --user` and D-Bus activation.
  - **Offline verification:** `test/shell.d/hyprland-default-config-test.sh` (including the new `apple.lua` / `envs.lua` assertions for Apple Silicon unset/empty/pre-set `vulkan` all resolving to `gl`, and non-Apple hardware) and `test/shell.d/hyprland-monitor-settings-test.sh` both passed cleanly.
  - **Upstream drafts:** `docs/upstream/oms-104/` holds the review-before-filing drafts for the driver-independent GNOME GTK bug report (`01-gnome-gtk-vulkan-swapchain-oom-crash.md`, to file first) and the `omacom/omarchy` PR description (`02-omarchy-apple-gsk-renderer-gl.md`).
- **Deterministic live hardware verification across 3 Apple Silicon Macs (CLI `GSK_RENDERER` runs, all cleaned up on exit):**
  - Tested on `apple,j313` (M1 Air, `7.3.0-14-1-ARCH`, `gtk4 1:4.24.2-1`, `mesa-aurora`/`vulkan-aurora 27.0.0_devel.20261211`, `eDP-1` 2560×1600 scale 2 `edid`), `apple,j314s` (M1 Pro, `7.3.0-14-1-ARCH`, `gtk4 1:4.24.2-1`, `mesa-aurora`/`vulkan-aurora 27.0.0_devel.20261211`, `eDP-1` 3024×1964 scale 2 `edid` + `HDMI-A-1` 3840×2160 scale 1 `edid`), and `apple,j616c` (M4 Max, `7.3.0-11-1.1-ARCH`, `gtk4 1:4.24.2-1`, `mesa-aurora`/`vulkan-aurora 26.3.0_devel.20261201`, `eDP-1` 3456×2234 scale 2 `edid`) against live Hyprland Wayland sessions with `/usr/bin/papers` and a `/tmp/oms104-vkfail.so` `LD_PRELOAD` shim intercepting `vkCreateSwapchainKHR` (direct symbol + `vkGetDeviceProcAddr`) to return `VK_ERROR_OUT_OF_DEVICE_MEMORY (-2)`:
    - **Red (`GSK_RENDERER=vulkan`, `OMS104_FAIL_FROM=2`, swapchain recreation failure after realize):** deterministic `SIGSEGV` (`exit 139`, `si_addr=0x2d8`) immediately after `Gdk-WARNING: Could not create swapchain for this surface: A device memory allocation has failed. (VK_ERROR_OUT_OF_DEVICE_MEMORY)` on **all 3 Macs** (`J313`, `J314s`, `J616c`). (When `OMS104_FAIL_FROM=1` fails calls #1 and #2 during initial realize, GTK 4.24 falls back to `GskGLRenderer`, confirming the null-swapchain dereference is specifically on the post-realize swapchain recreation path.)
    - **Green (`GSK_RENDERER=gl`, same `LD_PRELOAD` shim with `OMS104_FAIL_FROM=1`):** `papers` launched cleanly on `GskGLRenderer` on **all 3 Macs** (`libGLESv2.so.2.1.0` mapped, zero `libvulkan_asahi.so` in `/proc/$pid/maps`), including HiDPI `scale=2` and wide-gamut `cm=edid`.
    - **User override (`GSK_RENDERER=vulkan`, no shim):** `papers` launched cleanly on `GskVulkanRenderer` with `libvulkan_asahi.so` mapped on **all 3 Macs**.

### 9.129 Flatpak hardware Aurora GPU acceleration on Apple Silicon (OMS-107, 2026-12-16)

On `linux-aurora` 7.3 (`omacom/omarchy#21971`), Flatpak apps using `org.freedesktop.Platform//26.08` fell back to software rendering (`llvmpipe` on Mesa 26.2.8 for EGL/OpenGL ES and `lavapipe` for Vulkan) because the kernel registers the `aurora` DRM driver while Flathub's `GL.default` lacks an `aurora` driver and cannot reuse host Mesa across the Arch glibc/LLVM 23 vs Freedesktop SDK/LLVM 22 ABI boundary.

- **CI constraint check (`omacom/omarchy-pkgs` at `07d329e`):**
  - `omacom/omarchy-pkgs` `master` already carries Train 1 / Mesa 27.0 (`mesa-aurora 1:27.0.0_devel.20261211.242281.b55088aa4ee-2`, `omacom/mesa` `_commit=b55088aa4ee3004f99764d6f066a40623d61b243`, which uses `-Dgallium-drivers=asahi,llvmpipe,zink` and `-Dvulkan-drivers=asahi,swrast`, emitting both `asahi_dri.so` and `aurora_dri.so`, `libvulkan_asahi.so` / `asahi_icd.aarch64.json`, `00-hk-defaults.conf`, and `driverInfo` `"Mesa 27.0.0-devel (git-b55088aa4e), Borealis, derived from Honeykrisp"`).
  - Verified that `bin/build`'s default unprivileged `docker run --rm` container blocks `bwrap`'s `unshare(CLONE_NEWUSER)` (`bwrap: Creating new namespace failed: Operation not permitted`), documented in `pkgbuilds/aurora-flatpak-gl/README.md` so CI runners/workflows can grant user namespaces when building the package.
- **Package recipe & repo checks (`patches/omarchy-pkgs-aurora-flatpak-gl.patch`):**
  - Added `pkgbuilds/aurora-flatpak-gl/` (`aarch64` only, Freedesktop `26.08` only, no `x86_64`/FEX companion files), pinned to `omacom/mesa` `b55088aa4ee3004f99764d6f066a40623d61b243` (sha256 `b5d4b965953061eed1874d79b5250dc059ad8b63697c3fcfe6759e1069bb1bae`) with loose runtime `depends=('flatpak' 'python' 'mesa-aurora' 'vulkan-aurora')`.
  - Wired activation via `/usr/lib/environment.d/60-aurora-flatpak-gl.conf` and `/etc/profile.d/aurora-flatpak-gl.sh` (`FLATPAK_GL_DRIVERS=${FLATPAK_GL_DRIVERS:-aurora:default:host}`), `aurora-flatpak-gl` (`enable|disable|status` registering local OSTree remote `aurora-gl`, installing and pinning `runtime/org.freedesktop.Platform.GL.aurora/aarch64/26.08` at `ExtensionOf` priority 10, setting the four system-wide GL driver overrides while preserving admin customizations, and removing everything cleanly on `disable`), and `aurora-flatpak-gl-user.service` (`user-gl.py`) for per-user Flatpak overrides.
  - Added `release/owners.json` entry, package-local offline unit tests (`pkgbuilds/aurora-flatpak-gl/test.sh`), and repo-level lockstep check (`tests/aurora-flatpak-gl-lockstep.sh` registered in `tests/run-self-tests.py`) verifying `epoch`, `pkgver`, and `_commit` match `pkgbuilds/mesa-aurora/PKGBUILD`.
  - Repo checks on `omacom/omarchy-pkgs`: `namcap -i pkgbuilds/aurora-flatpak-gl/PKGBUILD` **0 errors**; full `tests/run-self-tests.py` inside Arch container **112/112 PASS** (including `registered-tests`, `recipe-hygiene`, `pinned-sources`, `package-metadata`, `pkgname-unique`, `pgp-keys-vendored`, `release-owners --check`, `aurora-flatpak-gl-lockstep`, and `pkgbuilds/aurora-flatpak-gl/test.sh`); node CI suites (`pr-workflow-approval.cjs`, `sync-upstream-summary.cjs`, `builder-image.cjs`) **144/144 PASS**.
- **4-Mac hardware verification (all cleanly reverted to exact pre-test state afterward):**
  - Built natively via `makepkg -f` on M3 Pro (J514s), M4 Max (J616c), and M1 Air (J313), and installed the M3 Pro artifact on M1 Pro (J314s); `validate-repo.sh` passed in both `check()` and `package()`.
  - Every Mac transitioned inside `org.freedesktop.Platform//26.08` from baseline `llvmpipe (LLVM 22.1.8, 128 bits)` / `OpenGL ES 3.2 Mesa 26.2.8` + Vulkan `llvmpipe` (`type=4`) to hardware Mesa `27.0.0-devel (git-b55088aa4e)` + Vulkan integrated GPU (`type=1`):
    - **MacBook Air M1 (J313):** `7.3.0-14-1-ARCH`, host `mesa-aurora 1:27.0.0_devel.20261211.242281.b55088aa4ee-2` → `Apple M1 (G13G B1)` (EGL + Vulkan).
    - **MacBook Pro 14" M1 Pro (J314s):** `7.3.0-14-1-ARCH`, host `mesa-aurora 1:27.0.0_devel.20261211.242281.b55088aa4ee-2` → `Apple M1 Pro (G13S C0)` (EGL + Vulkan).
    - **MacBook Pro 14" M3 Pro (J514s, G15):** `7.3.0-14-1-ARCH`, host `mesa-aurora 1:27.0.0_devel.20261211.242281.b55088aa4ee-1` → `Apple M3 Pro (G15S B1)` (EGL + Vulkan).
    - **MacBook Pro 16" M4 Max (J616c):** `7.3.0-11-1.1-ARCH`, host `mesa-aurora 1:26.3.0_devel.20261201.234660.a47a8a6766b-1` → `Apple M4 Max (G16C B1)` (EGL + Vulkan; confirms loose `mesa-aurora` dependency works across host Mesa versions on 7.3).
  - Verified on all 4 Macs: `FLATPAK_GL_DRIVERS` precedence (`aurora:default:host`, `aurora`, `aurora:default`, and `default:aurora` all select hardware Aurora GPU via priority 10; `default` cleanly falls back to `llvmpipe` / Mesa `26.2.8`), `flatpak uninstall --system --unused -y` preserves the pinned `GL.aurora//26.08` runtime, `user-gl.py start`/`stop` cleanly mirrors and removes user-scope overrides, and `pacman -Rns aurora-flatpak-gl` cleanly removes `/var/lib/flatpak/overrides/global`, the `aurora-gl` remote, and `GL.aurora//26.08`. All 4 Macs were then reverted to their exact pre-test package and Flatpak state.
- **PR #92 review follow-up on `m1-pro` (2026-12-16):**
  - Dropped the unverified `libva-v4l2-request-avd` module, its three VA-API symlink aliases (`asahi_drv_video.so`, `aurora_drv_video.so`, `aurora-agx_drv_video.so`), and matching validator/test/README entries so every binary in the initial upstream payload is lockstepped and hardware-verified on EGL/Vulkan; rebuilt natively via `makepkg -f` on `m1-pro` (`4m41s`, `validate-repo.sh` PASS).
  - Tested global `LD_LIBRARY_PATH=/usr/lib/aarch64-linux-gnu/GL/aurora/lib/mesa:/app/lib` (`env_ld`) in `/var/lib/flatpak/overrides/global` on `m1-pro` against real Flathub apps:
    - With `env_ld` present, `org.chromium.Chromium` (which sets `LD_LIBRARY_PATH=/app/chromium/nonfree-codecs/lib` in its Flatpak metadata `[Environment]`) had its `LD_LIBRARY_PATH` completely clobbered to `/usr/lib/aarch64-linux-gnu/GL/aurora/lib/mesa:/app/lib`.
    - With `env_ld` removed, `org.chromium.Chromium` preserved `LD_LIBRARY_PATH=/app/chromium/nonfree-codecs/lib`, while both `org.freedesktop.Platform//26.08` and real 26.08 Flathub app `org.libreoffice.LibreOffice` (both default and with `--env=LD_LIBRARY_PATH=/app/lib:/app/lib/custom`) still resolved hardware Aurora EGL (`Apple M1 Pro (G13S C0)`, `OpenGL ES 3.2 Mesa 27.0.0-devel (git-b55088aa4e)`) and Borealis Vulkan (`type=1`, `Mesa 27.0.0-devel (git-b55088aa4e), Borealis, derived from Honeykrisp`), with `/proc/self/maps` confirming `libEGL_mesa.so.0`, `libgallium-27.0.0-devel.so`, `libgbm.so.1`, `libLLVM.so.22.1`, and `libvulkan_asahi.so` all loaded from `/usr/lib/aarch64-linux-gnu/GL/aurora/lib/` via `add-ld-path` (`ld.so.cache`, `priority=10`), merged `50_mesa.json`, `asahi_icd.aarch64.json`, and `LIBGL_DRIVERS_PATH`.
  - Dropped `env_ld` (`LD_LIBRARY_PATH`) from `aurora-flatpak-gl`, `user-gl.py`, `test.sh`, and `README.md` (keeping the three driver overrides `VK_DRIVER_FILES`, `__EGL_VENDOR_LIBRARY_FILENAMES`, and `LIBGL_DRIVERS_PATH`). Re-ran `namcap -i` (0 errors) and `tests/run-self-tests.py` (**112/112 PASS**) in the Arch `base-devel` container, and cleanly reverted `m1-pro` back to its exact pre-test `pacman -Q` and Flatpak baseline (`diff -u` empty).

### 9.126 M1 MacBook Pro 13" (J293) Omarchy baseline for the macOS comparison: idle power, storage, GPU compute (OMS-108, 2026-12-19)

Goal: compare Omarchy with macOS on the Lab's `m1-baseline-13` (MacBook Pro 13" M1 2020, `j293`, 4 E + 4 P cores, 8-core GPU, 500 GB SSD, Lab-owned) and fix what trails. The Mac's macOS runner is not enrolled (`lab compare --macos` refuses), so this entry is the Omarchy side only; the macOS report comes later (a Maintainer runs `lab macos enroll m1-baseline-13`, then someone runs the printed line in macOS at the Mac). The stack: `linux-aurora 7.3.0.aurora18-2` (`7.3.0-18-2-ARCH`), `mesa-aurora`/`vulkan-aurora 1:27.0.0_devel.20261215`, `aura 1.0.0b21`, captured as Lab package set `oms108-m1-stock`.

- **Baseline (`lab compare` j1219-171025-94d4, `bench-3` extended tier, side A current and side B the same stack as a candidate, so A/B is the noise floor):** every metric agreed within 0–5% except MotionMark (316 vs 417, +31.7% on identical stacks: too noisy on this Mac to judge a fix by).

  | Metric | A | B |
  | --- | ---: | ---: |
  | CoreMark one core / all cores | 30,621 / 165,769 | 30,611 / 165,008 |
  | 7-Zip MIPS | 44,451 | 44,662 |
  | fio seq read / write (MB/s) | 2,054 / 2,737 | 1,958 / 2,734 |
  | fio 4K rand read / write (kIOPS) | 267.7 / 42.6 | 267.2 / 42.6 |
  | STREAM triad / copy (GB/s) | 54.1 / 57.2 | 53.6 / 57.2 |
  | Speedometer / JetStream | 25.3 / 374 | 25.2 / 370 |
  | H.264 1080p / HEVC 4K decode (fps) | 466.9 / 122.6 | 466.6 / 122.6 |
  | llama.cpp prompt GPU / gen GPU / gen CPU (tok/s) | 204.1 / 20.4 / 21.9 | 204.1 / 20.4 / 21.7 |
  | Idle power, screen on (W) | 4.89 | 4.96 |
  | 1080p playback / all-core load energy (J) | 50.7 / 403 | 51.6 / 416 |
  | clpeak (OpenCL), MLX, neural engine | no_driver, no_build, no_build | same |

  For scale, the Lab's macOS 27.2.1 figures for the M1 Pro (`j314s`, same P-core and clock) are CoreMark one core 31,586 (Omarchy here is at 97%) and idle 0.98 W.
- **Idle power (4.9–5.7 W PSTR):** CPU idle is healthy (`apple_idle` driver, the `CPU PD` state holds about 97% of idle time). The breakdown, measured with `lab exec` on the stock system and every change restored:

  | State (balanced profile unless named) | PSTR |
  | --- | ---: |
  | `performance` profile (the power-profiles-daemon default on AC) | 5.78 W |
  | `balanced` (what `bench-3` sets) | 5.52 W |
  | owe paused (`kill -STOP owe-render`) | 4.56 W |
  | owe paused, Wi-Fi `power_save on` | 4.17 W |
  | owe paused, `tiny-dfr` (Touch Bar) stopped | 4.55 W |

  - The theme's wallpaper is a looping video (`catppuccin-latte` `loops/1-color-fade.mp4`, H.264 1536×1024 at 24 fps) that `owe 0.2.21-4` plays with mpv. Pausing it drops GPU firmware interrupts from 224/s and DCP interrupts from 96/s to 0, and PSTR by **1.0 W**. owe already draws only when mpv reports a new frame (AVD interrupts run at 24.5/s, the video's rate) with `profile=fast` and bilinear scaling, so this is the cost of an animated wallpaper (decode, mpv render, Hyprland recompositing 2560×1600 24 times a second, the DCP flip), not a pacing bug. A product decision, not changed here.
  - Wi-Fi power save is off on AC by Omarchy's policy (`/etc/NetworkManager/conf.d/omarchy-wifi-powersave.conf`, `wifi.powersave = 2`, to avoid latency spikes; battery turns it on): **0.39 W** on this Mac. Also a policy decision.
  - Open question: with the lid open (`SW_LID` open), PSTR does not follow the panel backlight: `apple-panel-bl` at 0, 50% and 100% of 509 read 5.508, 5.512 and 5.505 W, although each write reaches the DCP (10–15 DCP interrupts and `actual_brightness` follows). Both DCPs log `IOMFB: Could not find Backlight service` at boot. Either the J293's brightness writes don't reach the panel's LED driver, or PSTR leaves the backlight rail out. Someone at the Mac must look. `bench-3` sets 50% brightness on both systems, so this decides whether the idle comparison with macOS is fair.
  - Remaining with owe paused: about 4.2–4.6 W with the CPU quiet (136 IPI plus timer interrupts per second, nothing above 0.1% CPU). Power domains left on include `dispext_cpu0`/`dispext_fe` (the external-display DCP, nothing connected) and `venc_sys`. Not split further yet; the macOS figure for this Mac decides whether it is a gap.
- **Storage, `aurora-silicon/linux#5628`** (batched ARM64 AES-XTS and per-P-core dm-crypt workers, approved, waiting on hardware rows): built for the M1 by `lab build` from its base (`0739ec41`, build `b1219-182442-0131`, `7.3.0-lab0739ec41-f4b9`) and its head (`30c07645`, `b1219-182443-8f61`, `7.3.0-lab30c07645-f377`), and run back to back with `tools/lab-storage-bench.sh` (the `bench-3` fio arguments, Lab-pinned fio 3.43, a fresh fill each pass), jobs `j1219-184145-1f1d` and `j1219-184146-a4f6`. Means of three passes:

  | `bench-3` storage | Base `0739ec41` | #5628 `30c07645` | Change |
  | --- | ---: | ---: | ---: |
  | Sequential read (1M QD1) | 2,028 MB/s | 2,292 MB/s | +13.0% |
  | Sequential write (1M QD1) | 2,558 MB/s | 2,614 MB/s | +2.2% |
  | Random 4K read (32 jobs) | 241.8 kIOPS | 248.3 kIOPS | +2.7% |
  | Random 4K write (32 jobs) | 45.6 kIOPS | 50.9 kIOPS | +11.6% (p50 150 → 55 µs) |
  | Sequential read after the random writes (not in `bench-3`) | 618 MB/s | 561 MB/s | −9.2% |

  The pinned `kcryptd_pc` workers run on `cpu4–7` only: the 2/3-of-peak threshold keeps the M1's E-cores (`cpu_capacity` 459) out, as designed. Both jobs show "timed out" because the Lab's default script limit is 5 minutes; all three passes completed and the scratch files were removed (the script now documents `--script-timeout 20m`).
- **Storage, copy-on-write fragmentation:** 30 s of `bench-3`'s random 4K writes leave the 8 GiB file in about 1.5 million extents, and the same sequential read then runs at 597–645 MB/s instead of 1,943–2,075 MB/s (3.3× slower), on every kernel tried. `bench-3` fills once and runs its sequential tests first, so it never sees this; a database or VM image on Omarchy's btrfs root would. APFS overwrites unshared blocks in place. `tools/lab-storage-frag-bench.sh` (stock kernel, `j1219-185907-7873`): `autodefrag` gives nothing back (618–626 MB/s), as expected since it ignores direct I/O.
  - `chattr +C` gives nothing back under fio either (625–628 MB/s), and a trace (`j1219-192546-53aa`) shows the `+C` file going from 2–4 extents to about 65,000 after 5 s of a single fio writer and to 663,000–775,000 after 5 s of 32, whether fio preallocates (`--fallocate=native`) or not (`none`). A plain `dd` overwrite (`oflag=direct conv=notrunc`, one writer, 200 random 4K blocks) of a `+C` file on the same root kept its 50 extents, and 32 concurrent `dd` writers inside a 512 MiB `+C` file added none. So `+C` does keep a file in place for ordinary writers, and something in fio's write path still makes btrfs copy. Not explained yet; `filefrag` before and after is the check.
  - No snapper timeline snapshots run on this Mac (`TIMELINE_CREATE="no"`, one snapshot from 2026-12-18), so a snapshot taken mid-run is not the cause.
- **GPU compute (OpenCL):** `bench-3`'s clpeak reports `no_driver` because Omarchy installs no OpenCL runtime on a Mac. `[omarchy]` builds one, `opencl-aurora` (Rusticl from the `mesa-aurora` build). `tools/lab-opencl-probe.sh` unpacks it and `spirv-llvm-translator` into a temporary root (pacman 7 downloads as `alpm`, so the cache directory must be its own) and runs the Lab's pinned clpeak 3.0.5 (`j1219-192545-11a1`): `Apple M1 (G13G B1)`, 8 compute units at 1,278 MHz, global memory bandwidth 56.7–59.1 GB/s, single precision 2.45–2.48 TFLOPS (about 95% of the 8-core GPU's 2.6 TFLOPS). It runs the same under `RUSTICL_ENABLE=asahi`, which `bench-3` sets, and `aurora`: Aurora's Mesa keeps an `asahi` alias for its `aurora` driver. With `RUSTICL_ENABLE` unset, as a desktop program runs it, Rusticl finds the same device at the same bandwidth (`j1219-195229-822d`), so Omarchy needs no environment setting for it. Rusticl warns that Mesa's patched libclc is missing. Installing it costs about 27 MB, since Clang and LLVM are already on the Mac for Mesa. `patches/omarchy-apple-opencl.patch` adds `opencl-aurora` to Omarchy's Apple package list, with a migration for installed Macs (not sent upstream).
- **Not looked at yet:** llama.cpp generation on the GPU (20.4 tok/s) is slower than on the CPU (21.9 tok/s), although generation is memory-bound and the GPU reaches 59 GB/s in clpeak; MLX and the neural engine have no Omarchy build (`no_build`).
- **Next:** the macOS report for this Mac, which turns these figures into ratios; #5628's M1 rows on the PR (with the −9% fragmented read); the J293 backlight check at the Mac.
- **Sent (2026-12-20), with Allan's go-ahead:** the M1 rows on [aurora-silicon/linux#5628](https://github.com/aurora-silicon/linux/pull/5628#issuecomment-7875378583), with the −9.2% fragmented read called out; and `patches/omarchy-apple-opencl.patch` as [omacom/omarchy#23791](https://github.com/omacom/omarchy/pull/23791). Omarchy installs no OpenCL runtime on any platform, so a maintainer may ask for it beyond the Mac; the Mac package guide puts a default package for every Mac in the Apple list.

### 9.127 M1 MacBook Pro 13" (J293) Omarchy-vs-macOS `bench-3` compare, T8103 PMPv1 DCS0 bandwidth counter fix, and J293 DCP 13.5 backlight fix (OMS-108, 2026-12-23)

With macOS 27.0.1 (`26A434`) enrolled on `m1-baseline-13` (MacBook Pro 13" M1 2020, `apple,j293`, `t8103`, 8 CPU / 8 GPU cores) and the Mac upgraded to `linux-aurora 7.3.0.aurora21-1` (`7.3.0-21-1-ARCH`), `mesa-aurora`/`vulkan-aurora`/`opencl-aurora 1:27.0.0_devel.20261220.243657.d3ab9bb2a08-3`, `aura 1.0.0b21.3-1` (captured as Lab package set `oms108-m1-aurora21-20261222`), we completed the Omarchy-vs-macOS `bench-3` comparison, root-caused both major regressions/bugs on hardware, verified clean fixes on exact PR heads, and sent both upstream to `aurora-silicon/linux`.

- **Reconciled earlier OMS-108 upstream PRs:**
  - `omacom/omarchy#23791` (OpenCL) was closed upstream in favor of merged `omacom/omarchy-pkgs#6179` and `omacom/omarchy-mac-pkgs#346`; `opencl-aurora` and `ocl-icd` now ship directly on `m1-baseline-13`.
  - `aurora-silicon/linux#5628` (AES-XTS) was closed upstream in favor of merged `aurora-silicon/linux#7198`.
- **Omarchy-vs-macOS `bench-3` default-tier comparison (`j1223-080353-99da`, `7.3.0-21-1-ARCH` vs kept macOS `27.0.1 (26A434)`):**

  | Metric | Omarchy A (`current`) | Omarchy B (`aurora21`) | macOS `27.0.1` | macOS vs A | Fixed kernel `3ac95bc47d78` (`j1223-094929-4b93` / `5b6a` / `3b3c`) |
  | --- | ---: | ---: | ---: | --- | ---: |
  | CoreMark single | 30,708 | 30,677 | 31,331 | +2.0% (no change) | — |
  | STREAM triad (GB/s) | **20.78** | **20.79** | **55.27** | **+166.0% macOS** | **54.71** (within 1.0% of macOS!) |
  | STREAM copy (GB/s) | 20.42 | — | — | — | **57.70** (+182.6%) |
  | Speedometer 3.1 | **22.57** | **23.03** | **37.70** | **+67.0% macOS** | **34.25 ± 1.68** (+50%, −9.1% vs macOS) |
  | MotionMark 1.3 | **4.93** | **19.59** | error | not compared | **1,910.74** (`1,851.8–1,950.8`, +97×–388×!) |
  | fio seq read (MB/s) | 1,986 | 2,053 | 2,475 | +24.6% macOS | — |
  | H.264 1080p decode (fps) | 484.3 | 482.7 | 188.4 | −61.1% (Omarchy 2.57× faster) | — |
  | Idle power, screen on (W) | 3.90 | 3.94 | 6.18 | +58.2% (Omarchy lower) | 4.57 (balanced, `j1223-100604-3b3c`) |
  | llama.cpp GPU pp512 / tg128 / CPU tg128 (tok/s) | — | — | — | — | **207.67 / 20.92 / 22.33–22.53** |
  | clpeak FP32 / Global BW | — | — | — | — | **2.53 TFLOPS / 61.2 GB/s** |

- **Bug #1 & #3 — T8103 PMPv1 −65% CPU memory bandwidth, Speedometer drop, and MotionMark collapse (`aurora-silicon/linux#7728`, `patches/linux-t8103-pmp-dcs-bw-counters.patch`):**
  - **Root cause proven on hardware (`j1223-092807-4d60`, `j1223-093120-e14b`):** with `apple-pmp-t8103` managing fabric/DCS P-states on `7.3.0-21-1-ARCH`, CPU memory bandwidth dropped from `54.1 / 57.2 GB/s` (`7.3.0-18-2`, `j1219-171025-94d4`) to `20.8 / 20.4 GB/s` because `CLK_PERF_DCS` stayed pinned at its idle P-state (`4`). After verifying all 44 ADT `/arm-io/pmp` apertures matched `t8103-peripherals.dtsi` and ruling out RTKit `0x208`/`0x20e`/`0x20f` messages and `PMGRScratch` doorbells (`j1223-090533-6aa7`, `j1223-092109-46ff`), we discovered that T8103 PMPv1 runs an autonomous DCS bandwidth governor (`pm-dcs-bw-threshold-vmin-up-level = 5,000 MB/s`, `pm-dcs-bw-threshold-vnom-up-level = 10,400 MB/s`) driven by **DCS0 performance counter slots 7 (reads) and 8 (writes)** at `0x200204038` / `0x200204040` (mapped into PMP's DART via `reg[8]` `0x200204000`). PMP has no mapping for the DCS0 control/selector registers at `0x200200000` (`DCS_CONTROL 0x580`, `DCS_ENABLE 0x584`, `DCS_SELECTOR 0x618..`). On Linux nothing enabled those two slots at boot, so the counters stayed at `0` and PMP read `0 MB/s`.
  - Paced bandwidth threshold sweep (`j1223-093120-e14b`, only DCS0 slots 7 & 8 enabled) proved exact 1:1 calibration against PMP's ADT thresholds: `2,213 MB/s -> dcs=4`, `4,353–7,278 MB/s -> dcs=5` (VNOM, `5,000 MB/s`), `11,351+ MB/s -> dcs=6` (VMAX, `10,400 MB/s`), dropping cleanly back to `dcs=4` within 50 ms once idle.
  - **2-commit upstream fix (`fix/t8103-pmp-dcs-bw-counters` on `aurora-silicon/linux` `main` `2deadfd990cb`, head `3ac95bc47d78863f14e95132d245e4afb8aedfad`, sent as [aurora-silicon/linux#7728](https://github.com/aurora-silicon/linux/pull/7728)):**
    1. `2f2a502c77c5` (`perf: apple_mcc: share already-configured DCS bandwidth counters`): matches `amcc_start()` on T6050 so `apple_mcc_pmu` shares already-configured DCS0 slots 7 & 8 with `mcc->owned = 0` instead of returning `-EBUSY` and never disables them on close/suspend/reboot, while preserving `-EBUSY` for differently configured or disabled counters; removes the unguarded `dcs_stop()` call in `dcs_read()`; adds `mcc_test_dcs_shared` in `apple_mcc_pmu-test.c`.
    2. `3ac95bc47d78` (`soc: apple: pmp-t8103: enable DCS0 bandwidth counters for PMPv1 governor`): maps `apple,t8103-mcc` `reg[2]` (`0x200200000`, `0x1000` B) non-posted (`ioremap_np()`), configures slots 7 & 8 (`DCS_TRANSFER=0x03ff001a`, `RD=0x31`/`WR=0x32`, `DCS_CONTROL=0x71`, `DCS_ENABLE=0x180`) before starting PMP (refusing to clobber non-matching configs, cleaning up owned counters via `devm`), restores `DCS_CONTROL` and selectors in `t8103_pmp_resume_early()` before `apple_rtkit_sleep_return()` for `SLP_DDR=0` wake (where `sleep-t8103` restores `DCS_ENABLE` while control/selectors reset to 0), and extends `tools/asahi/pmp-t8103-sram-tests.py` with unit tests and 3 new negative-control mutations (12/12 mutations caught).
  - **Verification at exact head `3ac95bc47d78` (`b1223-094333-f308`, `7.4.0-lab3ac95bc4-2d58`):**
    - `scripts/checkpatch.pl --strict --git`: 0 errors, 0 warnings, 0 checks on both commits; `ARCH=arm64 LLVM=1 W=1 KCFLAGS="-Werror"` clean (standard and `CONFIG_APPLE_MCC_PMU_KUNIT_TEST=y`); `pmp-t8103-sram-tests.py` PASS + 12/12 negative-control mutations caught.
    - **`j1223-094929-4b93` (`pass`):** cold-boot `STREAM` `Copy=57,697 / Triad=54,709 MB/s`; `apple_mcc` PMU coexistence counted `48.5–51.2 GB/s` live and post-close `STREAM` stayed `57,928 / 54,628 MB/s`; `llama-gen-cpu` `22.53 ± 0.03 tok/s`; post-`s2idle` wake `STREAM` `57,724 / 54,411 MB/s` (`m1-baseline-13` lacks Touch ID / `apple_sep` enrollment, so `SLP_DDR=0` deep sleep is vetoed by `require_enclave` and covered by host tests); `omarchy-m-test` PASS (`38 pass, 0 regressed, 3 fixed`).
    - **`j1223-100604-3b3c` (`pass`):** `Speedometer 3.1` `34.25 ± 1.68` (up from `22.57/23.03`), `clpeak` `2.53 TFLOPS / 61.2 GB/s`, `llama.cpp` GPU `207.67 / 20.92 tok/s` & CPU `22.33 tok/s`, balanced idle PSTR `4.57 W`, `omarchy-m-test` PASS.
    - **`j1223-095735-5b6a` (`verify-motionmark-dcs` PASS):** `MotionMark 1.3` on the exact same `mesa-aurora 20261220` recovered from `4.93 / 19.59` to **`1,910.74`** (`1,851.8–1,950.8`), proving the DCS0 bottleneck caused the collapse.

- **Bug #2 — J293 DCP 13.5 cold-boot backlight stuck at boot level (`aurora-silicon/linux#7727`, `patches/linux-t8103-j293-handed-over-panel.patch`):**
  - **Root cause proven on hardware (`j1223-080128-fe36`):** answered 9.126's open question. On `7.3.0-21-1-ARCH`, cold-boot `apple-panel-bl` sweeps `0..509` left PSTR completely flat at `4.65–4.73 W` (`IOMFB: Could not find Backlight service`), because DCP 13.5 receives the J293 panel already lit from the boot loader (`set_device_enabled 1 -> 1`) and skips powering up its video/backlight interface. After a single manual DPMS off/on cycle, PSTR tracked hardware backlight power across a `4.02 W` span (`3.63 W` at `0` to `7.65 W` at `509`).
  - **Upstream fix (`fix/t8103-j293-handed-over-panel` on `aurora-silicon/linux` `main` `9f68cf94d437`, head `fca330d361748742057b1a915caf460c978c9701`, sent as [aurora-silicon/linux#7727](https://github.com/aurora-silicon/linux/pull/7727), related to `#2151`):** detects a lit boot handover for `apple,panel-j293` via the available `simple-framebuffer`'s `panel` phandle and power-cycles the pipe once before the first `_dcp_poweron()` (guarded by one-shot `dcp_panel_handover_taken`, with no brightness cap because J293 tracks cleanly up to its full DT max `509` / 525 nits), and extends `tools/asahi/backlight-coldboot-tests.py` with J293 handover tests and a `missed-panel-cycle` negative control.
  - **Verification at exact head `fca330d36174` (`b1223-084335-2bfa`, `7.4.0-labfca330d3-bebe`):** `checkpatch --strict` 0/0/0, `ARCH=arm64 LLVM=1 W=1 KCFLAGS="-Werror"` clean, `backlight-coldboot-tests.py` + negative controls PASS. Hardware job **`j1223-093536-e281` (`pass`)** logged `power-cycling the panel handed over by the boot loader` and swept cold-boot PSTR with **zero manual DPMS** from `3,598 mW` (`level=0`) to `6,845 mW` (`level=509`, **`3,247 mW` span**; `3,534 mW` in `j1223-085715-b0b3`), with `omarchy-m-test` PASS (`38 pass, 0 regressed, 3 fixed`).
