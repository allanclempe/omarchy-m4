# J714s (MacBook Pro 14" M5 Pro) Image Plan

Counterpart to [`oms-30-image-plan.md`](oms-30-image-plan.md) for the **MacBook Pro 14-inch with M5
Pro** (`J714s`, SoC `T6050`, macOS 27.2 stub). Tracks the exact packages, drop-ins, patches, and
invariants required so a clean J714s install boots to a working desktop and passes `omarchy update`
with zero hand steps (`JOURNEY-M5.md`).

## 1. Base & Repository Layout

- **Base image:** `betizzel/omarchy-m5` Release 11 (`omarchy-j714s-11`, macOS 27.2 stub), upgraded
  against `[omarchy-m5]` + `[omarchy]` edge.
- **`/etc/pacman.conf` ordering:**
  1. `Include = /etc/pacman.d/omarchy-m5.conf` (`[omarchy-m5]`, `SigLevel = Required`,
     `https://github.com/betizzel/omarchy-m5/releases/download/repo-aarch64`) — **must stay above
     `[omarchy]`** so M5 builds (`linux-aurora`, `m1n1-aurora`, `omarchy-aurora-firmware`,
     `hyprland-m5`, `aurora-sep`) are never shadowed by generic edge builds.
     - **Prerequisites (provisioned via `betizzel/omarchy-m5`'s `tools/update-source/enable` or
       `pacman-key`):** the `[omarchy-m5]` signing key `E86FAF980FDC450871B7EA99FCA533429F69AE22`
       must be imported and locally signed in the target root's pacman keyring (otherwise
       `SigLevel = Required` rejects the repo database), and the `pre-refresh-pacman.d/omarchy-m5`
       hook must be installed so `omarchy refresh pacman` does not overwrite `/etc/pacman.conf` and
       drop `Include = /etc/pacman.d/omarchy-m5.conf`.
  2. `[omarchy]` (`https://pkgs.omarchy.org/edge/$arch`).
  3. `[core]`, `[extra]`, `[alarm]`.
  4. Retired `[asahi-alarm]` is dropped (`omarchy-mac-drop-asahi-alarm`).
- **`IgnorePkg` holds (minimal set, zero `hypr*` holds once `hyprland-m5 0.57.2-6` is installed):**
  `aurora-speaker-upgrade libfprint-aurora omarchy-brightness-auto speakerguardd-v2 uboot-aurora wluma`.
  Retired Release 11 / `M5.6`–`M5.9` holds (`hyprland-m5`, the five `hypr*` ABI holds,
  `linux-aurora`, `m1n1-aurora`, `omarchy-aurora-firmware`, `aurora-sep`, `omarchy`,
  `omarchy-settings`, `omarchy-mac`, `omarchy-mac-boot`, `alsa-ucm-conf-aurora`, `aurora-audio`,
  `avd-fw`) are stripped by `tools/derive-j714s-image` and rejected by `--check`.

## 2. Verified Live Package Set (Not Enforced by `--check`, `m5pro14`, 2026-12-09–10)

| Component | Package & Version | Source / Notes |
| --- | --- | --- |
| Kernel | `linux-aurora 7.3.0.aurora17.v272-28` | `[omarchy-m5]` (`7.3.0-17.v272-28-ARCH`); AVD decode + AVE H.264 encode working |
| Stage 1 & 2 | `m1n1-aurora 1.6.1.aurora25.v272-1` | `[omarchy-m5]` (SLC on + GPU OPPs; confined Stage 2 `/boot/efi/m1n1/boot-ctxr.bin`) |
| U-Boot | `uboot-aurora 2026.07.aurora6.j714s3-1` | Held in `IgnorePkg` (live ANS adoption) |
| M5 firmware & guards | `omarchy-aurora-firmware 20261014.j714s16-5` | `[omarchy-m5]` (`m5-boot-guard`, `aurora-m5-display-env`, camera setfile, s2idle pin) |
| Compositor | `hyprland-m5 0.57.2-6` | Rebased onto `omarchy/hyprland 0.57.2-17` + 3 M5 DCP patches (`patches/omarchy-m5-hyprland-0.57.2-6.patch`, `libhyprgraphics.so=7-64`) |
| Hyprland stack | `hyprgraphics 0.8.0-1`, `hyprtoolkit 0.8.0-1`, `hyprland-guiutils 0.2.2-8`, `xdg-desktop-portal-hyprland 1.5.0-3`, `omarchy-hyprland-titlebars 0.7.4-6` | Unheld (`[extra]` / `[omarchy]`), `hyprbars` verified loaded into `hyprland-m5 0.57.2-6` |
| Omarchy core | `omarchy 4.6.0-2`, `omarchy-settings 4.6.0-3`, `greetd 0.10.3-2.1` | Unheld (`[omarchy]`) |
| Mac integration | `omarchy-mac 0.2.13-4`, `omarchy-mac-boot 20261206-1`, `aurora-touchid-rearm 20261128-1` | Unheld (`[omarchy]`); `97-omarchy-mac-boot-ctxr.hook`, OMS-68 `growfs` fix, `mpv` `gpu-api=opengl` |
| Graphics | `mesa-aurora` / `vulkan-aurora 1:26.3.0_devel.20261208.236031.78d870ebcc3-1` | `[omarchy]` (`Apple M5 Pro (G17S B1)`, Vulkan 1.4.363, Zink GL 4.6) |
| Audio | `speakerguardd-v2`, `aurora-speaker-upgrade`, `alsa-ucm-conf-aurora 10.aurora4-1`, `aurora-audio 4.1.aurora4-1` | In-graph speaker protection (`sgv2.voicing.j714`) |
| USB-C dock Ethernet firmware (recommended) | `core/linux-firmware-realtek` | Ships `rtl_nic/rtl8153b-2.fw` for Realtek RTL8153B (`r8152`, `0bda:8153`) Ethernet inside USB-C docks such as the Dell WD19 (matching J616c `OMS-7`; not yet preinstalled on `m5pro14`, `JOURNEY-M5 M5.24`) |

## 3. Repo Overlay Applied by `tools/derive-j714s-image`

Applied onto a mounted/staged J714s rootfs (`bash tools/derive-j714s-image --root <rootfs>`):

1. Installs `tools/image/60-aurora-m5-display.sh` → `/etc/profile.d/60-aurora-m5-display.sh` (`0644`)
   so `greetd` (`source_profile = true`) exports `aurora-m5-display-env` for the Hyprland login
   screen while keeping the `simpledrm` fallback (`patches/omarchy-m5-greetd-display-env.patch`).
2. Installs `tools/image/20-aurora-m5-wait-for-display.conf` →
   `/etc/systemd/system/greetd.service.d/20-aurora-m5-wait-for-display.conf` (`0644`) so `greetd`
   waits up to 10 s for `/dev/dri/by-path/platform-display-subsystem-card`
   (`patches/omarchy-mac-pkgs-m5-wait-for-display.patch`).
3. Writes `/etc/pacman.d/omarchy-m5.conf` (`0644`), removes any duplicate `Include` or inline
   `[omarchy-m5]` section, inserts `Include = /etc/pacman.d/omarchy-m5.conf` above `[omarchy]` in
   `/etc/pacman.conf`, removes retired `[asahi-alarm]`, strips retired Release 11 / `M5.6`–`M5.9`
   holds, and ensures the minimal M5 `IgnorePkg` holds are present. Keyring trust for
   `E86FAF980FDC450871B7EA99FCA533429F69AE22` and the `pre-refresh-pacman.d/omarchy-m5` hook remain
   separate prerequisites (handled by `betizzel/omarchy-m5`'s `tools/update-source/enable`).
4. Verifies every J714s overlay invariant (`--check` mode, also supporting `--root /`):
   `m5-boot-guard`, `96-omarchy-j714s-boot-ctxr.hook`, `aurora-m5-display-env`, exact content and
   `0644` mode of both `greetd` drop-ins and `omarchy-m5.conf`, single `[omarchy-m5]` definition
   above `[omarchy]`, absence of `[asahi-alarm]`, minimal `IgnorePkg` holds with zero retired holds,
   and `/etc/greetd/config.toml` not disabling `source_profile`. (`--dry-run` prints planned actions
   only and performs no writes or verification.)

## 4. Local Upstream-Ready Patches

All upstream patches are tracked in [`patches/README.md`](../patches/README.md) and verified with
forward/reverse `git apply --check`:

- `patches/omarchy-m5-hyprland-0.57.2-6.patch` (`betizzel/omarchy-m5`, `OMS-79`)
- `patches/omarchy-m5-greetd-display-env.patch` (`betizzel/omarchy-m5`, `OMS-80`)
- `patches/omarchy-mac-pkgs-m5-wait-for-display.patch` (`omacom/omarchy-mac-pkgs`, `OMS-80`)
- `patches/mesa-hk-quiet-cached-bind-probe.patch` (`aurora-silicon/mesa`, `OMS-81`)
- `patches/omarchy-m-test-m5-gpu-opengl-ane.patch` (`omacom/omarchy-maclab`, `OMS-82`)

## 5. Verification

```bash
bash tools/tests/derive-j714s-image-test.sh
bash tools/tests/j714s-upgrade-check-test.sh
bash tools/tests/j714s-usbc-dock-check-test.sh
bash tools/j714s-upgrade-check.sh --require-greetd-ready
bash tools/j714s-usbc-dock-check.sh
omarchy-apple-silicon-boot-check --boot-chain
```
