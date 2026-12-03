#!/bin/bash
# Read-only diagnostic check for MLX Vulkan on Apple Silicon Macs (OMS-71, JOURNEY 9.117):
#   1. omarchy-mlx venv presence and mx.device_info() (device, driver, cores, memory)
#   2. GPU core count vs Vulkan VK_AMD_shader_core_properties2 and DT apple,core-mask
#   3. GPU memory limits (TTM pages_limit vs aurora gpu_memory/gpu_mem_limit_pct vs MemTotal)
#   4. Vulkan compute capabilities (float16, 16-bit storage, cooperative matrix, subgroup size)
#   5. Installed lab test / omarchy-m-test compute.py venv fallback detection
#
# Never runs sudo, never modifies host files or packages, and never prints
# hostnames, usernames, home paths, serial numbers, or raw error paths.
#
# Usage:
#   bash tools/mlx-vulkan-check.sh \
#     [--mlx-python PATH] [--mlx-info-json PATH] [--vulkan-probe-json PATH] \
#     [--vulkaninfo-bin PATH] [--proc-meminfo PATH] [--ttm-pages-limit PATH] \
#     [--drm-dir PATH] [--dt-core-mask PATH] [--pkg-dir PATH ...] \
#     [--allow-core-mismatch] [--allow-heap-over-limit] \
#     [--skip-cli-check] [--require-cli-fix]
#
# Exit codes:
#   0  all required checks pass
#   1  one or more required checks failed
#   2  usage error
set -euo pipefail

mlx_python=${OMARCHY_MLX_PYTHON:-/usr/lib/omarchy-mlx/venv/bin/python}
mlx_info_json=${MLX_INFO_JSON:-}
vulkan_probe_json=${VULKAN_PROBE_JSON:-}
vulkaninfo_bin=${VULKANINFO_BIN:-vulkaninfo}
proc_meminfo=${PROC_MEMINFO:-/proc/meminfo}
ttm_pages_limit=${TTM_PAGES_LIMIT:-/sys/module/ttm/parameters/pages_limit}
drm_dir=${DRM_DIR:-/sys/class/drm}
dt_core_mask=${DT_CORE_MASK:-}
allow_core_mismatch=0
allow_heap_over_limit=0
skip_cli_check=0
require_cli_fix=0
declare -a pkg_dirs=()

usage() {
  cat >&2 <<'EOF'
usage: mlx-vulkan-check.sh [--mlx-python PATH] [--mlx-info-json PATH]
         [--vulkan-probe-json PATH] [--vulkaninfo-bin PATH]
         [--proc-meminfo PATH] [--ttm-pages-limit PATH]
         [--drm-dir PATH] [--dt-core-mask PATH] [--pkg-dir PATH ...]
         [--allow-core-mismatch] [--allow-heap-over-limit]
         [--skip-cli-check] [--require-cli-fix]
EOF
  exit 2
}

while (($#)); do
  case $1 in
    --mlx-python)
      (($# >= 2)) || usage
      mlx_python=$2
      shift
      ;;
    --mlx-info-json)
      (($# >= 2)) || usage
      mlx_info_json=$2
      shift
      ;;
    --vulkan-probe-json)
      (($# >= 2)) || usage
      vulkan_probe_json=$2
      shift
      ;;
    --vulkaninfo-bin)
      (($# >= 2)) || usage
      vulkaninfo_bin=$2
      shift
      ;;
    --proc-meminfo)
      (($# >= 2)) || usage
      proc_meminfo=$2
      shift
      ;;
    --ttm-pages-limit)
      (($# >= 2)) || usage
      ttm_pages_limit=$2
      shift
      ;;
    --drm-dir)
      (($# >= 2)) || usage
      drm_dir=$2
      shift
      ;;
    --dt-core-mask)
      (($# >= 2)) || usage
      dt_core_mask=$2
      shift
      ;;
    --pkg-dir)
      (($# >= 2)) || usage
      pkg_dirs+=("$2")
      shift
      ;;
    --allow-core-mismatch)
      allow_core_mismatch=1
      ;;
    --allow-heap-over-limit)
      allow_heap_over_limit=1
      ;;
    --skip-cli-check)
      skip_cli_check=1
      ;;
    --require-cli-fix)
      require_cli_fix=1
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

issues=0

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

# --- Helper: read /proc/meminfo MemTotal in bytes ---
mem_total_bytes=0
if [[ -r $proc_meminfo ]]; then
  mem_total_kib=$(awk '$1 == "MemTotal:" && $2 ~ /^[0-9]+$/ { print $2; exit }' "$proc_meminfo")
  if [[ -n $mem_total_kib ]]; then
    mem_total_bytes=$(( mem_total_kib * 1024 ))
  fi
fi

# --- Helper: read DT apple,core-mask popcount ---
dt_cores=0
dt_core_mask_path=""
if [[ -n $dt_core_mask ]]; then
  [[ -r $dt_core_mask ]] && dt_core_mask_path=$dt_core_mask
else
  shopt -s nullglob
  for candidate in /proc/device-tree/gpu@*/apple,core-mask /proc/device-tree/soc/gpu@*/apple,core-mask; do
    if [[ -r $candidate ]]; then
      dt_core_mask_path=$candidate
      break
    fi
  done
  shopt -u nullglob
fi

if [[ -n $dt_core_mask_path ]]; then
  dt_cores=$(python3 - "$dt_core_mask_path" <<'PY' 2>/dev/null || printf '0'
import sys
data = open(sys.argv[1], "rb").read()
print(sum(bin(b).count("1") for b in data))
PY
)
fi

# --- 1. Vulkan capabilities probe (fixture, vulkaninfo, or libvulkan ctypes) ---
vulkan_json=""
vulkan_rc=0
if [[ -n $vulkan_probe_json ]]; then
  if [[ -r $vulkan_probe_json ]]; then
    vulkan_json=$(cat "$vulkan_probe_json")
  else
    vulkan_rc=1
  fi
else
  has_vulkaninfo=0
  if [[ -n $vulkaninfo_bin && $vulkaninfo_bin != "none" ]] && command -v "$vulkaninfo_bin" >/dev/null 2>&1; then
    has_vulkaninfo=1
  fi
  vulkan_json=$(timeout -k 2 10 python3 - "$has_vulkaninfo" "$vulkaninfo_bin" <<'PY' 2>/dev/null
import ctypes, json, re, subprocess, sys

has_vkinfo = sys.argv[1] == "1"
vkinfo_bin = sys.argv[2]

out = {
    "source": "none",
    "vulkaninfo_installed": has_vkinfo,
    "ok": False,
    "device_name": "",
    "extensions": [],
    "subgroup_size": 0,
    "active_cu": 0,
    "heap0_bytes": 0,
    "cmat_shapes": [],
}

try:
    vk = ctypes.CDLL("libvulkan.so.1")
    c_vp, c_u32, c_i32 = ctypes.c_void_p, ctypes.c_uint32, ctypes.c_int32

    class VkApplicationInfo(ctypes.Structure):
        _fields_ = [
            ("sType", c_u32), ("pNext", c_vp),
            ("pApplicationName", ctypes.c_char_p), ("applicationVersion", c_u32),
            ("pEngineName", ctypes.c_char_p), ("engineVersion", c_u32),
            ("apiVersion", c_u32),
        ]

    class VkInstanceCreateInfo(ctypes.Structure):
        _fields_ = [
            ("sType", c_u32), ("pNext", c_vp), ("flags", c_u32),
            ("pApplicationInfo", ctypes.POINTER(VkApplicationInfo)),
            ("enabledLayerCount", c_u32), ("ppEnabledLayerNames", c_vp),
            ("enabledExtensionCount", c_u32), ("ppEnabledExtensionNames", c_vp),
        ]

    vk.vkCreateInstance.argtypes = [ctypes.POINTER(VkInstanceCreateInfo), c_vp, ctypes.POINTER(c_vp)]
    vk.vkCreateInstance.restype = c_i32
    vk.vkDestroyInstance.argtypes = [c_vp, c_vp]
    vk.vkEnumeratePhysicalDevices.argtypes = [c_vp, ctypes.POINTER(c_u32), c_vp]
    vk.vkEnumeratePhysicalDevices.restype = c_i32
    vk.vkEnumerateDeviceExtensionProperties.argtypes = [c_vp, ctypes.c_char_p, ctypes.POINTER(c_u32), c_vp]
    vk.vkEnumerateDeviceExtensionProperties.restype = c_i32
    vk.vkGetPhysicalDeviceProperties2.argtypes = [c_vp, c_vp]
    vk.vkGetPhysicalDeviceMemoryProperties2.argtypes = [c_vp, c_vp]
    vk.vkGetInstanceProcAddr.argtypes = [c_vp, ctypes.c_char_p]
    vk.vkGetInstanceProcAddr.restype = c_vp

    app = VkApplicationInfo(0, None, b"mlx-vulkan-check", 1, b"mlx-vulkan-check", 1, (1 << 22) | (3 << 12))
    ici = VkInstanceCreateInfo(1, None, 0, ctypes.pointer(app), 0, None, 0, None)
    inst = c_vp()
    if vk.vkCreateInstance(ctypes.byref(ici), None, ctypes.byref(inst)) == 0:
        try:
            cnt = c_u32(0)
            if vk.vkEnumeratePhysicalDevices(inst, ctypes.byref(cnt), None) == 0 and cnt.value > 0:
                devs = (c_vp * cnt.value)()
                if vk.vkEnumeratePhysicalDevices(inst, ctypes.byref(cnt), devs) == 0:
                    pd = devs[0]
                    out["source"] = "libvulkan"
                    out["ok"] = True

                    class VkExtensionProperties(ctypes.Structure):
                        _fields_ = [("extensionName", ctypes.c_char * 256), ("specVersion", c_u32)]
                    ec = c_u32(0)
                    vk.vkEnumerateDeviceExtensionProperties(pd, None, ctypes.byref(ec), None)
                    exts = (VkExtensionProperties * ec.value)()
                    vk.vkEnumerateDeviceExtensionProperties(pd, None, ctypes.byref(ec), exts)
                    ext_set = sorted(e.extensionName.decode("ascii", "ignore") for e in exts)
                    wanted = (
                        "VK_KHR_shader_float16_int8",
                        "VK_KHR_16bit_storage",
                        "VK_KHR_cooperative_matrix",
                        "VK_KHR_shader_bfloat16",
                        "VK_AMD_shader_core_properties2",
                        "VK_EXT_memory_budget",
                    )
                    out["extensions"] = [e for e in wanted if e in ext_set]

                    class VkPhysicalDeviceSubgroupProperties(ctypes.Structure):
                        _fields_ = [
                            ("sType", c_u32), ("pNext", c_vp),
                            ("subgroupSize", c_u32), ("supportedStages", c_u32),
                            ("supportedOperations", c_u32), ("quadOperationsInAllStages", c_u32),
                        ]

                    class VkPhysicalDeviceShaderCoreProperties2AMD(ctypes.Structure):
                        _fields_ = [
                            ("sType", c_u32), ("pNext", c_vp),
                            ("shaderCoreFeatures", c_u32), ("activeComputeUnitCount", c_u32),
                        ]

                    class VkPhysicalDevicePropertiesHead(ctypes.Structure):
                        _fields_ = [
                            ("apiVersion", c_u32), ("driverVersion", c_u32),
                            ("vendorID", c_u32), ("deviceID", c_u32),
                            ("deviceType", c_u32), ("deviceName", ctypes.c_char * 256),
                            ("_rest", ctypes.c_byte * 548),
                        ]

                    class VkPhysicalDeviceProperties2(ctypes.Structure):
                        _fields_ = [("sType", c_u32), ("pNext", c_vp), ("properties", VkPhysicalDevicePropertiesHead)]

                    sg = VkPhysicalDeviceSubgroupProperties(1000094000, None)
                    sc2 = VkPhysicalDeviceShaderCoreProperties2AMD(1000227000, None)
                    if "VK_AMD_shader_core_properties2" in out["extensions"]:
                        sg.pNext = ctypes.addressof(sc2)
                    p2 = VkPhysicalDeviceProperties2(1000059001, ctypes.addressof(sg))
                    vk.vkGetPhysicalDeviceProperties2(pd, ctypes.byref(p2))
                    out["device_name"] = p2.properties.deviceName.decode("utf-8", "ignore")
                    out["subgroup_size"] = int(sg.subgroupSize)
                    if "VK_AMD_shader_core_properties2" in out["extensions"]:
                        out["active_cu"] = int(sc2.activeComputeUnitCount)

                    class VkMemoryType(ctypes.Structure):
                        _fields_ = [("propertyFlags", c_u32), ("heapIndex", c_u32)]

                    class VkMemoryHeap(ctypes.Structure):
                        _fields_ = [("size", ctypes.c_uint64), ("flags", c_u32)]

                    class VkPhysicalDeviceMemoryProperties(ctypes.Structure):
                        _fields_ = [
                            ("memoryTypeCount", c_u32), ("memoryTypes", VkMemoryType * 32),
                            ("memoryHeapCount", c_u32), ("memoryHeaps", VkMemoryHeap * 16),
                        ]

                    class VkPhysicalDeviceMemoryProperties2(ctypes.Structure):
                        _fields_ = [("sType", c_u32), ("pNext", c_vp), ("memoryProperties", VkPhysicalDeviceMemoryProperties)]

                    mp2 = VkPhysicalDeviceMemoryProperties2(1000059006, None)
                    vk.vkGetPhysicalDeviceMemoryProperties2(pd, ctypes.byref(mp2))
                    if mp2.memoryProperties.memoryHeapCount > 0:
                        out["heap0_bytes"] = int(mp2.memoryProperties.memoryHeaps[0].size)

                    fn_addr = vk.vkGetInstanceProcAddr(inst, b"vkGetPhysicalDeviceCooperativeMatrixPropertiesKHR")
                    if fn_addr and "VK_KHR_cooperative_matrix" in out["extensions"]:
                        class VkCooperativeMatrixPropertiesKHR(ctypes.Structure):
                            _fields_ = [
                                ("sType", c_u32), ("pNext", c_vp),
                                ("MSize", c_u32), ("NSize", c_u32), ("KSize", c_u32),
                                ("AType", c_u32), ("BType", c_u32),
                                ("CType", c_u32), ("ResultType", c_u32),
                                ("saturatingAccumulation", c_u32), ("scope", c_u32),
                            ]
                        fn = ctypes.CFUNCTYPE(c_i32, c_vp, ctypes.POINTER(c_u32), ctypes.POINTER(VkCooperativeMatrixPropertiesKHR))(fn_addr)
                        cc = c_u32(0)
                        if fn(pd, ctypes.byref(cc), None) == 0 and cc.value > 0:
                            props = (VkCooperativeMatrixPropertiesKHR * cc.value)()
                            for p in props:
                                p.sType = 1000506002
                            if fn(pd, ctypes.byref(cc), props) == 0:
                                T = {0: "f16", 1: "f32", 1000141000: "bf16"}
                                shapes = []
                                for p in props:
                                    shapes.append(
                                        f"{p.MSize}x{p.NSize}x{p.KSize}:"
                                        f"{T.get(p.AType, str(p.AType))}x{T.get(p.BType, str(p.BType))}->{T.get(p.CType, str(p.CType))}"
                                    )
                                out["cmat_shapes"] = shapes
        finally:
            vk.vkDestroyInstance(inst, None)
except Exception:
    pass

if not out["ok"] and has_vkinfo:
    try:
        r = subprocess.run([vkinfo_bin], capture_output=True, text=True, timeout=8)
        if r.returncode == 0 and r.stdout:
            out["source"] = "vulkaninfo"
            out["ok"] = True
            for ext in (
                "VK_KHR_shader_float16_int8",
                "VK_KHR_16bit_storage",
                "VK_KHR_cooperative_matrix",
                "VK_KHR_shader_bfloat16",
                "VK_AMD_shader_core_properties2",
                "VK_EXT_memory_budget",
            ):
                if ext in r.stdout:
                    out["extensions"].append(ext)
            m = re.search(r"subgroupSize\s*=\s*(\d+)", r.stdout)
            if m:
                out["subgroup_size"] = int(m.group(1))
            m = re.search(r"activeComputeUnitCount\s*=\s*(\d+)", r.stdout)
            if m:
                out["active_cu"] = int(m.group(1))
    except Exception:
        pass

print(json.dumps(out))
PY
) || vulkan_rc=$?
fi

vk_ok=0
vk_source="none"
vk_vkinfo_installed="no"
vk_f16="no"
vk_16bit="no"
vk_coopmat="no"
vk_bf16="no"
vk_core2="no"
vk_budget="no"
vk_subgroup=0
vk_active_cu=0
vk_heap0_bytes=0
vk_cmat_f16_f32="no"
vk_cmat_f16_f16="no"
vk_cmat_16x16="no"

if (( vulkan_rc == 0 )) && [[ -n $vulkan_json ]]; then
  while IFS='=' read -r k v; do
    case $k in
      ok) vk_ok=$v ;;
      source) vk_source=$v ;;
      vkinfo) vk_vkinfo_installed=$v ;;
      f16) vk_f16=$v ;;
      s16) vk_16bit=$v ;;
      coopmat) vk_coopmat=$v ;;
      bf16) vk_bf16=$v ;;
      core2) vk_core2=$v ;;
      budget) vk_budget=$v ;;
      subgroup) vk_subgroup=$v ;;
      active_cu) vk_active_cu=$v ;;
      heap0) vk_heap0_bytes=$v ;;
      cmat_f16_f32) vk_cmat_f16_f32=$v ;;
      cmat_f16_f16) vk_cmat_f16_f16=$v ;;
      cmat_16x16) vk_cmat_16x16=$v ;;
    esac
  done < <(python3 -c '
import json, sys
try:
    d = json.loads(sys.stdin.read())
except Exception:
    sys.exit(0)
exts = set(d.get("extensions") or [])
shapes = set(d.get("cmat_shapes") or [])
print("ok=" + ("1" if d.get("ok") else "0"))
print("source=" + str(d.get("source") or "none"))
print("vkinfo=" + ("yes" if d.get("vulkaninfo_installed") else "no"))
print("f16=" + ("yes" if "VK_KHR_shader_float16_int8" in exts else "no"))
print("s16=" + ("yes" if "VK_KHR_16bit_storage" in exts else "no"))
print("coopmat=" + ("yes" if "VK_KHR_cooperative_matrix" in exts else "no"))
print("bf16=" + ("yes" if "VK_KHR_shader_bfloat16" in exts else "no"))
print("core2=" + ("yes" if "VK_AMD_shader_core_properties2" in exts else "no"))
print("budget=" + ("yes" if "VK_EXT_memory_budget" in exts else "no"))
print("subgroup=" + str(int(d.get("subgroup_size") or 0)))
print("active_cu=" + str(int(d.get("active_cu") or 0)))
print("heap0=" + str(int(d.get("heap0_bytes") or 0)))
print("cmat_f16_f32=" + ("yes" if "8x8x8:f16xf16->f32" in shapes else "no"))
print("cmat_f16_f16=" + ("yes" if "8x8x8:f16xf16->f16" in shapes else "no"))
print("cmat_16x16=" + ("yes" if any(s.startswith("16x16x16:") for s in shapes) else "no"))
' <<<"$vulkan_json")
fi

vk_heap0_mib=$(( vk_heap0_bytes / 1048576 ))
if (( vk_ok )) && [[ $vk_f16 == "yes" && $vk_16bit == "yes" && $vk_coopmat == "yes" ]]; then
  printf 'vulkan_caps: PASS (source=%s vulkaninfo=%s f16=%s storage16=%s coopmat=%s bf16=%s shader_core2=%s active_cu=%d memory_budget=%s subgroup=%d heap0_mib=%d cmat8_f16_f32=%s cmat8_f16_f16=%s cmat16=%s)\n' \
    "$vk_source" "$vk_vkinfo_installed" "$vk_f16" "$vk_16bit" "$vk_coopmat" "$vk_bf16" "$vk_core2" \
    "$vk_active_cu" "$vk_budget" "$vk_subgroup" "$vk_heap0_mib" "$vk_cmat_f16_f32" "$vk_cmat_f16_f16" "$vk_cmat_16x16"
else
  printf 'vulkan_caps: FAIL (source=%s ok=%d vulkaninfo=%s f16=%s storage16=%s coopmat=%s bf16=%s shader_core2=%s subgroup=%d)\n' \
    "$vk_source" "$vk_ok" "$vk_vkinfo_installed" "$vk_f16" "$vk_16bit" "$vk_coopmat" "$vk_bf16" "$vk_core2" "$vk_subgroup"
  issues=$((issues + 1))
fi

# --- 2. omarchy-mlx venv & mx.device_info() ---
mlx_json=""
mlx_rc=0
mlx_state="missing"
if [[ -n $mlx_info_json ]]; then
  if [[ -r $mlx_info_json ]]; then
    mlx_json=$(cat "$mlx_info_json")
    mlx_state="ok"
  else
    mlx_state="unreadable_fixture"
    mlx_rc=1
  fi
elif [[ -x $mlx_python ]]; then
  mlx_json=$(timeout -k 2 20 "$mlx_python" -I -c '
import json
out = {"ok": False}
try:
    import mlx.core as mx
    info = mx.device_info()
    out["ok"] = True
    out["version"] = str(getattr(mx, "__version__", ""))[:64]
    out["default_device"] = str(mx.default_device())[:48]
    out["memory_limit"] = int(mx.get_memory_limit())
    for k in (
        "device_name", "marketing_name", "driver", "driver_info", "api_version",
        "icd_source", "gpu_cores", "memory_size", "total_memory",
        "max_recommended_working_set_size",
        "cooperative_matrix_f16_8", "cooperative_matrix_f32_8", "cooperative_matrix_bf16_8",
        "shader_float16", "storage_buffer_16bit_access",
    ):
        if k in info:
            out[k] = info[k]
except Exception as exc:
    out["error"] = type(exc).__name__
print(json.dumps(out))
' 2>/dev/null) || mlx_rc=$?
  if (( mlx_rc == 124 )); then
    mlx_state="timeout"
  elif (( mlx_rc != 0 )); then
    mlx_state="rc_${mlx_rc}"
  else
    mlx_state="ok"
  fi
else
  mlx_state="missing_venv"
fi

mlx_ok=0
mlx_error=""
mlx_version=""
mlx_default_dev=""
mlx_dev_name=""
mlx_driver=""
mlx_icd_source=""
mlx_gpu_cores=0
mlx_memory_size=0
mlx_working_set=0
mlx_memory_limit=0
mlx_cmat_f16=0

if [[ $mlx_state == "ok" && -n $mlx_json ]]; then
  while IFS='=' read -r k v; do
    case $k in
      ok) mlx_ok=$v ;;
      error) mlx_error=$v ;;
      version) mlx_version=$v ;;
      default_device) mlx_default_dev=$v ;;
      device_name) mlx_dev_name=$v ;;
      driver) mlx_driver=$v ;;
      icd_source) mlx_icd_source=$v ;;
      gpu_cores) mlx_gpu_cores=$v ;;
      memory_size) mlx_memory_size=$v ;;
      working_set) mlx_working_set=$v ;;
      memory_limit) mlx_memory_limit=$v ;;
      cmat_f16) mlx_cmat_f16=$v ;;
    esac
  done < <(python3 -c '
import json, re, sys
raw = sys.stdin.read()
try:
    d = json.loads(raw)
except Exception:
    lines = [l for l in raw.splitlines() if l.strip()]
    if not lines:
        sys.exit(0)
    try:
        d = json.loads(lines[-1])
    except Exception:
        sys.exit(0)
if not isinstance(d, dict):
    sys.exit(0)
def clean(s):
    return re.sub(r"[^A-Za-z0-9_.+:/(), -]", "_", str(s))[:80]
print("ok=" + ("1" if d.get("ok") else "0"))
print("error=" + clean(d.get("error", "")))
print("version=" + clean(d.get("version", "")))
print("default_device=" + clean(d.get("default_device", "")))
print("device_name=" + clean(d.get("device_name", "")))
print("driver=" + clean(d.get("driver", "")))
print("icd_source=" + clean(d.get("icd_source", "")))
print("gpu_cores=" + str(int(d.get("gpu_cores") or 0)))
mem = d.get("memory_size") or d.get("total_memory") or 0
print("memory_size=" + str(int(mem)))
print("working_set=" + str(int(d.get("max_recommended_working_set_size") or 0)))
print("memory_limit=" + str(int(d.get("memory_limit") or 0)))
print("cmat_f16=" + str(int(d.get("cooperative_matrix_f16_8") or 0)))
' <<<"$mlx_json")
fi

if (( mlx_ok )) && [[ ${mlx_default_dev,,} == device\(gpu* ]]; then
  printf 'mlx_venv: PASS (version=%s default_device="%s" device_name="%s" driver=%s icd_source=%s cmat_f16_8=%d memory_mib=%d working_set_mib=%d)\n' \
    "$mlx_version" "$mlx_default_dev" "$mlx_dev_name" "$mlx_driver" "${mlx_icd_source:-unknown}" \
    "$mlx_cmat_f16" "$(( mlx_memory_size / 1048576 ))" "$(( mlx_working_set / 1048576 ))"
else
  reason=$mlx_state
  [[ -n $mlx_error ]] && reason=$mlx_error
  [[ $mlx_state == "ok" && $mlx_ok == 0 && -z $mlx_error ]] && reason="invalid_json"
  [[ $mlx_ok == 1 && -n $mlx_default_dev ]] && reason="non_gpu_default_device"
  printf 'mlx_venv: FAIL (python=%s reason=%s default_device="%s")\n' \
    "$(sanitize_path "$mlx_python")" "$reason" "$mlx_default_dev"
  issues=$((issues + 1))
fi

# --- 3. GPU core count check (MLX vs Vulkan active_cu and DT apple,core-mask) ---
hw_cores=0
hw_cores_source="none"
if (( vk_active_cu > 0 )); then
  hw_cores=$vk_active_cu
  hw_cores_source="vulkan_shader_core2"
elif (( dt_cores > 0 )); then
  hw_cores=$dt_cores
  hw_cores_source="dt_core_mask"
fi

if (( mlx_gpu_cores == 0 && hw_cores == 0 )); then
  printf 'gpu_cores: INFO (mlx_gpu_cores=0 hw_cores=0 reason=no_core_count_sources)\n'
elif (( hw_cores > 0 && mlx_gpu_cores == hw_cores )); then
  printf 'gpu_cores: PASS (mlx=%d hw=%d source=%s vulkan_active_cu=%d dt_core_mask=%d)\n' \
    "$mlx_gpu_cores" "$hw_cores" "$hw_cores_source" "$vk_active_cu" "$dt_cores"
elif (( hw_cores > 0 && mlx_gpu_cores != hw_cores )); then
  if (( allow_core_mismatch )); then
    printf 'gpu_cores: WARN (mlx=%d hw=%d source=%s vulkan_active_cu=%d dt_core_mask=%d reason=mlx_static_chip_table_mismatch)\n' \
      "$mlx_gpu_cores" "$hw_cores" "$hw_cores_source" "$vk_active_cu" "$dt_cores"
  else
    printf 'gpu_cores: FAIL (mlx=%d hw=%d source=%s vulkan_active_cu=%d dt_core_mask=%d reason=mlx_static_chip_table_mismatch)\n' \
      "$mlx_gpu_cores" "$hw_cores" "$hw_cores_source" "$vk_active_cu" "$dt_cores"
    issues=$((issues + 1))
  fi
else
  printf 'gpu_cores: INFO (mlx=%d hw=unknown vulkan_active_cu=%d dt_core_mask=%d)\n' \
    "$mlx_gpu_cores" "$vk_active_cu" "$dt_cores"
fi

# --- 4. GPU memory / VRAM cap check (TTM pages_limit vs aurora gpu_memory vs MemTotal) ---
mem_total_mib=$(( mem_total_bytes / 1048576 ))
ttm_state="absent"
ttm_pages=0
if [[ -r $ttm_pages_limit ]]; then
  raw_ttm=$(awk 'NR == 1 && $1 ~ /^[0-9]+$/ { print $1 }' "$ttm_pages_limit")
  if [[ -n $raw_ttm ]]; then
    ttm_pages=$raw_ttm
    ttm_state="present"
  fi
fi

aurora_mem_file=""
aurora_pct_file=""
shopt -s nullglob
for f in "$drm_dir"/card*/device/gpu_memory; do
  if [[ -r $f ]]; then
    aurora_mem_file=$f
    pct_cand="${f%/gpu_memory}/gpu_mem_limit_pct"
    [[ -r $pct_cand ]] && aurora_pct_file=$pct_cand
    break
  fi
done
shopt -u nullglob

aurora_limit=0
aurora_client_limit=0
aurora_user_committed=0
aurora_refused=0
aurora_pct="unknown"

if [[ -n $aurora_mem_file ]]; then
  while read -r key val _; do
    [[ $val =~ ^[0-9]+$ ]] || continue
    case $key in
      limit) aurora_limit=$val ;;
      client_limit) aurora_client_limit=$val ;;
      user_committed) aurora_user_committed=$val ;;
      refused) aurora_refused=$val ;;
    esac
  done <"$aurora_mem_file"
fi
if [[ -n $aurora_pct_file ]]; then
  raw_pct=$(awk 'NR == 1 && $1 ~ /^[0-9]+$/ { print $1 }' "$aurora_pct_file")
  [[ -n $raw_pct ]] && aurora_pct=$raw_pct
fi

if [[ $ttm_state == "present" ]]; then
  page_bytes=$(getconf PAGESIZE 2>/dev/null || printf '4096')
  ttm_mib=$(( ttm_pages * page_bytes / 1048576 ))
  ttm_pct=0
  (( mem_total_bytes > 0 )) && ttm_pct=$(( (ttm_pages * page_bytes * 100) / mem_total_bytes ))
  printf 'ttm_memory: INFO (pages_limit=%d limit_mib=%d pct_of_ram=%d mem_total_mib=%d)\n' \
    "$ttm_pages" "$ttm_mib" "$ttm_pct" "$mem_total_mib"
else
  printf 'ttm_memory: PASS (pages_limit=absent mem_total_mib=%d note=apple_aurora_uses_shmem_memacct)\n' \
    "$mem_total_mib"
fi

if [[ -n $aurora_mem_file ]]; then
  client_mib=$(( aurora_client_limit / 1048576 ))
  device_mib=$(( aurora_limit / 1048576 ))
  mlx_mib=$(( mlx_memory_size / 1048576 ))
  if (( aurora_client_limit > 0 && mlx_memory_size > aurora_client_limit )); then
    over_mib=$(( (mlx_memory_size - aurora_client_limit + 1048575) / 1048576 ))
    if (( allow_heap_over_limit )); then
      printf 'gpu_memory: WARN (gpu_mem_limit_pct=%s device_limit_mib=%d client_limit_mib=%d mlx_heap_mib=%d over_by_mib=%d mem_total_mib=%d refused=%d reason=mlx_heap_exceeds_kernel_client_limit)\n' \
        "$aurora_pct" "$device_mib" "$client_mib" "$mlx_mib" "$over_mib" "$mem_total_mib" "$aurora_refused"
    else
      printf 'gpu_memory: FAIL (gpu_mem_limit_pct=%s device_limit_mib=%d client_limit_mib=%d mlx_heap_mib=%d over_by_mib=%d mem_total_mib=%d refused=%d reason=mlx_heap_exceeds_kernel_client_limit)\n' \
        "$aurora_pct" "$device_mib" "$client_mib" "$mlx_mib" "$over_mib" "$mem_total_mib" "$aurora_refused"
      issues=$((issues + 1))
    fi
  else
    printf 'gpu_memory: PASS (gpu_mem_limit_pct=%s device_limit_mib=%d client_limit_mib=%d mlx_heap_mib=%d mem_total_mib=%d refused=%d)\n' \
      "$aurora_pct" "$device_mib" "$client_mib" "$mlx_mib" "$mem_total_mib" "$aurora_refused"
  fi
else
  printf 'gpu_memory: INFO (aurora_gpu_memory=absent mem_total_mib=%d mlx_heap_mib=%d)\n' \
    "$mem_total_mib" "$(( mlx_memory_size / 1048576 ))"
fi

# --- 5. Installed omarchy_m_test / lab test gpu.mlx venv detection check ---
if (( ${#pkg_dirs[@]} == 0 )); then
  if [[ -n ${OMARCHY_M_TEST_PKG_DIR:-} ]]; then
    pkg_dirs+=("$OMARCHY_M_TEST_PKG_DIR")
  else
    home_dir=${HOME:-/root}
    shopt -s nullglob
    for d in "$home_dir"/.local/share/lab/engine/*/omarchy-m-test/omarchy_m_test; do
      [[ -d $d ]] && pkg_dirs+=("$d")
    done
    shopt -u nullglob
    if [[ -d "$home_dir/.local/share/omarchy-m-test/omarchy_m_test" ]]; then
      pkg_dirs+=("$home_dir/.local/share/omarchy-m-test/omarchy_m_test")
    fi
  fi
fi

check_compute_py_venv_support() {
  local path=$1
  [[ -r $path ]] || { printf 'missing'; return 0; }
  awk '
    BEGIN { has_venv_path = 0; has_mlx_fn = 0 }
    {
      line = $0
      sub(/#.*$/, "", line)
      if (line ~ /\/usr\/lib\/omarchy-mlx\/venv\/bin\/python/) has_venv_path = 1
      if (line ~ /^[[:space:]]*def _mlx\(/) has_mlx_fn = 1
    }
    END {
      if (!has_mlx_fn) {
        print "unrecognized"
      } else if (has_venv_path) {
        print "ok"
      } else {
        print "unpatched"
      }
    }
  ' "$path"
}

emit_cli_status() {
  local state=$1 detail=$2
  if [[ $state == "ok" ]]; then
    printf 'omarchy_m_test: PASS (%s)\n' "$detail"
  elif (( skip_cli_check && ! require_cli_fix )); then
    printf 'omarchy_m_test: INFO (%s skip_cli_check=yes)\n' "$detail"
  else
    printf 'omarchy_m_test: FAIL (%s)\n' "$detail"
    issues=$((issues + 1))
  fi
}

if (( ${#pkg_dirs[@]} == 0 )); then
  if (( require_cli_fix )); then
    printf 'omarchy_m_test: FAIL (missing=no_installed_package_dir_found)\n'
    issues=$((issues + 1))
  else
    printf 'omarchy_m_test: INFO (missing=no_installed_package_dir_found)\n'
  fi
else
  for dir in "${pkg_dirs[@]}"; do
    compute_path="$dir/compute.py"
    c_state=$(check_compute_py_venv_support "$compute_path")
    clean_dir=$(sanitize_path "$dir")
    if [[ $c_state == "ok" ]]; then
      emit_cli_status "ok" "path=$clean_dir gpu_mlx_venv=supported"
    else
      emit_cli_status "$c_state" "path=$clean_dir compute_py=$c_state reason=missing_omarchy_mlx_venv_fallback"
    fi
  done
fi

if (( issues == 0 )); then
  printf 'result: PASS (0 issues)\n'
  exit 0
fi

printf 'result: FAIL (%d issues)\n' "$issues"
exit 1
