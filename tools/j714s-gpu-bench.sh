#!/bin/bash
# Read-only Apple Silicon (M5 Pro J714s / M4 Max J616c) GPU performance audit
# and optional live Vulkan microbenchmark helper (OMS-86, JOURNEY-M5 M5.15).
#
# Checks:
#   1. GPU power/frequency telemetry (sysfs agx_stats, idle_off_delay_ms, platform-profile)
#   2. Vulkan driver identity (Borealis driverID 35 / Honeykrisp 26) and pure
#      DEVICE_LOCAL (flags=0x1, DRM_ASAHI_BIND_CACHED) memory type availability
#   3. Installed omarchy-m-test gpu-benchmark Borealis (driverID 35) compatibility
#      (gpu_benchmark.py, gpu_native/launcher.py, and gpu_native/benchmark.c when present)
#   4. Optional live Vulkan microbenchmarks (--run-bench): race-free SSBO ping-pong
#      barrier chains (4 KiB..4 MiB) and cross-WG atomic chains (median of 15 runs,
#      with --ab-weak-barrier A/B vs BRL_PERFTEST=fullcdmbarrier) plus optional
#      vkmark headless (--with-vkmark)
#
# Never runs sudo, never modifies host files or packages, and never prints
# hostnames, usernames, home paths, or serial numbers.
#
# Usage:
#   bash tools/j714s-gpu-bench.sh \
#     [--vk-probe-json PATH] [--gpu-sysfs PATH] [--power-profile PATH] \
#     [--pkg-dir PATH ...] [--require-cached-bind] [--require-borealis-bench] \
#     [--run-bench] [--ab-weak-barrier] [--with-vkmark] [--json]
#
# Exit codes:
#   0  all required checks pass (and benchmarks succeeded if --run-bench)
#   1  one or more required checks or benchmark steps failed
#   2  usage error (including --json combined with --run-bench/--ab-weak-barrier/--with-vkmark)
set -euo pipefail

vk_probe_json=${VK_PROBE_JSON:-}
gpu_sysfs=${GPU_SYSFS:-}
power_profile_path=${POWER_PROFILE_PATH:-/sys/class/platform-profile/platform-profile-0/profile}
require_cached_bind=0
require_borealis_bench=0
run_bench=0
ab_weak_barrier=0
with_vkmark=0
json_out=0
declare -a pkg_dirs=()

usage() {
  cat >&2 <<'EOF'
usage: j714s-gpu-bench.sh [--vk-probe-json PATH] [--gpu-sysfs PATH]
         [--power-profile PATH] [--pkg-dir PATH ...]
         [--require-cached-bind] [--require-borealis-bench]
         [--run-bench] [--ab-weak-barrier] [--with-vkmark] [--json]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --vk-probe-json)
      (($# >= 2)) || usage
      vk_probe_json=$2
      shift
      ;;
    --gpu-sysfs)
      (($# >= 2)) || usage
      gpu_sysfs=$2
      shift
      ;;
    --power-profile)
      (($# >= 2)) || usage
      power_profile_path=$2
      shift
      ;;
    --pkg-dir)
      (($# >= 2)) || usage
      pkg_dirs+=("$2")
      shift
      ;;
    --require-cached-bind)
      require_cached_bind=1
      ;;
    --require-borealis-bench)
      require_borealis_bench=1
      ;;
    --run-bench)
      run_bench=1
      ;;
    --ab-weak-barrier)
      ab_weak_barrier=1
      run_bench=1
      ;;
    --with-vkmark)
      with_vkmark=1
      run_bench=1
      ;;
    --json)
      json_out=1
      ;;
    -h|--help)
      usage
      ;;
    *)
      printf 'unknown option: %s\n' "$1" >&2
      usage
      ;;
  esac
  shift
done

if (( json_out && run_bench )); then
  printf 'error: --json cannot be combined with --run-bench, --ab-weak-barrier, or --with-vkmark\n' >&2
  exit 2
fi

sanitize_path() {
  local p=$1
  local home_dir=${HOME:-}
  if [[ -n $home_dir && $p == "$home_dir"/* ]]; then
    printf '~/%s' "${p#"$home_dir"/}"
  elif [[ -n $home_dir && $p == "$home_dir" ]]; then
    printf '~'
  elif [[ $p == /home/*/* ]]; then
    printf '<home>/%s' "${p#/home/*/}"
  else
    printf '%s' "$p"
  fi
}

# Locate GPU platform sysfs if not provided
if [[ -z $gpu_sysfs ]]; then
  shopt -s nullglob
  for cand in /sys/devices/platform/soc/*.gpu /sys/devices/platform/*.gpu; do
    if [[ -d $cand ]]; then
      gpu_sysfs=$cand
      break
    fi
  done
  shopt -u nullglob
fi

# Read sysfs telemetry
idle_off_delay_ms=""
achieved_freq_hz=""
pstate=""
power_profile=""

if [[ -n $gpu_sysfs && -r $gpu_sysfs/idle_off_delay_ms ]]; then
  idle_off_delay_ms=$(tr -d '[:space:]' <"$gpu_sysfs/idle_off_delay_ms" || true)
fi
if [[ -n $gpu_sysfs && -r $gpu_sysfs/agx_stats ]]; then
  achieved_freq_hz=$(awk '$1 == "achieved_frequency_hz" && $2 ~ /^[0-9]+$/ { print $2; exit }' "$gpu_sysfs/agx_stats" || true)
  pstate=$(awk '$1 == "pstate" && $2 ~ /^[0-9]+$/ { print $2; exit }' "$gpu_sysfs/agx_stats" || true)
fi
if [[ -r $power_profile_path ]]; then
  power_profile=$(tr -d '[:space:]' <"$power_profile_path" || true)
fi

# Probe Vulkan via JSON fixture or live libvulkan.so.1
probe_json_data=""
if [[ -n $vk_probe_json ]]; then
  if [[ ! -r $vk_probe_json ]]; then
    printf 'FAIL: cannot read --vk-probe-json fixture: %s\n' "$(sanitize_path "$vk_probe_json")" >&2
    exit 1
  fi
  probe_json_data=$(cat "$vk_probe_json")
else
  probe_json_data=$(python3 - <<'PY' 2>/dev/null || printf '{"ok":false,"error":"probe-failed"}\n'
import ctypes, json

try:
    vk = ctypes.CDLL("libvulkan.so.1")
except OSError:
    print(json.dumps({"ok": False, "error": "libvulkan-unavailable"}))
    raise SystemExit(0)

class VkAppInfo(ctypes.Structure):
    _fields_ = [("sType", ctypes.c_int), ("pNext", ctypes.c_void_p),
                ("pApp", ctypes.c_char_p), ("appVer", ctypes.c_uint32),
                ("pEng", ctypes.c_char_p), ("engVer", ctypes.c_uint32),
                ("apiVer", ctypes.c_uint32)]

class VkInstCI(ctypes.Structure):
    _fields_ = [("sType", ctypes.c_int), ("pNext", ctypes.c_void_p),
                ("flags", ctypes.c_uint32), ("pApp", ctypes.POINTER(VkAppInfo)),
                ("lc", ctypes.c_uint32), ("ln", ctypes.c_void_p),
                ("ec", ctypes.c_uint32), ("en", ctypes.c_void_p)]

class VkMemType(ctypes.Structure):
    _fields_ = [("propertyFlags", ctypes.c_uint32), ("heapIndex", ctypes.c_uint32)]

class VkMemHeap(ctypes.Structure):
    _fields_ = [("size", ctypes.c_uint64), ("flags", ctypes.c_uint32), ("pad", ctypes.c_uint32)]

class VkPhysMemProps(ctypes.Structure):
    _fields_ = [("typeCount", ctypes.c_uint32), ("types", VkMemType * 32),
                ("heapCount", ctypes.c_uint32), ("heaps", VkMemHeap * 16)]

class VkDriverProps(ctypes.Structure):
    _fields_ = [("sType", ctypes.c_int), ("pNext", ctypes.c_void_p),
                ("driverID", ctypes.c_uint32), ("driverName", ctypes.c_char * 256),
                ("driverInfo", ctypes.c_char * 256), ("conf", ctypes.c_uint8 * 4)]

class VkPhysProps(ctypes.Structure):
    _fields_ = [("apiVersion", ctypes.c_uint32), ("driverVersion", ctypes.c_uint32),
                ("vendorID", ctypes.c_uint32), ("deviceID", ctypes.c_uint32),
                ("deviceType", ctypes.c_uint32), ("deviceName", ctypes.c_char * 256),
                ("uuid", ctypes.c_uint8 * 16), ("pad", ctypes.c_uint8 * 560)]

class VkPhysProps2(ctypes.Structure):
    _fields_ = [("sType", ctypes.c_int), ("pNext", ctypes.c_void_p),
                ("properties", VkPhysProps)]

vk.vkCreateInstance.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p]
vk.vkEnumeratePhysicalDevices.argtypes = [ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p]
vk.vkGetPhysicalDeviceProperties2.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
vk.vkGetPhysicalDeviceMemoryProperties.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
vk.vkDestroyInstance.argtypes = [ctypes.c_void_p, ctypes.c_void_p]

app = VkAppInfo(0, None, b"j714s-gpu-bench", 1, b"j714s-gpu-bench", 1, (1 << 22) | (3 << 12))
ci = VkInstCI(1, None, 0, ctypes.pointer(app), 0, None, 0, None)
inst = ctypes.c_void_p()
if vk.vkCreateInstance(ctypes.byref(ci), None, ctypes.byref(inst)) != 0:
    print(json.dumps({"ok": False, "error": "vkCreateInstance-failed"}))
    raise SystemExit(0)

n = ctypes.c_uint32(0)
vk.vkEnumeratePhysicalDevices(inst, ctypes.byref(n), None)
if n.value == 0:
    vk.vkDestroyInstance(inst, None)
    print(json.dumps({"ok": False, "error": "no-physical-device"}))
    raise SystemExit(0)

devs = (ctypes.c_void_p * n.value)()
vk.vkEnumeratePhysicalDevices(inst, ctypes.byref(n), devs)
chosen = devs[0]
chosen_dp = None
chosen_p2 = None
for i in range(n.value):
    dp = VkDriverProps(1000196000, None)
    p2 = VkPhysProps2(1000059001, ctypes.addressof(dp))
    vk.vkGetPhysicalDeviceProperties2(devs[i], ctypes.byref(p2))
    if p2.properties.deviceType in (1, 2):
        chosen, chosen_dp, chosen_p2 = devs[i], dp, p2
        break
    if chosen_p2 is None:
        chosen, chosen_dp, chosen_p2 = devs[i], dp, p2

mp = VkPhysMemProps()
vk.vkGetPhysicalDeviceMemoryProperties(chosen, ctypes.byref(mp))
mem_types = [{"heap": int(mp.types[i].heapIndex), "flags": int(mp.types[i].propertyFlags)}
             for i in range(mp.typeCount)]
api = chosen_p2.properties.apiVersion
out = {
    "ok": True,
    "device_name": chosen_p2.properties.deviceName.decode("utf-8", errors="replace").rstrip("\x00"),
    "vendor_id": int(chosen_p2.properties.vendorID),
    "device_id": int(chosen_p2.properties.deviceID),
    "device_type": int(chosen_p2.properties.deviceType),
    "driver_id": int(chosen_dp.driverID),
    "driver_name": chosen_dp.driverName.decode("utf-8", errors="replace").rstrip("\x00"),
    "api_version": f"{(api >> 22) & 0x7f}.{(api >> 12) & 0x3ff}.{api & 0xfff}",
    "mem_types": mem_types,
}
vk.vkDestroyInstance(inst, None)
print(json.dumps(out))
PY
)
fi

# Inspect installed omarchy-m-test gpu-benchmark Borealis compatibility
if ((${#pkg_dirs[@]} == 0)); then
  for d in /usr/lib/python*/site-packages/omarchy_m_test \
           /usr/local/lib/python*/site-packages/omarchy_m_test \
           "${HOME:-/nonexistent}/.local/share/omarchy-m-test/omarchy_m_test"; do
    [[ -d $d ]] && pkg_dirs+=("$d")
  done
fi

cli_checked=0
cli_borealis_ok=0
cli_borealis_missing=0
declare -a cli_details=()

check_borealis_py() {
  local path=$1
  python3 - "$path" <<'PY'
import re, sys
from pathlib import Path
txt = Path(sys.argv[1]).read_text(errors="replace")
# Reject legacy hardcoded Honeykrisp-only check
if re.search(r"""driver_id['"]?\]?\s*!=\s*26\b""", txt):
    raise SystemExit(1)
# Require explicit Borealis driver ID (35) admission in NATIVE_DRIVER_IDS or driver_id check
if re.search(r"""^\s*NATIVE_DRIVER_IDS\s*=\s*[\(\[][^\)\]]*\b35\b""", txt, re.M):
    raise SystemExit(0)
if re.search(r"""driver_id['"]?\]?\s*(?:in|not\s+in)\s*[\(\[][^\)\]]*\b35\b""", txt):
    raise SystemExit(0)
raise SystemExit(1)
PY
}

check_borealis_c() {
  local path=$1
  python3 - "$path" <<'PY'
import re, sys
from pathlib import Path
txt = Path(sys.argv[1]).read_text(errors="replace")
# Require an actual driverID comparison against Borealis (35), not merely an unused macro definition
if re.search(r"""driverID\s*==\s*(?:BENCH_DRIVER_ID_AURORA_BOREALIS|VK_DRIVER_ID_AURORA_BOREALIS|(?:\(\s*VkDriverId\s*\)\s*)?35\b)""", txt):
    raise SystemExit(0)
raise SystemExit(1)
PY
}

for d in "${pkg_dirs[@]}"; do
  if [[ -r $d/gpu_benchmark.py || -r $d/gpu_native/launcher.py ]]; then
    cli_checked=$((cli_checked + 1))
    has_gb=0
    has_ln=0
    has_c=1
    if [[ -r $d/gpu_benchmark.py ]] && check_borealis_py "$d/gpu_benchmark.py"; then
      has_gb=1
    fi
    if [[ -r $d/gpu_native/launcher.py ]] && check_borealis_py "$d/gpu_native/launcher.py"; then
      has_ln=1
    fi
    if [[ -r $d/gpu_native/benchmark.c ]] && ! check_borealis_c "$d/gpu_native/benchmark.c"; then
      has_c=0
    fi
    if (( has_gb && has_ln && has_c )); then
      cli_borealis_ok=$((cli_borealis_ok + 1))
      cli_details+=("ok:$(sanitize_path "$d")")
    else
      cli_borealis_missing=$((cli_borealis_missing + 1))
      cli_details+=("missing-borealis-driver-id-35:$(sanitize_path "$d")")
    fi
  fi
done

# Parse Vulkan probe and evaluate checks via Python
eval_status=0
python3 - \
  "$probe_json_data" \
  "$idle_off_delay_ms" \
  "$achieved_freq_hz" \
  "$pstate" \
  "$power_profile" \
  "$require_cached_bind" \
  "$require_borealis_bench" \
  "$cli_checked" \
  "$cli_borealis_ok" \
  "$cli_borealis_missing" \
  "$json_out" \
  "${cli_details[@]+"${cli_details[@]}"}" <<'PY' || eval_status=$?
import json, sys

probe_raw = sys.argv[1]
idle_off_ms = sys.argv[2]
freq_hz = sys.argv[3]
pstate = sys.argv[4]
power_profile = sys.argv[5]
req_cached = sys.argv[6] == "1"
req_borealis_cli = sys.argv[7] == "1"
cli_checked = int(sys.argv[8])
cli_ok = int(sys.argv[9])
cli_missing = int(sys.argv[10])
json_out = sys.argv[11] == "1"
cli_details = sys.argv[12:]

try:
    vk = json.loads(probe_raw)
except json.JSONDecodeError:
    vk = {"ok": False, "error": "invalid-json"}

issues = []
notes = []

if not vk.get("ok"):
    issues.append(f"vulkan probe failed: {vk.get('error', 'unknown')}")
    cached_dev = False
    driver_id = None
    mem_types = []
else:
    driver_id = vk.get("driver_id")
    mem_types = vk.get("mem_types", [])
    cached_dev = any(mt.get("flags") == 1 for mt in mem_types)
    if driver_id not in (26, 35):
        issues.append(f"non-native Apple Vulkan driver_id={driver_id} ({vk.get('driver_name', 'unknown')})")
    if not cached_dev:
        msg = "pure DEVICE_LOCAL (flags=0x1, DRM_ASAHI_BIND_CACHED) memory type absent (memTypeCount=%d)" % len(mem_types)
        if req_cached:
            issues.append(msg)
        else:
            notes.append(msg)

if cli_missing > 0:
    msg = f"omarchy-m-test gpu-benchmark missing Borealis driver_id=35 support in {cli_missing}/{cli_checked} install(s)"
    if req_borealis_cli:
        issues.append(msg)
    else:
        notes.append(msg)
elif req_borealis_cli and cli_checked == 0:
    issues.append("no omarchy-m-test installation found to verify Borealis gpu-benchmark support")

summary = {
    "status": "fail" if issues else "pass",
    "vulkan": {
        "ok": bool(vk.get("ok")),
        "device_name": vk.get("device_name"),
        "driver_id": driver_id,
        "driver_name": vk.get("driver_name"),
        "api_version": vk.get("api_version"),
        "mem_type_count": len(mem_types),
        "cached_device_local": cached_dev,
    },
    "sysfs": {
        "idle_off_delay_ms": int(idle_off_ms) if idle_off_ms.isdigit() else None,
        "achieved_frequency_hz": int(freq_hz) if freq_hz.isdigit() else None,
        "pstate": int(pstate) if pstate.isdigit() else None,
        "power_profile": power_profile or None,
    },
    "omarchy_m_test_gpu_benchmark": {
        "checked": cli_checked,
        "borealis_supported": cli_ok,
        "missing_borealis": cli_missing,
        "details": cli_details,
    },
    "notes": notes,
    "issues": issues,
}

if json_out:
    print(json.dumps(summary, indent=2))
else:
    print("=== Apple Silicon GPU Perf Audit (OMS-86) ===")
    if vk.get("ok"):
        print(f"Vulkan device : {vk.get('device_name')} (driverID={driver_id} {vk.get('driver_name')}, API {vk.get('api_version')})")
        print(f"Memory types  : {len(mem_types)} (cached DEVICE_LOCAL flags=0x1: {'YES' if cached_dev else 'NO'})")
    else:
        print(f"Vulkan device : UNAVAILABLE ({vk.get('error', 'unknown')})")
    print(f"GPU telemetry : freq={freq_hz or 'N/A'} Hz  pstate={pstate or 'N/A'}  idle_off_delay_ms={idle_off_ms or 'N/A'}  profile={power_profile or 'N/A'}")
    if cli_checked:
        print(f"gpu-benchmark : {cli_ok}/{cli_checked} install(s) accept Borealis driver_id=35")
        for d in cli_details:
            print(f"  - {d}")
    else:
        print("gpu-benchmark : not checked (no omarchy-m-test install found)")
    for n in notes:
        print(f"NOTE: {n}")
    for e in issues:
        print(f"FAIL: {e}")
    print(f"RESULT: {'PASS' if not issues else 'FAIL'}")

raise SystemExit(1 if issues else 0)
PY

if (( eval_status != 0 )); then
  exit 1
fi

if (( ! run_bench )); then
  exit 0
fi

# Live microbenchmark mode (--run-bench)
for tool in gcc glslangValidator; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    printf 'FAIL: --run-bench requires %s in PATH\n' "$tool" >&2
    exit 1
  fi
done

tmpd=$(mktemp -d /tmp/j714s-gpu-bench.XXXXXX)
trap 'rm -rf "$tmpd"' EXIT

cat >"$tmpd/pp_step.comp" <<'EOF'
#version 450 core
layout(local_size_x = 64) in;
layout(set = 0, binding = 0) readonly buffer A { uint a[]; };
layout(set = 0, binding = 1) writeonly buffer B { uint b[]; };
layout(push_constant) uniform PC { uint addv; uint n; } pc;
void main() {
    uint i = gl_GlobalInvocationID.x;
    if (i < pc.n) b[i] = a[i] + pc.addv;
}
EOF

cat >"$tmpd/atomic_inc.comp" <<'EOF'
#version 450 core
layout(local_size_x = 64) in;
layout(set = 0, binding = 0) buffer Bins { uint bins[]; };
void main() {
    uint i = gl_GlobalInvocationID.x;
    atomicAdd(bins[i & 255u], 1u);
}
EOF

cat >"$tmpd/copy_ab.comp" <<'EOF'
#version 450 core
layout(local_size_x = 64) in;
layout(set = 0, binding = 0) readonly buffer A { uint a[]; };
layout(set = 0, binding = 1) writeonly buffer B { uint b[]; };
void main() {
    uint i = gl_GlobalInvocationID.x;
    b[i] = a[i];
}
EOF

for s in pp_step atomic_inc copy_ab; do
  if ! glslangValidator --target-env vulkan1.3 -V "$tmpd/$s.comp" -o "$tmpd/$s.spv" >/dev/null; then
    printf 'FAIL: glslangValidator failed on %s.comp\n' "$s" >&2
    exit 1
  fi
done

cat >"$tmpd/bench.c" <<'EOF'
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

typedef uint32_t VkFlags;
typedef uint32_t VkBool32;
typedef uint64_t VkDeviceSize;
typedef int32_t VkResult;
typedef void *VkInstance, *VkPhysicalDevice, *VkDevice, *VkQueue, *VkCommandPool, *VkCommandBuffer;
typedef void *VkFence, *VkBuffer, *VkDeviceMemory, *VkDescriptorSetLayout, *VkDescriptorPool;
typedef void *VkDescriptorSet, *VkPipelineLayout, *VkPipeline, *VkShaderModule, *VkQueryPool;

typedef struct { int s; const void *p; const char *a; uint32_t av; const char *e; uint32_t ev; uint32_t api; } VkAppInfo;
typedef struct { int s; const void *p; VkFlags f; const VkAppInfo *a; uint32_t lc; const char *const *ln; uint32_t ec; const char *const *en; } VkInstCI;
typedef struct { int s; const void *p; VkFlags f; uint32_t qfi; uint32_t qc; const float *pr; } VkDevQCI;
typedef struct { int s; const void *p; VkFlags f; uint32_t qcic; const VkDevQCI *qcis; uint32_t lc; const char *const *ln; uint32_t ec; const char *const *en; const void *ft; } VkDevCI;
typedef struct { uint32_t flags; uint32_t heap; } VkMemType;
typedef struct { uint64_t size; uint32_t flags; uint32_t pad; } VkMemHeap;
typedef struct { uint32_t typeCount; VkMemType types[32]; uint32_t heapCount; VkMemHeap heaps[16]; } VkPhysMemProps;
typedef struct { int s; void *p; uint32_t driverID; char driverName[256]; char driverInfo[256]; uint8_t conf[4]; } VkDriverProps;
/* Vulkan 1.x LP64 ABI verified against vulkan_core.h:
 * sizeof(VkPhysicalDeviceProperties) == 824, offsetof(limits.timestampPeriod) == 720,
 * sizeof(VkPhysicalDeviceProperties2) == 840, offsetof(properties) == 16. */
typedef struct {
  uint32_t apiVersion, driverVersion, vendorID, deviceID, deviceType;
  char deviceName[256];
  uint8_t pipelineCacheUUID[16];
  uint8_t pad_to_ts[428];
  float timestampPeriod;
  uint8_t rest[100];
} VkPhysProps;
typedef struct { int s; void *p; VkPhysProps props; } VkPhysProps2;
typedef struct { VkFlags queueFlags; uint32_t queueCount; uint32_t timestampValidBits; uint32_t minImageTransferGranularity[3]; } VkQFP;
_Static_assert(offsetof(VkPhysProps, timestampPeriod) == 720, "timestampPeriod offset");
_Static_assert(sizeof(VkPhysProps) == 824, "VkPhysicalDeviceProperties size");
_Static_assert(sizeof(VkPhysProps2) == 840, "VkPhysicalDeviceProperties2 size");
_Static_assert(offsetof(VkDriverProps, driverID) == 16, "driverID offset");
_Static_assert(offsetof(VkQFP, timestampValidBits) == 8 && sizeof(VkQFP) == 24, "VkQFP layout");
typedef struct { int s; const void *p; VkFlags f; VkDeviceSize sz; VkFlags u; int sh; uint32_t qfc; const uint32_t *qfi; } VkBufCI;
typedef struct { VkDeviceSize sz; VkDeviceSize al; uint32_t bits; } VkMemReq;
typedef struct { int s; const void *p; VkDeviceSize sz; uint32_t idx; } VkMemAI;
typedef struct { uint32_t b; int t; uint32_t c; VkFlags st; const void *sa; } VkDSLBind;
typedef struct { int s; const void *p; VkFlags f; uint32_t c; const VkDSLBind *bs; } VkDSLCI;
typedef struct { VkFlags st; uint32_t off; uint32_t sz; } VkPCRange;
typedef struct { int s; const void *p; VkFlags f; uint32_t slc; const VkDescriptorSetLayout *sls; uint32_t pcrc; const VkPCRange *pcrs; } VkPLCI;
typedef struct { int s; const void *p; VkFlags f; size_t sz; const uint32_t *code; } VkSMCI;
typedef struct { int s; const void *p; VkFlags f; VkFlags st; VkShaderModule m; const char *n; const void *sp; } VkPStageCI;
typedef struct { int s; const void *p; VkFlags f; VkPStageCI st; VkPipelineLayout pl; VkPipeline b; int32_t bi; } VkCompPCI;
typedef struct { int t; uint32_t c; } VkDPSize;
typedef struct { int s; const void *p; VkFlags f; uint32_t ms; uint32_t psc; const VkDPSize *pss; } VkDPCI;
typedef struct { int s; const void *p; VkDescriptorPool dp; uint32_t c; const VkDescriptorSetLayout *ls; } VkDSAI;
typedef struct { VkBuffer b; VkDeviceSize off; VkDeviceSize rng; } VkDescBufInfo;
typedef struct { int s; const void *p; VkDescriptorSet dst; uint32_t b; uint32_t el; uint32_t c; int t; const void *im; const VkDescBufInfo *bi; const void *tv; } VkWriteDS;
typedef struct { int s; const void *p; VkFlags f; uint32_t qfi; } VkCPCI;
typedef struct { int s; const void *p; VkCommandPool cp; int lv; uint32_t c; } VkCBAI;
typedef struct { int s; const void *p; VkFlags f; const void *inh; } VkCBBI;
typedef struct { int s; const void *p; uint32_t wsc; const void *ws; const VkFlags *dst; uint32_t cbc; const VkCommandBuffer *cbs; uint32_t ssc; const void *ss; } VkSubmitInfo;
typedef struct { int s; const void *p; VkFlags f; } VkFenceCI;
typedef struct { int s; const void *p; VkFlags f; int qt; uint32_t c; VkFlags ps; } VkQPCI;
typedef struct { int s; const void *p; VkFlags src; VkFlags dst; } VkMemBarrier;

#define VK_CHECK(expr) do { \
  VkResult _r = (expr); \
  if (_r != 0) { fprintf(stderr, "VK_CHECK failed (%d) at line %d: %s\n", _r, __LINE__, #expr); exit(1); } \
} while (0)

#define DLSYM_REQ(lib, name) do { \
  *(void **)(&name) = dlsym((lib), #name); \
  if (!(name)) { fprintf(stderr, "Missing Vulkan symbol: %s\n", #name); exit(1); } \
} while (0)

static int cmp_d(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return (x > y) - (x < y); }

static uint32_t *load_spv(const char *dir, const char *name, size_t *out_sz) {
  char path[512];
  snprintf(path, sizeof path, "%s/%s", dir, name);
  FILE *f = fopen(path, "rb");
  if (!f) { fprintf(stderr, "Cannot open SPIR-V: %s\n", path); exit(1); }
  if (fseek(f, 0, SEEK_END) != 0) { fclose(f); fprintf(stderr, "fseek failed: %s\n", path); exit(1); }
  long lsz = ftell(f);
  if (lsz <= 0 || (lsz % 4) != 0) { fclose(f); fprintf(stderr, "Invalid SPIR-V size: %ld\n", lsz); exit(1); }
  if (fseek(f, 0, SEEK_SET) != 0) { fclose(f); exit(1); }
  size_t sz = (size_t)lsz;
  uint32_t *code = malloc(sz);
  if (!code || fread(code, 1, sz, f) != sz) { free(code); fclose(f); fprintf(stderr, "Short read: %s\n", path); exit(1); }
  fclose(f);
  *out_sz = sz;
  return code;
}

static uint32_t find_host_mem(const VkPhysMemProps *mp, uint32_t mem_bits) {
  for (uint32_t i = 0; i < mp->typeCount; i++) {
    if ((mem_bits & (1u << i)) && (mp->types[i].flags & 0x6u) == 0x6u) return i;
  }
  fprintf(stderr, "No HOST_VISIBLE|HOST_COHERENT memory type matches bits=0x%x\n", mem_bits);
  exit(1);
}

int main(int argc, char **argv) {
  if (argc < 2) return 1;
  const char *spv_dir = argv[1];
  void *lib = dlopen("libvulkan.so.1", RTLD_NOW);
  if (!lib) { fprintf(stderr, "dlopen(libvulkan.so.1) failed\n"); return 1; }

  VkResult (*vkCreateInstance)(const VkInstCI *, void *, VkInstance *) = NULL;
  VkResult (*vkEnumeratePhysicalDevices)(VkInstance, uint32_t *, VkPhysicalDevice *) = NULL;
  void (*vkGetPhysicalDeviceProperties2)(VkPhysicalDevice, VkPhysProps2 *) = NULL;
  void (*vkGetPhysicalDeviceQueueFamilyProperties)(VkPhysicalDevice, uint32_t *, VkQFP *) = NULL;
  void (*vkGetPhysicalDeviceMemoryProperties)(VkPhysicalDevice, VkPhysMemProps *) = NULL;
  VkResult (*vkCreateDevice)(VkPhysicalDevice, const VkDevCI *, void *, VkDevice *) = NULL;
  void (*vkGetDeviceQueue)(VkDevice, uint32_t, uint32_t, VkQueue *) = NULL;
  VkResult (*vkCreateBuffer)(VkDevice, const VkBufCI *, void *, VkBuffer *) = NULL;
  void (*vkGetBufferMemoryRequirements)(VkDevice, VkBuffer, VkMemReq *) = NULL;
  VkResult (*vkAllocateMemory)(VkDevice, const VkMemAI *, void *, VkDeviceMemory *) = NULL;
  VkResult (*vkBindBufferMemory)(VkDevice, VkBuffer, VkDeviceMemory, VkDeviceSize) = NULL;
  VkResult (*vkMapMemory)(VkDevice, VkDeviceMemory, VkDeviceSize, VkDeviceSize, VkFlags, void **) = NULL;
  void (*vkUnmapMemory)(VkDevice, VkDeviceMemory) = NULL;
  VkResult (*vkCreateDescriptorSetLayout)(VkDevice, const VkDSLCI *, void *, VkDescriptorSetLayout *) = NULL;
  VkResult (*vkCreatePipelineLayout)(VkDevice, const VkPLCI *, void *, VkPipelineLayout *) = NULL;
  VkResult (*vkCreateShaderModule)(VkDevice, const VkSMCI *, void *, VkShaderModule *) = NULL;
  void (*vkDestroyShaderModule)(VkDevice, VkShaderModule, void *) = NULL;
  VkResult (*vkCreateComputePipelines)(VkDevice, void *, uint32_t, const VkCompPCI *, void *, VkPipeline *) = NULL;
  VkResult (*vkCreateDescriptorPool)(VkDevice, const VkDPCI *, void *, VkDescriptorPool *) = NULL;
  VkResult (*vkAllocateDescriptorSets)(VkDevice, const VkDSAI *, VkDescriptorSet *) = NULL;
  void (*vkUpdateDescriptorSets)(VkDevice, uint32_t, const VkWriteDS *, uint32_t, void *) = NULL;
  VkResult (*vkCreateCommandPool)(VkDevice, const VkCPCI *, void *, VkCommandPool *) = NULL;
  VkResult (*vkAllocateCommandBuffers)(VkDevice, const VkCBAI *, VkCommandBuffer *) = NULL;
  VkResult (*vkBeginCommandBuffer)(VkCommandBuffer, const VkCBBI *) = NULL;
  VkResult (*vkEndCommandBuffer)(VkCommandBuffer) = NULL;
  void (*vkCmdBindPipeline)(VkCommandBuffer, int, VkPipeline) = NULL;
  void (*vkCmdBindDescriptorSets)(VkCommandBuffer, int, VkPipelineLayout, uint32_t, uint32_t, const VkDescriptorSet *, uint32_t, const uint32_t *) = NULL;
  void (*vkCmdPushConstants)(VkCommandBuffer, VkPipelineLayout, VkFlags, uint32_t, uint32_t, const void *) = NULL;
  void (*vkCmdDispatch)(VkCommandBuffer, uint32_t, uint32_t, uint32_t) = NULL;
  void (*vkCmdPipelineBarrier)(VkCommandBuffer, VkFlags, VkFlags, VkFlags, uint32_t, const VkMemBarrier *, uint32_t, const void *, uint32_t, const void *) = NULL;
  VkResult (*vkQueueSubmit)(VkQueue, uint32_t, const VkSubmitInfo *, VkFence) = NULL;
  VkResult (*vkWaitForFences)(VkDevice, uint32_t, const VkFence *, VkBool32, uint64_t) = NULL;
  VkResult (*vkResetFences)(VkDevice, uint32_t, const VkFence *) = NULL;
  VkResult (*vkCreateFence)(VkDevice, const VkFenceCI *, void *, VkFence *) = NULL;
  VkResult (*vkCreateQueryPool)(VkDevice, const VkQPCI *, void *, VkQueryPool *) = NULL;
  void (*vkCmdResetQueryPool)(VkCommandBuffer, VkQueryPool, uint32_t, uint32_t) = NULL;
  void (*vkCmdWriteTimestamp)(VkCommandBuffer, VkFlags, VkQueryPool, uint32_t) = NULL;
  VkResult (*vkGetQueryPoolResults)(VkDevice, VkQueryPool, uint32_t, uint32_t, size_t, void *, VkDeviceSize, VkFlags) = NULL;

  DLSYM_REQ(lib, vkCreateInstance); DLSYM_REQ(lib, vkEnumeratePhysicalDevices);
  DLSYM_REQ(lib, vkGetPhysicalDeviceProperties2); DLSYM_REQ(lib, vkGetPhysicalDeviceQueueFamilyProperties);
  DLSYM_REQ(lib, vkGetPhysicalDeviceMemoryProperties); DLSYM_REQ(lib, vkCreateDevice);
  DLSYM_REQ(lib, vkGetDeviceQueue); DLSYM_REQ(lib, vkCreateBuffer);
  DLSYM_REQ(lib, vkGetBufferMemoryRequirements); DLSYM_REQ(lib, vkAllocateMemory);
  DLSYM_REQ(lib, vkBindBufferMemory); DLSYM_REQ(lib, vkMapMemory); DLSYM_REQ(lib, vkUnmapMemory);
  DLSYM_REQ(lib, vkCreateDescriptorSetLayout); DLSYM_REQ(lib, vkCreatePipelineLayout);
  DLSYM_REQ(lib, vkCreateShaderModule); DLSYM_REQ(lib, vkDestroyShaderModule);
  DLSYM_REQ(lib, vkCreateComputePipelines); DLSYM_REQ(lib, vkCreateDescriptorPool);
  DLSYM_REQ(lib, vkAllocateDescriptorSets); DLSYM_REQ(lib, vkUpdateDescriptorSets);
  DLSYM_REQ(lib, vkCreateCommandPool); DLSYM_REQ(lib, vkAllocateCommandBuffers);
  DLSYM_REQ(lib, vkBeginCommandBuffer); DLSYM_REQ(lib, vkEndCommandBuffer);
  DLSYM_REQ(lib, vkCmdBindPipeline); DLSYM_REQ(lib, vkCmdBindDescriptorSets);
  DLSYM_REQ(lib, vkCmdPushConstants); DLSYM_REQ(lib, vkCmdDispatch);
  DLSYM_REQ(lib, vkCmdPipelineBarrier); DLSYM_REQ(lib, vkQueueSubmit);
  DLSYM_REQ(lib, vkWaitForFences); DLSYM_REQ(lib, vkResetFences);
  DLSYM_REQ(lib, vkCreateFence); DLSYM_REQ(lib, vkCreateQueryPool);
  DLSYM_REQ(lib, vkCmdResetQueryPool); DLSYM_REQ(lib, vkCmdWriteTimestamp);
  DLSYM_REQ(lib, vkGetQueryPoolResults);

  VkAppInfo ai = {0, NULL, "j714s-gpu-bench", 1, "j714s-gpu-bench", 1, (1u << 22) | (3u << 12)};
  VkInstCI ici = {1, NULL, 0, &ai, 0, NULL, 0, NULL};
  VkInstance inst = NULL;
  VK_CHECK(vkCreateInstance(&ici, NULL, &inst));

  uint32_t dev_count = 0;
  VK_CHECK(vkEnumeratePhysicalDevices(inst, &dev_count, NULL));
  if (dev_count == 0) { fprintf(stderr, "No Vulkan physical devices found\n"); return 1; }
  VkPhysicalDevice *devs = calloc(dev_count, sizeof *devs);
  if (!devs) return 1;
  VK_CHECK(vkEnumeratePhysicalDevices(inst, &dev_count, devs));

  VkPhysicalDevice phys = NULL;
  VkPhysProps2 chosen_p2;
  VkDriverProps chosen_dp;
  memset(&chosen_p2, 0, sizeof chosen_p2);
  memset(&chosen_dp, 0, sizeof chosen_dp);
  for (uint32_t i = 0; i < dev_count; i++) {
    VkDriverProps dp; memset(&dp, 0, sizeof dp); dp.s = 1000196000;
    VkPhysProps2 p2; memset(&p2, 0, sizeof p2); p2.s = 1000059001; p2.p = &dp;
    vkGetPhysicalDeviceProperties2(devs[i], &p2);
    if ((p2.props.deviceType == 1 || p2.props.deviceType == 2) &&
        (dp.driverID == 26 || dp.driverID == 35)) {
      phys = devs[i]; chosen_p2 = p2; chosen_dp = dp; break;
    }
  }
  free(devs);
  if (!phys) {
    fprintf(stderr, "No native Apple GPU (driverID 26 or 35, integrated/discrete) found\n");
    return 1;
  }
  double ts_period = (double)chosen_p2.props.timestampPeriod;
  if (!(ts_period > 0.0)) { fprintf(stderr, "Invalid timestampPeriod: %f\n", ts_period); return 1; }

  uint32_t qfc = 0;
  vkGetPhysicalDeviceQueueFamilyProperties(phys, &qfc, NULL);
  if (qfc == 0) { fprintf(stderr, "No queue families\n"); return 1; }
  VkQFP *qfps = calloc(qfc, sizeof *qfps);
  if (!qfps) return 1;
  vkGetPhysicalDeviceQueueFamilyProperties(phys, &qfc, qfps);
  uint32_t qfi = UINT32_MAX, ts_bits = 0;
  for (uint32_t i = 0; i < qfc; i++) {
    if ((qfps[i].queueFlags & 0x2u) && qfps[i].timestampValidBits > 0) {
      qfi = i; ts_bits = qfps[i].timestampValidBits; break;
    }
  }
  free(qfps);
  if (qfi == UINT32_MAX) { fprintf(stderr, "No compute queue family with timestamp support\n"); return 1; }
  uint64_t ts_mask = (ts_bits >= 64) ? ~0ULL : ((1ULL << ts_bits) - 1ULL);

  printf("Benchmark device: %s (driverID=%u, timestampPeriod=%.3f ns, validBits=%u)\n",
         chosen_p2.props.deviceName, chosen_dp.driverID, ts_period, ts_bits);

  VkPhysMemProps mp;
  vkGetPhysicalDeviceMemoryProperties(phys, &mp);
  float pr = 1.0f;
  VkDevQCI qci = {2, NULL, 0, qfi, 1, &pr};
  VkDevCI dci = {3, NULL, 0, 1, &qci, 0, NULL, 0, NULL, NULL};
  VkDevice dev = NULL;
  VK_CHECK(vkCreateDevice(phys, &dci, NULL, &dev));
  VkQueue q = NULL;
  vkGetDeviceQueue(dev, qfi, 0, &q);

  VkDSLBind bs[2] = {{0, 7, 1, 0x20, NULL}, {1, 7, 1, 0x20, NULL}};
  VkDSLCI dslci = {32, NULL, 0, 2, bs};
  VkDescriptorSetLayout dsl = NULL;
  VK_CHECK(vkCreateDescriptorSetLayout(dev, &dslci, NULL, &dsl));
  VkPCRange pcr = {0x20, 0, 8};
  VkPLCI plci = {30, NULL, 0, 1, &dsl, 1, &pcr};
  VkPipelineLayout pl = NULL;
  VK_CHECK(vkCreatePipelineLayout(dev, &plci, NULL, &pl));

  const char *spv_names[3] = {"pp_step.spv", "atomic_inc.spv", "copy_ab.spv"};
  VkPipeline pipes[3] = {NULL, NULL, NULL};
  for (int i = 0; i < 3; i++) {
    size_t sz = 0;
    uint32_t *code = load_spv(spv_dir, spv_names[i], &sz);
    VkSMCI smci = {16, NULL, 0, sz, code};
    VkShaderModule sm = NULL;
    VK_CHECK(vkCreateShaderModule(dev, &smci, NULL, &sm));
    free(code);
    VkCompPCI pci = {29, NULL, 0, {18, NULL, 0, 0x20, sm, "main", NULL}, pl, NULL, -1};
    VK_CHECK(vkCreateComputePipelines(dev, NULL, 1, &pci, NULL, &pipes[i]));
    vkDestroyShaderModule(dev, sm, NULL);
  }

  VkCPCI cpci = {39, NULL, 0x2, qfi};
  VkCommandPool cp = NULL;
  VK_CHECK(vkCreateCommandPool(dev, &cpci, NULL, &cp));
  VkFenceCI fci = {8, NULL, 0};
  VkFence fence = NULL;
  VK_CHECK(vkCreateFence(dev, &fci, NULL, &fence));
  VkQPCI qpci = {11, NULL, 0, 2, 2, 0};
  VkQueryPool qp = NULL;
  VK_CHECK(vkCreateQueryPool(dev, &qpci, NULL, &qp));

  const struct { size_t bytes; uint32_t steps; const char *label; } cases[] = {
    {4u * 1024u, 1024u, "4KiB_x1024"},
    {16u * 1024u, 1024u, "16KiB_x1024"},
    {64u * 1024u, 512u, "64KiB_x512"},
    {256u * 1024u, 512u, "256KiB_x512"},
    {1024u * 1024u, 256u, "1MiB_x256"},
    {4u * 1024u * 1024u, 128u, "4MiB_x128"},
  };
  printf("case           gpu_med_ms  gpu_min_ms  ns_per_step  mismatches\n");
  for (size_t ci = 0; ci < sizeof(cases) / sizeof(cases[0]); ci++) {
    size_t bytes = cases[ci].bytes; uint32_t steps = cases[ci].steps; uint32_t elems = (uint32_t)(bytes / 4u);
    /* 0x20 = VK_BUFFER_USAGE_STORAGE_BUFFER_BIT */
    VkBufCI bci = {12, NULL, 0, bytes, 0x20, 0, 0, NULL};
    VkBuffer ba = NULL, bb = NULL;
    VK_CHECK(vkCreateBuffer(dev, &bci, NULL, &ba));
    VK_CHECK(vkCreateBuffer(dev, &bci, NULL, &bb));
    VkMemReq mr; vkGetBufferMemoryRequirements(dev, ba, &mr);
    uint32_t hv_idx = find_host_mem(&mp, mr.bits);
    VkMemAI mai = {5, NULL, mr.sz, hv_idx};
    VkDeviceMemory ma = NULL, mb = NULL;
    VK_CHECK(vkAllocateMemory(dev, &mai, NULL, &ma));
    VK_CHECK(vkAllocateMemory(dev, &mai, NULL, &mb));
    VK_CHECK(vkBindBufferMemory(dev, ba, ma, 0));
    VK_CHECK(vkBindBufferMemory(dev, bb, mb, 0));
    VkDPSize dps = {7, 4}; VkDPCI dpci = {33, NULL, 0, 2, 1, &dps};
    VkDescriptorPool dp = NULL; VK_CHECK(vkCreateDescriptorPool(dev, &dpci, NULL, &dp));
    VkDescriptorSetLayout dsls[2] = {dsl, dsl}; VkDSAI dsai = {34, NULL, dp, 2, dsls};
    VkDescriptorSet ds[2] = {NULL, NULL}; VK_CHECK(vkAllocateDescriptorSets(dev, &dsai, ds));
    VkDescBufInfo bia = {ba, 0, bytes}, bib = {bb, 0, bytes};
    VkWriteDS w[4] = {
      {35, NULL, ds[0], 0, 0, 1, 7, NULL, &bia, NULL}, {35, NULL, ds[0], 1, 0, 1, 7, NULL, &bib, NULL},
      {35, NULL, ds[1], 0, 0, 1, 7, NULL, &bib, NULL}, {35, NULL, ds[1], 1, 0, 1, 7, NULL, &bia, NULL},
    };
    vkUpdateDescriptorSets(dev, 4, w, 0, NULL);
    VkCBAI cbai = {40, NULL, cp, 0, 1}; VkCommandBuffer cb = NULL;
    VK_CHECK(vkAllocateCommandBuffers(dev, &cbai, &cb));
    VkCBBI cbbi = {42, NULL, 0, NULL}; VK_CHECK(vkBeginCommandBuffer(cb, &cbbi));
    vkCmdResetQueryPool(cb, qp, 0, 2); vkCmdWriteTimestamp(cb, 0x800, qp, 0);
    vkCmdBindPipeline(cb, 1, pipes[0]);
    VkMemBarrier mbar = {46, NULL, 0x40, 0x20};
    for (uint32_t s = 0; s < steps; s++) {
      vkCmdBindDescriptorSets(cb, 1, pl, 0, 1, &ds[s & 1u], 0, NULL);
      uint32_t pc[2] = {s + 1u, elems}; vkCmdPushConstants(cb, pl, 0x20, 0, 8, pc);
      vkCmdDispatch(cb, elems / 64u, 1, 1);
      if (s + 1u < steps) vkCmdPipelineBarrier(cb, 0x800, 0x800, 0, 1, &mbar, 0, NULL, 0, NULL);
    }
    vkCmdWriteTimestamp(cb, 0x800, qp, 1); VK_CHECK(vkEndCommandBuffer(cb));
    uint32_t *pa = NULL, *pb = NULL;
    VK_CHECK(vkMapMemory(dev, ma, 0, bytes, 0, (void **)&pa));
    VK_CHECK(vkMapMemory(dev, mb, 0, bytes, 0, (void **)&pb));
    VkSubmitInfo si = {4, NULL, 0, NULL, NULL, 1, &cb, 0, NULL};
    double gpus[15]; uint32_t bad = 0; uint32_t expect_add = steps * (steps + 1u) / 2u;
    for (int it = -5; it < 15; it++) {
      if (it == 0 || it == 14) for (uint32_t i = 0; i < elems; i++) { pa[i] = i + 5u; pb[i] = 0; }
      VK_CHECK(vkQueueSubmit(q, 1, &si, fence));
      VK_CHECK(vkWaitForFences(dev, 1, &fence, 1, ~0ULL));
      VK_CHECK(vkResetFences(dev, 1, &fence));
      if (it >= 0) {
        uint64_t ts[2] = {0, 0};
        VK_CHECK(vkGetQueryPoolResults(dev, qp, 0, 2, sizeof ts, ts, 8, 5));
        gpus[it] = (double)((ts[1] - ts[0]) & ts_mask) * ts_period * 1e-6;
        if (it == 0 || it == 14) {
          const uint32_t *dst = (steps & 1u) ? pb : pa;
          for (uint32_t i = 0; i < elems; i++) if (dst[i] != i + 5u + expect_add) bad++;
        }
      }
    }
    qsort(gpus, 15, sizeof(double), cmp_d);
    printf("%-14s %10.3f  %10.3f  %11.1f  %u\n", cases[ci].label, gpus[7], gpus[0],
           gpus[7] * 1e6 / (double)steps, bad);
    vkUnmapMemory(dev, ma); vkUnmapMemory(dev, mb);
    if (bad) { fprintf(stderr, "FAIL: %s had %u mismatches\n", cases[ci].label, bad); return 1; }
  }

  /* Cross-WG atomic chain (atomics_x64, median of 15 runs) */
  {
    const uint32_t bins = 256u, steps = 64u, half = 32u;
    const size_t bytes = bins * 4u;
    VkBufCI bci = {12, NULL, 0, bytes, 0x20, 0, 0, NULL};
    VkBuffer b_bins = NULL, b_snap = NULL;
    VK_CHECK(vkCreateBuffer(dev, &bci, NULL, &b_bins));
    VK_CHECK(vkCreateBuffer(dev, &bci, NULL, &b_snap));
    VkMemReq mr; vkGetBufferMemoryRequirements(dev, b_bins, &mr);
    uint32_t hv_idx = find_host_mem(&mp, mr.bits);
    VkMemAI mai = {5, NULL, mr.sz, hv_idx};
    VkDeviceMemory m_bins = NULL, m_snap = NULL;
    VK_CHECK(vkAllocateMemory(dev, &mai, NULL, &m_bins));
    VK_CHECK(vkAllocateMemory(dev, &mai, NULL, &m_snap));
    VK_CHECK(vkBindBufferMemory(dev, b_bins, m_bins, 0));
    VK_CHECK(vkBindBufferMemory(dev, b_snap, m_snap, 0));
    VkDPSize dps = {7, 2}; VkDPCI dpci = {33, NULL, 0, 1, 1, &dps};
    VkDescriptorPool dp = NULL; VK_CHECK(vkCreateDescriptorPool(dev, &dpci, NULL, &dp));
    VkDSAI dsai = {34, NULL, dp, 1, &dsl};
    VkDescriptorSet ds = NULL; VK_CHECK(vkAllocateDescriptorSets(dev, &dsai, &ds));
    VkDescBufInfo bi0 = {b_bins, 0, bytes}, bi1 = {b_snap, 0, bytes};
    VkWriteDS w[2] = {
      {35, NULL, ds, 0, 0, 1, 7, NULL, &bi0, NULL},
      {35, NULL, ds, 1, 0, 1, 7, NULL, &bi1, NULL},
    };
    vkUpdateDescriptorSets(dev, 2, w, 0, NULL);
    VkCBAI cbai = {40, NULL, cp, 0, 1}; VkCommandBuffer cb = NULL;
    VK_CHECK(vkAllocateCommandBuffers(dev, &cbai, &cb));
    VkCBBI cbbi = {42, NULL, 0, NULL}; VK_CHECK(vkBeginCommandBuffer(cb, &cbbi));
    vkCmdResetQueryPool(cb, qp, 0, 2); vkCmdWriteTimestamp(cb, 0x800, qp, 0);
    vkCmdBindDescriptorSets(cb, 1, pl, 0, 1, &ds, 0, NULL);
    VkMemBarrier mbar = {46, NULL, 0x40, 0x60};
    vkCmdBindPipeline(cb, 1, pipes[1]);
    for (uint32_t s = 0; s < half; s++) {
      vkCmdDispatch(cb, 256, 1, 1);
      vkCmdPipelineBarrier(cb, 0x800, 0x800, 0, 1, &mbar, 0, NULL, 0, NULL);
    }
    vkCmdBindPipeline(cb, 1, pipes[2]);
    vkCmdDispatch(cb, 4, 1, 1);
    vkCmdPipelineBarrier(cb, 0x800, 0x800, 0, 1, &mbar, 0, NULL, 0, NULL);
    vkCmdBindPipeline(cb, 1, pipes[1]);
    for (uint32_t s = half; s < steps; s++) {
      vkCmdDispatch(cb, 256, 1, 1);
      if (s + 1u < steps) vkCmdPipelineBarrier(cb, 0x800, 0x800, 0, 1, &mbar, 0, NULL, 0, NULL);
    }
    vkCmdWriteTimestamp(cb, 0x800, qp, 1); VK_CHECK(vkEndCommandBuffer(cb));
    uint32_t *pb = NULL, *ps = NULL;
    VK_CHECK(vkMapMemory(dev, m_bins, 0, bytes, 0, (void **)&pb));
    VK_CHECK(vkMapMemory(dev, m_snap, 0, bytes, 0, (void **)&ps));
    VkSubmitInfo si = {4, NULL, 0, NULL, NULL, 1, &cb, 0, NULL};
    double gpus[15]; uint32_t bad = 0;
    for (int it = -5; it < 15; it++) {
      memset(pb, 0, bytes); memset(ps, 0, bytes);
      VK_CHECK(vkQueueSubmit(q, 1, &si, fence));
      VK_CHECK(vkWaitForFences(dev, 1, &fence, 1, ~0ULL));
      VK_CHECK(vkResetFences(dev, 1, &fence));
      if (it >= 0) {
        uint64_t ts[2] = {0, 0};
        VK_CHECK(vkGetQueryPoolResults(dev, qp, 0, 2, sizeof ts, ts, 8, 5));
        gpus[it] = (double)((ts[1] - ts[0]) & ts_mask) * ts_period * 1e-6;
        for (uint32_t i = 0; i < bins; i++) {
          if (ps[i] != half * 64u || pb[i] != steps * 64u) bad++;
        }
      }
    }
    qsort(gpus, 15, sizeof(double), cmp_d);
    /* Timed region runs steps (64) atomic dispatches + 1 mid-chain copy_ab snapshot = steps + 1 dispatches (64 barriers). */
    printf("%-14s %10.3f  %10.3f  %11.1f  %u\n", "atomics_x64", gpus[7], gpus[0],
           gpus[7] * 1e6 / (double)(steps + 1u), bad);
    vkUnmapMemory(dev, m_bins); vkUnmapMemory(dev, m_snap);
    if (bad) { fprintf(stderr, "FAIL: atomics_x64 had %u mismatches\n", bad); return 1; }
  }
  return 0;
}
EOF

if ! gcc -std=c11 -O2 -Wall -Wextra -Werror "$tmpd/bench.c" -ldl -o "$tmpd/bench"; then
  printf 'FAIL: gcc failed to compile embedded benchmark\n' >&2
  exit 1
fi

echo "=== Live SSBO & Atomic Barrier Chain Benchmark (Default, median of 15) ==="
if ! "$tmpd/bench" "$tmpd"; then
  printf 'FAIL: live barrier benchmark failed\n' >&2
  exit 1
fi

if (( ab_weak_barrier )); then
  echo "=== Live SSBO & Atomic Barrier Chain Benchmark (BRL_PERFTEST=fullcdmbarrier, median of 15) ==="
  if ! BRL_PERFTEST=fullcdmbarrier "$tmpd/bench" "$tmpd"; then
    printf 'FAIL: fullcdmbarrier A/B benchmark failed\n' >&2
    exit 1
  fi
fi

if (( with_vkmark )); then
  if command -v vkmark >/dev/null 2>&1; then
    echo "=== vkmark headless (5 scenes, 2s each) ==="
    if ! vkmark_out=$(vkmark --winsys headless \
      -b vertex:duration=2.0 -b texture:duration=2.0 -b desktop:duration=2.0 \
      -b cube:duration=2.0 -b shading:shading=phong:duration=2.0 2>&1); then
      printf 'FAIL: vkmark headless failed\n' >&2
      exit 1
    fi
    printf '%s\n' "$vkmark_out" | grep -E 'FPS:|vkmark Score:' || true
  else
    echo "NOTE: vkmark not installed; skipping --with-vkmark"
  fi
fi
