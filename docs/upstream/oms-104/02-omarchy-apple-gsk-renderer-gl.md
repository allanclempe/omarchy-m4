# Draft PR: `omacom/omarchy`

**Title:** `Default GSK_RENDERER=gl on Apple Silicon to avoid GTK4 Vulkan swapchain crashes`

**Patch:** `patches/omarchy-apple-gsk-renderer-gl.patch` (base `58d480eb77e86707e58415b51144bfde0207b408`)

## Body

### What
- Add `default/hypr/apple.lua` (required from `default/hypr/envs.lua` next to `default/hypr/nvidia.lua`) setting `hl.env("GSK_RENDERER", "gl")` unconditionally on Apple Silicon (`omarchy-hw-aarch64-apple`), matching `default/hypr/nvidia.lua`.
- Add a test case to `test/shell.d/hyprland-default-config-test.sh` verifying Apple Silicon sets `GSK_RENDERER=gl` unconditionally (including when already present in the environment) and leaves non-Apple platforms untouched.

### Why
Fixes #17932.

GTK 4.24 defaults to the Vulkan renderer. On Apple Silicon, Mesa's Honeykrisp driver rejects `vkCreateSwapchainKHR` with `VK_ERROR_OUT_OF_DEVICE_MEMORY` when `MemAvailable` drops below its reserve (common under Omarchy's zram tuning). When that happens during post-realize swapchain recreation (configure, resize, scale change, wake, output hotplug), GTK 4.24 passes `VK_NULL_HANDLE` to `vkAcquireNextImageKHR` and segfaults (`si_addr=0x2d8`), crashing GTK4 apps (Gliff, Strata, Nautilus, Papers, omamail).

Upstream GTK bug report: `<link to GNOME/gtk issue from 01-gnome-gtk-vulkan-swapchain-oom-crash.md>`.

This is a platform workaround gated on a fixed `gtk4` release, mirroring `default/hypr/nvidia.lua`. Users who want Vulkan can override `GSK_RENDERER` with `hl.env("GSK_RENDERER", "vulkan")` in `~/.config/hypr/hyprland.lua` (which loads after `default.hypr.omarchy`), and removing that line restores `gl` on reload.

`bin/omarchy-system-session` requires no changes: `cmd_finalize()` already runs `dbus-update-activation-environment --systemd --all`, propagating `GSK_RENDERER=gl` to `systemd --user` and D-Bus-activated services.

### Testing
- Offline Lua tests:
  - `bash test/shell.d/hyprland-default-config-test.sh` — PASS
  - `bash test/shell.d/hyprland-monitor-settings-test.sh` — PASS
- Deterministic fault injection on 3 Apple Silicon Macs (`apple,j313` M1 Air, `apple,j314s` M1 Pro, `apple,j616c` M4 Max) running `/usr/bin/papers` (`gtk4 1:4.24.2-1`) with an `LD_PRELOAD` shim returning `VK_ERROR_OUT_OF_DEVICE_MEMORY` from `vkCreateSwapchainKHR`:
  - `GSK_RENDERER=vulkan` (fail from call #2): reproduces `SIGSEGV` (`si_addr=0x2d8`) on all 3 Macs.
  - `GSK_RENDERER=gl` (fail from call #1): launches cleanly on `GskGLRenderer` (`libGLESv2.so.2.1.0`, zero `libvulkan_asahi.so` mapped) on all 3 Macs, including HiDPI `scale=2` and wide-gamut `cm=edid`.
  - `GSK_RENDERER=vulkan` (no shim): launches cleanly on `GskVulkanRenderer` on all 3 Macs.
