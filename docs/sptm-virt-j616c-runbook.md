# Running and Restoring the SPTM-virt Hypervisor on J616c (M4 Max)

Step-by-step runbook for booting macOS 27.2 (`26B123`) as a multi-user `FEAT_NV2` guest under
`aura` (`SPTM_VIRT=1 AURACTL=1 LAB_PROXY=1`) on the MacBook Pro 16" M4 Max (`Mac16,5`, T6041,
J616c), tracing hardware DMA rings over `auractl`, and cleanly restoring native macOS + Omarchy.

> **Important:** Keep all extracted Apple firmware/kernelcache binaries and captured traces strictly
> outside git (for example under `~/oms43-private/`). Never commit them to a public repository.

---

## Prerequisites

- **Hardware**: USB-C data cable between the Linux tether host (`dev-machine-01`) and the M4 Max's
  DFU port (left-rear port, closest to MagSafe).
- **Host packages**: `clang`, `lld`, `llvm` (`llvm-nm`, `llvm-objcopy`, `llvm-objdump`), `rustc`
  with matching `rust-src`, and a Python venv with `pyserial` and `construct`.
- **Guest image set** (extracted locally on the tether host from your own macOS 27.2 IPSW / Preboot,
  kept private outside git):
  - `sptm.bin`
  - `txm.bin`
  - `trustcache.bin`
  - `kernelcache.release.mac16j` (decompressed; T6041 has no Exclaves / `Ap,cL4` in 27.2)
- **SSH access** to macOS enabled (System Settings → General → Sharing → Remote Login).

---

## Part 1 — Build `aura` and `auractl` (one-time per `aura` change)

### 1.1 Build `aura` on the Linux tether host

If Arch does not install `rust-src` globally, unpack the matching `rust-src` package locally and
point Cargo at it with `__CARGO_TESTS_ONLY_SRC_ROOT`:

```sh
cd /path/to/aura-sptm
__CARGO_TESTS_ONLY_SRC_ROOT=/path/to/rust-src/usr/lib/rustlib/src/rust/library \
  make -j$(nproc) USE_CLANG=1 BUILDSTD=1 CHAINLOADING=1 \
  SPTM_VIRT=1 AURACTL=1 LAB_PROXY=1 EXTRA_CFLAGS=-Oz
```

Why each flag matters:
- `CHAINLOADING=1` + `SPTM_VIRT=1`: omits Linux `kboot` so `_end` stays below DCP's `__OS_LOG`
  buffer (`_end = 0x12c000`, `_file_vital_end < _file_limit = 0x120000`).
- `LAB_PROXY=1`: **required** in `CHAINLOADING=1` builds so Stage 1 enters the USB proxy without
  printing *"No next stage could be started, and this build gives no USB host a proxy."*
- `AURACTL=1`: enables the 2M-record trace ring and guest `auractl` interface.

Verify the generated Mach-O Stage 1 before enrolling:
- `build/aura-boot.macho` must have `kcbz : 0` (`kmutil inspect -z -B aura-boot.macho --show-mach-boot-properties` on macOS).
- Record its MD5 (`md5sum build/aura-boot.macho`).

### 1.2 Stage `aura-boot.macho` and `auractl` on the Mac

1. Copy `build/aura-boot.macho` onto a FAT partition Recovery can mount (for example the Omarchy
   ESP as `/boot/efi/aura-boot-lab.macho`). Note: macOS 26/27 may fail to mount FAT volumes from
   normal macOS; copying into `/boot/efi/` while booted in Omarchy is reliable, and 1TR's
   `diskutil mount` mounts it cleanly.
2. On macOS, compile the guest-side `auractl` DCC binary (runs **without `sudo`** via the DCC
   transport when the guest is booted with `AURA_AURACTL_DCC=1`):
   ```sh
   clang -O2 -o ~/auractl-dcc tools/auractl/auractl.c tools/auractl/auractl_dcc.c
   ```

---

## Part 2 — Enable the Hypervisor on `Macintosh HD`

> **Pitfall #1 (FileVault):** `aura` skips iBoot's pre-boot FileVault unlock screen. If FileVault
> is enabled, macOS boots all 16 cores and then panics in `mount-phase-2` with
> `apfs_keybag_unlock_record_tag: failed to unwrap volume key, err = 0xe00002e2 (tag = 2)`.
> On Apple Silicon, disabling FileVault only swaps the SEP key wrapper (takes ~2 seconds; no slow
> disk decryption) and re-enabling it afterward also takes ~2 seconds.

> **Pitfall #2 (Paired 1TR):** `bputil` and `kmutil` refuse unless 1TR is **paired** with
> `Macintosh HD`. Always make `Macintosh HD` the default startup disk first, do a full **Shut Down**
> (not Restart), and enter Recovery by holding the power button.

### 2.1 Prepare macOS (FileVault off + default startup disk)

1. Boot into native macOS.
2. Check and temporarily disable FileVault (~2 seconds):
   ```sh
   fdesetup status
   sudo fdesetup disable
   fdesetup status   # confirm: FileVault is Off.
   ```
3. Note the APFS Volume Group UUID of `Macintosh HD` (`<GROUP_UUID>`):
   ```sh
   diskutil apfs list | grep -B2 -A4 "Macintosh HD"
   ```
4. Set **`Macintosh HD`** as the Startup Disk (System Settings → General → Startup Disk, or
   `sudo bless --mount "/Volumes/Macintosh HD" --setBoot`).
5. **Apple menu → Shut Down** (full power-off so the next 1TR is paired with `Macintosh HD`).

### 2.2 Enroll `aura-boot-lab.macho` in paired 1TR

1. Press and **hold the power button** until *"Loading startup options"* → **Options** → authenticate.
2. Open **Utilities → Startup Security Utility** → select **`Macintosh HD`** → **Security Policy…**
   → **Reduced Security** → **OK**.
   *(Required before `bputil -nc`; running `bputil -nc` from Full Security prints an error.)*
3. Open **Utilities → Terminal** and verify pairing:
   ```sh
   bputil -d -v <GROUP_UUID>
   ```
   Confirm `OS Pairing Status: Paired` and `One True RecoveryOS: True`.
4. Disable Kernel CTRR (`sip2`), mount the ESP, verify MD5, and enroll `aura-boot-lab.macho`:
   ```sh
   bputil -nc -v <GROUP_UUID>
   diskutil list                                 # locate the EFI partition, e.g. disk0s4
   diskutil mount disk0s4                        # mounts at "/Volumes/EFI - OMARC"
   md5 -q "/Volumes/EFI - OMARC/aura-boot-lab.macho"
   kmutil configure-boot -c "/Volumes/EFI - OMARC/aura-boot-lab.macho" -v "/Volumes/Macintosh HD"
   ```
   Confirm `bputil -d -v <GROUP_UUID>` shows:
   - `Security Mode: Permissive`
   - `Kernel CTRR Status: Disabled` (`sip2: 1`)
   - Custom boot object (`coih`) present
5. Run `reboot`. The Mac will land on the `aura` Stage 1 USB proxy screen.

---

## Part 3 — Boot macOS 27.2 as an SPTM-virt Guest & Capture Traces

> **Pitfall #3 (`lsusb -v` hangs `aura`'s DWC3 gadget):** Do **not** run `lsusb -v` against
> `1209:316d` while `aura` is in proxy mode — sending raw USB control transfers wedges
> `/dev/ttyACM0` (`precheck failed (rc=124)`). Discover the device strictly through
> `/dev/serial/by-id/*aura_uartproxy*-if00` and `/sys/bus/usb/devices/*/devnum`.

> **Pitfall #4 (`chainload.py` toolchain on x86_64 Arch hosts):** Export `USE_CLANG=1` and
> `ARCH=aarch64-linux-gnu` so `aura.asm` uses `clang` instead of looking for
> `aarch64-linux-gnu-gcc`.

### 3.1 Launch the guest from the Linux tether host

Connect the USB-C cable to the DFU port and run your local launch script (kept outside git, e.g.
`~/oms43-private/run-cam-guest.sh`), which:
1. Waits for `/dev/serial/by-id/*aura_uartproxy*-if00` (no `lsusb -v`).
2. Optionally chainloads an updated `build/aura.bin` in place via
   `USE_CLANG=1 ARCH=aarch64-linux-gnu python3 proxyclient/tools/chainload.py -r --vector-only build/aura.bin`
   (no need to re-enroll in 1TR when iterating on `aura` C code!).
3. Starts `sptm_vuart_tail.py` on `*-if02` (`DTR=1`) to log XNU's serial console.
4. Launches `run_guest_sptm.py` with:
   ```sh
   AURA_OS_LONG_VERSION="26.2.123.0.0,0"
   AURA_XNU_ENTRY=1
   AURA_AURACTL_DCC=1
   AURA_CAM_TRACE=1
   AURA_KEEP_ANE=1
   AURA_XNU_SERIAL=uart0
   AURA_HIDE_DOCKCHANNEL=1
   AURA_WFI_WATCH=1
   AURA_TAIL_SECS=1700
   AURA_TAIL_IDLE=0
   ```

macOS 27.2 reaches the desktop and SSH on all 16 cores in ~25–35 seconds.

### 3.2 Capture & decode traces over SSH (no `sudo` needed with `auractl-dcc`)

```sh
# 1. Clear ring and mark start
ssh <macos-host> '~/auractl-dcc clear && ~/auractl-dcc mark start 1 && ~/auractl-dcc status'

# 2. Run the workload on the Mac (e.g. QuickTime / macos-capture)

# 3. Stop, read, copy, and decode locally
ssh <macos-host> '~/auractl-dcc mark stop 2 && ~/auractl-dcc read /tmp/trace.trc'
scp <macos-host>:/tmp/trace.trc ~/oms43-private/trace.trc
python3 /path/to/aura-sptm/tools/auractl/cam_decode.py \
  ~/oms43-private/trace.trc ~/oms43-private/decoded/
```

To test a newly rebuilt `aura.bin` without touching Recovery:
1. Hit **Ctrl-C** on the tether host, restart the launch script (with chainloading enabled), and
   click **Apple menu → Restart** on macOS.
2. Stage 1 reboots cleanly into the USB proxy, chainloads the new `build/aura.bin` in ~2 seconds,
   and boots straight back to macOS desktop.

---

## Part 4 — Disable the Hypervisor and Restore the Mac

> **Pitfall #5 (Startup Security Utility refuses under Permissive + `coih`):** While a custom boot
> object is enrolled, the Startup Security Utility GUI prints *"security settings cannot be
> changed"*. Always restore from **Utilities → Terminal** using `bputil -f`.

1. Clean temporary files on macOS (`rm -f /tmp/*.trc ~/auractl-dcc ~/auractl-xnu`), hit **Ctrl-C**
   on the tether host, and unplug the USB-C cable.
2. On the Mac: **Apple menu → Shut Down**, then **hold the power button** → **Options** →
   authenticate → **Utilities → Terminal**:
   ```sh
   bputil -f -v <GROUP_UUID>
   reboot
   ```
   This restores **Full Security**, re-enables Kernel CTRR, clears `coih`, and restores Apple's
   native macOS boot object on `Macintosh HD`.
3. Boot into native macOS and re-enable FileVault (~2 seconds):
   ```sh
   sudo fdesetup enable
   fdesetup status   # confirm: FileVault is On.
   ```
4. Switch the default startup disk back to **Omarchy**:
   - **Apple menu → Shut Down** → **hold power button** → hold **Option** while clicking **Omarchy**
     (*"Always Use"*).
5. Back in Omarchy, remove the temporary Stage 1 file from the ESP:
   ```sh
   sudo rm -f /boot/efi/aura-boot-lab.macho
   ```
