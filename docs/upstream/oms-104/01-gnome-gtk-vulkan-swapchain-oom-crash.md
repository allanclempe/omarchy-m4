# Draft issue: `gitlab.gnome.org/GNOME/gtk`

**Title:** Vulkan backend segfaults in `vkAcquireNextImageKHR(VK_NULL_HANDLE)` when `vkCreateSwapchainKHR` fails with `VK_ERROR_OUT_OF_DEVICE_MEMORY` during post-realize swapchain recreation

## Description

### Summary

In GTK 4.24 (`gtk4 1:4.24.2-1` on Arch Linux ARM / Wayland), when `vkCreateSwapchainKHR` returns `VK_ERROR_OUT_OF_DEVICE_MEMORY` during **initial realize**, GTK logs a warning and cleanly falls back to `GskGLRenderer`.

However, when `vkCreateSwapchainKHR` returns `VK_ERROR_OUT_OF_DEVICE_MEMORY` during **post-realize swapchain recreation** (for example on configure, resize, scale change, wake, or output hotplug under memory pressure), GDK logs:

```
Gdk-WARNING: Could not create swapchain for this surface: A device memory allocation has failed. (VK_ERROR_OUT_OF_DEVICE_MEMORY)
```

and then proceeds to call `vkAcquireNextImageKHR` with `swapchain == VK_NULL_HANDLE`, crashing the application immediately with `SIGSEGV` (`si_addr=0x2d8`).

### Why this happens in practice

On Apple Silicon systems using Mesa's Honeykrisp Vulkan driver (`vulkan-aurora` / `vulkan-asahi`), the driver enforces a memory reserve and rejects `vkCreateSwapchainKHR` with `VK_ERROR_OUT_OF_DEVICE_MEMORY` whenever `MemAvailable` drops below the reserve (for example under zram memory pressure). Any GTK4 application recreating its swapchain then segfaults instead of handling the failed swapchain creation gracefully.

The shim triggers the crash without depending on Honeykrisp's memory-reserve heuristic, by forcing `vkCreateSwapchainKHR` to return `VK_ERROR_OUT_OF_DEVICE_MEMORY` on the second call. (Tested on Apple Silicon with Honeykrisp below; run with lavapipe `VK_DRIVER_FILES=/usr/share/vulkan/icd.d/lvp_icd.aarch64.json` before filing if a second driver confirmation is wanted.)

### Minimal reproducer

Compile a small `LD_PRELOAD` shim that intercepts `vkCreateSwapchainKHR` (both direct symbol and via `vkGetDeviceProcAddr`) and returns `VK_ERROR_OUT_OF_DEVICE_MEMORY` (`-2`) starting from the `N`-th call (`OMS104_FAIL_FROM`):

```c
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

typedef int32_t VkResult;
typedef void (*PFN_vkVoidFunction)(void);
typedef VkResult (*PFN_vkCreateSwapchainKHR)(void *, const void *, const void *, void *);
typedef PFN_vkVoidFunction (*PFN_vkGetDeviceProcAddr)(void *, const char *);

static PFN_vkCreateSwapchainKHR real_create;
static int call_count;

static int fail_from(void) {
  const char *s = getenv("OMS104_FAIL_FROM");
  return s ? atoi(s) : 2;
}

VkResult vkCreateSwapchainKHR(void *dev, const void *ci, const void *alloc, void *sc) {
  if (!real_create)
    real_create = (PFN_vkCreateSwapchainKHR)dlsym(RTLD_NEXT, "vkCreateSwapchainKHR");
  if (++call_count >= fail_from())
    return -2; /* VK_ERROR_OUT_OF_DEVICE_MEMORY */
  return real_create(dev, ci, alloc, sc);
}

PFN_vkVoidFunction vkGetDeviceProcAddr(void *dev, const char *name) {
  static PFN_vkGetDeviceProcAddr real_gdpa;
  if (!real_gdpa)
    real_gdpa = (PFN_vkGetDeviceProcAddr)dlsym(RTLD_NEXT, "vkGetDeviceProcAddr");
  PFN_vkVoidFunction fn = real_gdpa(dev, name);
  if (name && strcmp(name, "vkCreateSwapchainKHR") == 0) {
    real_create = (PFN_vkCreateSwapchainKHR)fn;
    return (PFN_vkVoidFunction)vkCreateSwapchainKHR;
  }
  return fn;
}
```

Build and run against any GTK4 app (e.g. `papers`):

```sh
gcc -shared -fPIC -O2 -o /tmp/vkfail.so vkfail.c -ldl

# Fails on call #1 (initial realize) -> falls back to GskGLRenderer cleanly:
GSK_RENDERER=vulkan OMS104_FAIL_FROM=1 LD_PRELOAD=/tmp/vkfail.so papers

# Fails on call #2 (post-realize swapchain recreation) -> SIGSEGV (exit 139, si_addr=0x2d8):
GSK_RENDERER=vulkan OMS104_FAIL_FROM=2 LD_PRELOAD=/tmp/vkfail.so papers
```

### Expected behavior

If `vkCreateSwapchainKHR` fails during swapchain recreation, GDK should guard against `swapchain == VK_NULL_HANDLE` (skipping the frame, retrying on the next configure/frame, or falling back cleanly) rather than passing `VK_NULL_HANDLE` to `vkAcquireNextImageKHR`.

### Environment

- GTK: `4.24.2` (`gtk4 1:4.24.2-1`, Arch Linux ARM)
- Compositor: Hyprland (Wayland)
- Tested on Apple Silicon (`apple,j313` M1 Air, `apple,j314s` M1 Pro, `apple,j616c` M4 Max) with `mesa-aurora` / `vulkan-aurora` `26.3.0_devel.20261201` and `27.0.0_devel.20261211`.
