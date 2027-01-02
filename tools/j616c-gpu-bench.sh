#!/usr/bin/env bash
# Read-only reproducible GPU benchmark and telemetry helper for the MacBook Pro
# 16" M4 Max (Mac16,5 / J616c / T6041, OMS-57 & OMS-71).
#
# Runs:
#   1. GLES 3.2 surfaceless compute microbenchmark: FP32 ALU TFLOPS + Mem BW (GB/s)
#   2. MLX Vulkan GEMM microbenchmark: FP32, FP16, BF16 (NN) and BF16 (NT) TFLOPS
#   3. Read-only system/GPU telemetry: kernel, power profile, platform-profile
#      class, AC/battery state, agx_stats, gpu_memory, gpu_mem_limit_pct,
#      device-tree apple,core-mask GPU core count, and MLX device_info alignment.
#
# Usage:
#   bash tools/j616c-gpu-bench.sh [OPTIONS]
#
# Options:
#   --json                      Print JSON report to stdout
#   --out PATH                  Write JSON report atomically to PATH
#   --skip-gles                 Skip GLES 3.2 FP32/bandwidth microbenchmark
#   --skip-mlx                  Skip MLX Vulkan GEMM microbenchmark
#   --dry-run                   Inspect environment/telemetry without compiling or running benchmarks
#   --mlx-python PATH           Python executable with mlx.core (default: /usr/lib/omarchy-mlx/venv/bin/python)
#   --mlx-size N                Square matrix size for MLX GEMM (default: 4096)
#   --mlx-iters K               Timed iterations per MLX GEMM dtype (default: 10)
#   --gles-bin PATH             Prebuilt or mock GLES benchmark executable (skips gcc compile)
#   --mock-dir DIR              Mock directory root for unit tests (bin/, gpu/, power_supply/,
#                               platform_profile/, dt_gpu/, optional mlx_python, optional gles_bin)
#   --gpu-dir DIR               Override GPU sysfs directory
#   --power-supply-dir DIR      Override /sys/class/power_supply directory
#   --platform-profile-dir DIR  Override /sys/class/platform-profile directory
#   --dt-gpu-dir DIR            Override device-tree GPU directory containing apple,core-mask
#   -h, --help                  Show this help and exit 0
#
# Exit codes:
#   0  Success (all requested benchmarks and telemetry succeeded, or --dry-run)
#   1  One or more requested (non-skipped) benchmarks failed or was unavailable
#   2  Usage error or missing explicit input path
set -euo pipefail

json_stdout=0
out_file=""
skip_gles=0
skip_mlx=0
dry_run=0
mlx_python="${MLX_PYTHON:-}"
mlx_python_explicit=0
[[ -n $mlx_python ]] && mlx_python_explicit=1
mlx_size=4096
mlx_iters=10
gles_bin="${GLES_BENCH_BIN:-}"
gles_bin_explicit=0
[[ -n $gles_bin ]] && gles_bin_explicit=1
mock_dir=""
gpu_dir="${GPU_SYSFS_DIR:-}"
gpu_dir_explicit=0
[[ -n $gpu_dir ]] && gpu_dir_explicit=1
power_supply_dir="${POWER_SUPPLY_DIR:-}"
power_supply_explicit=0
[[ -n $power_supply_dir ]] && power_supply_explicit=1
platform_profile_dir="${PLATFORM_PROFILE_DIR:-}"
platform_profile_explicit=0
[[ -n $platform_profile_dir ]] && platform_profile_explicit=1
dt_gpu_dir="${DT_GPU_DIR:-}"
dt_gpu_explicit=0
[[ -n $dt_gpu_dir ]] && dt_gpu_explicit=1

usage() {
  local rc=${1:-2}
  cat >&2 <<'EOF'
usage: j616c-gpu-bench.sh [--json] [--out PATH] [--skip-gles] [--skip-mlx] [--dry-run]
                          [--mlx-python PATH] [--mlx-size N] [--mlx-iters K] [--gles-bin PATH]
                          [--mock-dir DIR] [--gpu-dir DIR] [--power-supply-dir DIR]
                          [--platform-profile-dir DIR] [--dt-gpu-dir DIR] [-h|--help]
EOF
  exit "$rc"
}

require_arg() {
  if (($# < 2)) || [[ -z $2 ]]; then
    usage 2
  fi
}

while (($#)); do
  case $1 in
    --json) json_stdout=1 ;;
    --out)
      require_arg "$@"
      out_file=$2
      shift
      ;;
    --skip-gles) skip_gles=1 ;;
    --skip-mlx) skip_mlx=1 ;;
    --dry-run) dry_run=1 ;;
    --mlx-python)
      require_arg "$@"
      mlx_python=$2
      mlx_python_explicit=1
      shift
      ;;
    --mlx-size)
      require_arg "$@"
      mlx_size=$2
      shift
      ;;
    --mlx-iters)
      require_arg "$@"
      mlx_iters=$2
      shift
      ;;
    --gles-bin)
      require_arg "$@"
      gles_bin=$2
      gles_bin_explicit=1
      shift
      ;;
    --mock-dir)
      require_arg "$@"
      mock_dir=$2
      shift
      ;;
    --gpu-dir)
      require_arg "$@"
      gpu_dir=$2
      gpu_dir_explicit=1
      shift
      ;;
    --power-supply-dir)
      require_arg "$@"
      power_supply_dir=$2
      power_supply_explicit=1
      shift
      ;;
    --platform-profile-dir)
      require_arg "$@"
      platform_profile_dir=$2
      platform_profile_explicit=1
      shift
      ;;
    --dt-gpu-dir)
      require_arg "$@"
      dt_gpu_dir=$2
      dt_gpu_explicit=1
      shift
      ;;
    -h|--help) usage 0 ;;
    *) usage 2 ;;
  esac
  shift
done

if [[ ! $mlx_size =~ ^[1-9][0-9]*$ ]]; then
  echo "j616c-gpu-bench: --mlx-size must be a positive integer (got '$mlx_size')" >&2
  exit 2
fi
if [[ ! $mlx_iters =~ ^[1-9][0-9]*$ ]]; then
  echo "j616c-gpu-bench: --mlx-iters must be a positive integer (got '$mlx_iters')" >&2
  exit 2
fi

if [[ -n $mock_dir ]]; then
  if [[ ! -d $mock_dir ]]; then
    echo "j616c-gpu-bench: --mock-dir not found: $mock_dir" >&2
    exit 2
  fi
  if [[ -d "$mock_dir/bin" ]]; then
    export PATH="$mock_dir/bin:$PATH"
  fi
  ((!gpu_dir_explicit)) && [[ -d "$mock_dir/gpu" ]] && gpu_dir="$mock_dir/gpu"
  ((!power_supply_explicit)) && [[ -d "$mock_dir/power_supply" ]] && power_supply_dir="$mock_dir/power_supply"
  ((!platform_profile_explicit)) && [[ -d "$mock_dir/platform_profile" ]] && platform_profile_dir="$mock_dir/platform_profile"
  ((!dt_gpu_explicit)) && [[ -d "$mock_dir/dt_gpu" ]] && dt_gpu_dir="$mock_dir/dt_gpu"
  if ((!mlx_python_explicit)) && [[ -x "$mock_dir/mlx_python" ]]; then
    mlx_python="$mock_dir/mlx_python"
  fi
  if ((!gles_bin_explicit)) && [[ -x "$mock_dir/gles_bin" ]]; then
    gles_bin="$mock_dir/gles_bin"
  fi
fi

# Validate explicit path overrides
if ((gpu_dir_explicit)) && [[ ! -d $gpu_dir ]]; then
  echo "j616c-gpu-bench: --gpu-dir not found: $gpu_dir" >&2
  exit 2
fi
if ((power_supply_explicit)) && [[ ! -d $power_supply_dir ]]; then
  echo "j616c-gpu-bench: --power-supply-dir not found: $power_supply_dir" >&2
  exit 2
fi
if ((platform_profile_explicit)) && [[ ! -d $platform_profile_dir ]]; then
  echo "j616c-gpu-bench: --platform-profile-dir not found: $platform_profile_dir" >&2
  exit 2
fi
if ((dt_gpu_explicit)) && [[ ! -d $dt_gpu_dir ]]; then
  echo "j616c-gpu-bench: --dt-gpu-dir not found: $dt_gpu_dir" >&2
  exit 2
fi
if ((gles_bin_explicit)) && [[ ! -x $gles_bin ]]; then
  echo "j616c-gpu-bench: --gles-bin not executable: $gles_bin" >&2
  exit 2
fi
if ((mlx_python_explicit)) && [[ ! -x $mlx_python ]]; then
  echo "j616c-gpu-bench: --mlx-python not executable: $mlx_python" >&2
  exit 2
fi

# Auto-discover system paths only when not running under a mock root
if [[ -z $mock_dir ]]; then
  if [[ -z $gpu_dir ]]; then
    for cand in /sys/devices/platform/28a600000.gpu /sys/bus/platform/devices/*.gpu; do
      if [[ -d $cand && ( -r "$cand/agx_stats" || -r "$cand/gpu_memory" ) ]]; then
        gpu_dir=$cand
        break
      fi
    done
  fi
  [[ -z $power_supply_dir && -d /sys/class/power_supply ]] && power_supply_dir="/sys/class/power_supply"
  [[ -z $platform_profile_dir && -d /sys/class/platform-profile ]] && platform_profile_dir="/sys/class/platform-profile"
  if [[ -z $dt_gpu_dir ]]; then
    for cand in /proc/device-tree/gpu@288000000 /proc/device-tree/gpu@*; do
      if [[ -r "$cand/apple,core-mask" ]]; then
        dt_gpu_dir=$cand
        break
      fi
    done
  fi
  if [[ -z $mlx_python ]]; then
    if [[ -x /usr/lib/omarchy-mlx/venv/bin/python ]]; then
      mlx_python="/usr/lib/omarchy-mlx/venv/bin/python"
    elif command -v python3 >/dev/null 2>&1; then
      mlx_python=$(command -v python3)
    fi
  fi
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "j616c-gpu-bench: python3 is required to format telemetry and reports" >&2
  exit 2
fi

workdir=""
tmp_out=""
cleanup() {
  if [[ -n $tmp_out && -f $tmp_out ]]; then
    rm -f -- "$tmp_out"
  fi
  if [[ -n $workdir && -d $workdir ]]; then
    rm -rf -- "$workdir"
  fi
}
trap cleanup EXIT

ensure_workdir() {
  if [[ -z $workdir ]]; then
    workdir=$(mktemp -d "${TMPDIR:-/tmp}/j616c-gpu-bench.XXXXXX")
  fi
}

gcc_path=""
if command -v gcc >/dev/null 2>&1; then
  gcc_path=$(command -v gcc)
fi

gles_status="skipped"
gles_error=""
gles_json="{}"

mlx_status="skipped"
mlx_error=""
mlx_json="{}"

run_gles_bench() {
  local bin_to_run=""
  if [[ -n $gles_bin ]]; then
    bin_to_run=$gles_bin
  else
    if [[ -z $gcc_path ]]; then
      gles_status="unavailable"
      gles_error="gcc not found in PATH"
      return 1
    fi
    ensure_workdir
    bin_to_run="$workdir/gles_bench"
    local c_src="$workdir/gles_bench.c"
    cat >"$c_src" <<'EOF'
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
#include <time.h>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES3/gl32.h>

static void print_json_escaped(const char *s) {
    putchar('"');
    if (s) {
        for (; *s; s++) {
            unsigned char c = (unsigned char)*s;
            if (c == '"' || c == '\\') {
                putchar('\\');
                putchar(c);
            } else if (c >= 0x20 && c < 0x7f) {
                putchar(c);
            } else {
                printf("\\u%04x", c);
            }
        }
    }
    putchar('"');
}

static void check_shader(GLuint s, const char *tag) {
    GLint ok = 0;
    glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char buf[1024];
        glGetShaderInfoLog(s, sizeof(buf), NULL, buf);
        fprintf(stderr, "%s compile failed: %s\n", tag, buf);
        exit(1);
    }
}

static void check_program(GLuint p, const char *tag) {
    GLint ok = 0;
    glGetProgramiv(p, GL_LINK_STATUS, &ok);
    if (!ok) {
        char buf[1024];
        glGetProgramInfoLog(p, sizeof(buf), NULL, buf);
        fprintf(stderr, "%s link failed: %s\n", tag, buf);
        exit(1);
    }
}

int main(void) {
    PFNEGLGETPLATFORMDISPLAYEXTPROC get_dpy =
        (PFNEGLGETPLATFORMDISPLAYEXTPROC)eglGetProcAddress("eglGetPlatformDisplayEXT");
    if (!get_dpy) {
        fprintf(stderr, "eglGetPlatformDisplayEXT unavailable\n");
        return 1;
    }
    EGLDisplay dpy = get_dpy(EGL_PLATFORM_SURFACELESS_MESA, EGL_DEFAULT_DISPLAY, NULL);
    if (dpy == EGL_NO_DISPLAY) {
        fprintf(stderr, "EGL_PLATFORM_SURFACELESS_MESA display unavailable\n");
        return 1;
    }
    EGLint maj = 0, min = 0;
    if (!eglInitialize(dpy, &maj, &min)) {
        fprintf(stderr, "eglInitialize failed\n");
        return 1;
    }
    if (!eglBindAPI(EGL_OPENGL_ES_API)) {
        fprintf(stderr, "eglBindAPI(EGL_OPENGL_ES_API) failed\n");
        return 1;
    }
    EGLint ca[] = { EGL_SURFACE_TYPE, EGL_PBUFFER_BIT, EGL_RENDERABLE_TYPE, EGL_OPENGL_ES3_BIT, EGL_NONE };
    EGLConfig cfg = NULL;
    EGLint nc = 0;
    if (!eglChooseConfig(dpy, ca, &cfg, 1, &nc) || nc < 1) {
        cfg = EGL_NO_CONFIG_KHR;
    }
    EGLint xa[] = { EGL_CONTEXT_MAJOR_VERSION, 3, EGL_CONTEXT_MINOR_VERSION, 2, EGL_NONE };
    EGLContext ctx = eglCreateContext(dpy, cfg, EGL_NO_CONTEXT, xa);
    if (ctx == EGL_NO_CONTEXT) {
        fprintf(stderr, "eglCreateContext(GLES 3.2) failed\n");
        return 1;
    }
    if (!eglMakeCurrent(dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, ctx)) {
        fprintf(stderr, "eglMakeCurrent failed\n");
        return 1;
    }

    const char *cs =
        "#version 320 es\n"
        "layout(local_size_x = 256) in;\n"
        "layout(std430, binding = 0) buffer Buf { vec4 data[]; };\n"
        "uniform int iters; uniform vec4 uc; uniform vec4 ud;\n"
        "void main() {\n"
        "  uint idx = gl_GlobalInvocationID.x;\n"
        "  vec4 a = data[idx], b = a + ud, c = a - ud, d = a * uc;\n"
        "  for (int i = 0; i < iters; i++) {\n"
        "    a = fma(a, uc, ud); b = fma(b, uc, ud); c = fma(c, uc, ud); d = fma(d, uc, ud);\n"
        "    a = fma(a, uc, ud); b = fma(b, uc, ud); c = fma(c, uc, ud); d = fma(d, uc, ud);\n"
        "  }\n"
        "  data[idx] = a + b + c + d;\n"
        "}\n";
    GLuint sh = glCreateShader(GL_COMPUTE_SHADER);
    glShaderSource(sh, 1, &cs, NULL);
    glCompileShader(sh);
    check_shader(sh, "CS");
    GLuint prg = glCreateProgram();
    glAttachShader(prg, sh);
    glLinkProgram(prg);
    check_program(prg, "CS");
    glUseProgram(prg);

    const uint32_t groups = 4096, N = groups * 256;
    GLuint ssbo = 0;
    glGenBuffers(1, &ssbo);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER, ssbo);
    float *init = (float *)malloc((size_t)N * 16);
    if (!init) {
        fprintf(stderr, "malloc failed for ALU buffer\n");
        return 1;
    }
    for (uint32_t i = 0; i < N * 4; i++) init[i] = 0.5f + (i & 15) * 0.001f;
    glBufferData(GL_SHADER_STORAGE_BUFFER, (GLsizeiptr)N * 16, init, GL_DYNAMIC_COPY);
    glBindBufferBase(GL_SHADER_STORAGE_BUFFER, 0, ssbo);
    free(init);

    const int iters = 512, runs = 30;
    glUniform1i(glGetUniformLocation(prg, "iters"), iters);
    glUniform4f(glGetUniformLocation(prg, "uc"), 0.9999f, 0.9998f, 0.9997f, 0.9996f);
    glUniform4f(glGetUniformLocation(prg, "ud"), 0.0001f, 0.0002f, 0.0003f, 0.0004f);
    glDispatchCompute(groups, 1, 1);
    glMemoryBarrier(GL_SHADER_STORAGE_BARRIER_BIT);
    glFinish();

    struct timespec t0, t1;
    clock_gettime(CLOCK_MONOTONIC, &t0);
    for (int r = 0; r < runs; r++) {
        glDispatchCompute(groups, 1, 1);
        glMemoryBarrier(GL_SHADER_STORAGE_BARRIER_BIT);
    }
    glFinish();
    clock_gettime(CLOCK_MONOTONIC, &t1);
    double dt = (t1.tv_sec - t0.tv_sec) + (t1.tv_nsec - t0.tv_nsec) * 1e-9;
    if (dt <= 0.0) {
        fprintf(stderr, "invalid ALU timing\n");
        return 1;
    }
    float *p = (float *)glMapBufferRange(GL_SHADER_STORAGE_BUFFER, 0, 16, GL_MAP_READ_BIT);
    volatile float sink1 = p ? p[0] : 0.0f;
    (void)sink1;
    if (p) glUnmapBuffer(GL_SHADER_STORAGE_BUFFER);
    double tflops = ((double)N * iters * 8.0 * 4.0 * 2.0 * runs) / (dt * 1e12);

    const char *cs_bw =
        "#version 320 es\n"
        "layout(local_size_x = 256) in;\n"
        "layout(std430, binding = 0) readonly buffer Src { vec4 s[]; };\n"
        "layout(std430, binding = 1) writeonly buffer Dst { vec4 d[]; };\n"
        "void main() { uint i = gl_GlobalInvocationID.x; d[i] = s[i] + vec4(1.0); }\n";
    GLuint sh2 = glCreateShader(GL_COMPUTE_SHADER);
    glShaderSource(sh2, 1, &cs_bw, NULL);
    glCompileShader(sh2);
    check_shader(sh2, "BW");
    GLuint prg2 = glCreateProgram();
    glAttachShader(prg2, sh2);
    glLinkProgram(prg2);
    check_program(prg2, "BW");
    glUseProgram(prg2);

    const uint32_t bw_groups = 32768;
    const size_t bytes = (size_t)bw_groups * 256 * 16;
    float *src = (float *)malloc(bytes);
    if (!src) {
        fprintf(stderr, "malloc failed for BW buffer\n");
        return 1;
    }
    for (size_t i = 0; i < bytes / 4; i++) src[i] = (float)(i & 255);
    GLuint b0 = 0, b1 = 0;
    glGenBuffers(1, &b0);
    glGenBuffers(1, &b1);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER, b0);
    glBufferData(GL_SHADER_STORAGE_BUFFER, (GLsizeiptr)bytes, src, GL_STATIC_COPY);
    glBindBuffer(GL_SHADER_STORAGE_BUFFER, b1);
    glBufferData(GL_SHADER_STORAGE_BUFFER, (GLsizeiptr)bytes, src, GL_DYNAMIC_COPY);
    free(src);

    glBindBufferBase(GL_SHADER_STORAGE_BUFFER, 0, b0);
    glBindBufferBase(GL_SHADER_STORAGE_BUFFER, 1, b1);
    glDispatchCompute(bw_groups, 1, 1);
    glMemoryBarrier(GL_SHADER_STORAGE_BARRIER_BIT);
    glFinish();

    clock_gettime(CLOCK_MONOTONIC, &t0);
    const int bw_runs = 40;
    for (int r = 0; r < bw_runs; r++) {
        glDispatchCompute(bw_groups, 1, 1);
        glMemoryBarrier(GL_SHADER_STORAGE_BARRIER_BIT);
    }
    glFinish();
    clock_gettime(CLOCK_MONOTONIC, &t1);
    double dt2 = (t1.tv_sec - t0.tv_sec) + (t1.tv_nsec - t0.tv_nsec) * 1e-9;
    if (dt2 <= 0.0) {
        fprintf(stderr, "invalid BW timing\n");
        return 1;
    }
    glBindBuffer(GL_SHADER_STORAGE_BUFFER, b1);
    float *p2 = (float *)glMapBufferRange(GL_SHADER_STORAGE_BUFFER, 0, 16, GL_MAP_READ_BIT);
    volatile float sink2 = p2 ? p2[0] : 0.0f;
    (void)sink2;
    if (p2) glUnmapBuffer(GL_SHADER_STORAGE_BUFFER);
    double gbps = (2.0 * (double)bytes * (double)bw_runs) / (dt2 * 1e9);

    char agx_buf[4096];
    int have_agx = 0;
    const char *agx_path = getenv("J616C_AGX_STATS_PATH");
    if (agx_path && *agx_path) {
        FILE *af = fopen(agx_path, "r");
        if (af) {
            size_t n = fread(agx_buf, 1, sizeof(agx_buf) - 1, af);
            fclose(af);
            if (n > 0) {
                agx_buf[n] = '\0';
                have_agx = 1;
            }
        }
    }

    const char *renderer = (const char *)glGetString(GL_RENDERER);
    printf("{\"gles3_fp32_tflops\": %.3f, \"gles3_mem_bw_gbps\": %.2f, \"renderer\": ", tflops, gbps);
    print_json_escaped(renderer ? renderer : "unknown");
    if (have_agx) {
        printf(", \"agx_stats_raw\": ");
        print_json_escaped(agx_buf);
    }
    printf("}\n");

    glDeleteBuffers(1, &ssbo);
    glDeleteBuffers(1, &b0);
    glDeleteBuffers(1, &b1);
    glDeleteProgram(prg);
    glDeleteProgram(prg2);
    glDeleteShader(sh);
    glDeleteShader(sh2);
    eglMakeCurrent(dpy, EGL_NO_SURFACE, EGL_NO_SURFACE, EGL_NO_CONTEXT);
    eglDestroyContext(dpy, ctx);
    eglTerminate(dpy);
    return 0;
}
EOF
    local compile_err
    if ! compile_err=$("$gcc_path" -O2 "$c_src" -o "$bin_to_run" -lEGL -lGLESv2 2>&1); then
      gles_status="error"
      gles_error="compile failed: ${compile_err%%$'\n'*}"
      return 1
    fi
  fi

  ensure_workdir
  local out err_file agx_path=""
  [[ -n $gpu_dir && -r "$gpu_dir/agx_stats" ]] && agx_path="$gpu_dir/agx_stats"
  err_file="$workdir/gles.err"
  if out=$(J616C_AGX_STATS_PATH="$agx_path" "$bin_to_run" 2>"$err_file"); then
    if python3 - "$out" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert isinstance(d, dict)
for k in ("gles3_fp32_tflops", "gles3_mem_bw_gbps"):
    assert isinstance(d.get(k), (int, float))
PY
    then
      gles_status="ok"
      gles_json=$out
      return 0
    else
      gles_status="error"
      gles_error="invalid JSON output from GLES benchmark"
      return 1
    fi
  else
    gles_status="error"
    gles_error=$(head -n 1 "$err_file" 2>/dev/null || echo "GLES benchmark failed")
    [[ -z $gles_error ]] && gles_error="GLES benchmark exited non-zero"
    return 1
  fi
}

run_mlx_bench() {
  if [[ -z $mlx_python || ! -x $mlx_python ]]; then
    mlx_status="unavailable"
    mlx_error="MLX python executable not found"
    return 1
  fi

  ensure_workdir
  local out err_file agx_path=""
  [[ -n $gpu_dir && -r "$gpu_dir/agx_stats" ]] && agx_path="$gpu_dir/agx_stats"
  err_file="$workdir/mlx.err"
  if out=$("$mlx_python" - "$mlx_size" "$mlx_iters" "$agx_path" 2>"$err_file" <<'PY'
import json, sys, time
import mlx.core as mx

N = int(sys.argv[1])
iters = int(sys.argv[2])
agx_path = sys.argv[3] if len(sys.argv) > 3 else ""

SAFE_INFO_KEYS = (
    "device_name",
    "marketing_name",
    "driver",
    "driver_info",
    "driver_sha",
    "api_version",
    "icd_source",
    "gpu_cores",
    "memory_size",
    "total_memory",
    "max_recommended_working_set_size",
    "unified_memory",
    "cooperative_matrix_f32_8",
    "cooperative_matrix_f16_8",
    "cooperative_matrix_bf16_8",
)

raw_info = mx.device_info() if hasattr(mx, "device_info") else {}
device_info = {}
for k in SAFE_INFO_KEYS:
    if k in raw_info:
        v = raw_info[k]
        if isinstance(v, (int, float, bool, str)) or v is None:
            device_info[k] = v
        else:
            device_info[k] = str(v)

def bench_gemm(dtype, transpose_b=False):
    a = mx.random.normal((N, N)).astype(dtype)
    b = mx.random.normal((N, N)).astype(dtype)
    mx.eval(a, b)
    c = (a @ b.T) if transpose_b else (a @ b)
    mx.eval(c)
    t0 = time.perf_counter()
    for _ in range(iters):
        c = (a @ b.T) if transpose_b else (a @ b)
        mx.eval(c)
    dt = time.perf_counter() - t0
    return round((2.0 * N * N * N * iters) / (dt * 1e12), 3)

res = {
    "mlx_version": getattr(mx, "__version__", "unknown"),
    "mlx_size": N,
    "mlx_iters": iters,
    "mlx_vk_fp32_gemm_tflops": bench_gemm(mx.float32, False),
    "mlx_vk_fp16_gemm_tflops": bench_gemm(mx.float16, False),
    "mlx_vk_bf16_gemm_tflops": bench_gemm(mx.bfloat16, False),
    "mlx_vk_bf16_nt_gemm_tflops": bench_gemm(mx.bfloat16, True),
    "device_info": device_info,
}
if agx_path:
    try:
        with open(agx_path, "r", encoding="utf-8", errors="replace") as f:
            res["agx_stats_raw"] = f.read().strip()
    except OSError:
        pass
print(json.dumps(res))
PY
  ); then
    if python3 - "$out" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
assert isinstance(d, dict)
for k in ("mlx_vk_fp32_gemm_tflops", "mlx_vk_fp16_gemm_tflops", "mlx_vk_bf16_gemm_tflops"):
    assert isinstance(d.get(k), (int, float))
PY
    then
      mlx_status="ok"
      mlx_json=$out
      return 0
    else
      mlx_status="error"
      mlx_error="invalid JSON output from MLX benchmark"
      return 1
    fi
  else
    mlx_status="error"
    mlx_error=$(tail -n 1 "$err_file" 2>/dev/null || echo "MLX benchmark failed")
    [[ -z $mlx_error ]] && mlx_error="MLX benchmark exited non-zero"
    return 1
  fi
}

bench_failed=0
if ((dry_run)); then
  ((!skip_gles)) && gles_status="dry-run"
  ((!skip_mlx)) && mlx_status="dry-run"
else
  if ((!skip_gles)); then
    if ! run_gles_bench; then
      bench_failed=1
    fi
  fi
  if ((!skip_mlx)); then
    if ! run_mlx_bench; then
      bench_failed=1
    fi
  fi
fi

kernel_release=$(uname -r 2>/dev/null || echo "unknown")
power_profile="unavailable"
if command -v powerprofilesctl >/dev/null 2>&1; then
  power_profile=$(powerprofilesctl get 2>/dev/null | head -n 1 | tr -d '\r' || echo "unavailable")
  [[ -z $power_profile ]] && power_profile="unavailable"
fi

# Assemble final structured JSON report & print human or JSON output.
# Never reads serial numbers, hostnames, UUIDs, SSIDs, or raw $HOME paths.
report_json=$(python3 - \
  "$dry_run" "$kernel_release" "$power_profile" \
  "$gpu_dir" "$power_supply_dir" "$platform_profile_dir" "$dt_gpu_dir" \
  "$gles_status" "$gles_error" "$gles_json" \
  "$mlx_status" "$mlx_error" "$mlx_json" \
  "$mlx_size" "$mlx_iters" \
  "$([[ -n $gcc_path || -n $gles_bin ]] && echo 1 || echo 0)" \
  "$([[ -n $mlx_python && -x $mlx_python ]] && echo 1 || echo 0)" \
  <<'PY'
import glob, json, os, sys

dry_run = sys.argv[1] == "1"
kernel = sys.argv[2]
power_profile = sys.argv[3]
gpu_dir = sys.argv[4]
ps_dir = sys.argv[5]
pp_dir = sys.argv[6]
dt_gpu_dir = sys.argv[7]
gles_status = sys.argv[8]
gles_error = sys.argv[9]
gles_raw = json.loads(sys.argv[10]) if sys.argv[10] else {}
mlx_status = sys.argv[11]
mlx_error = sys.argv[12]
mlx_raw = json.loads(sys.argv[13]) if sys.argv[13] else {}
mlx_size = int(sys.argv[14])
mlx_iters = int(sys.argv[15])
gles_ready = sys.argv[16] == "1"
mlx_ready = sys.argv[17] == "1"

def read_text(path):
    try:
        with open(path, "r", encoding="utf-8", errors="replace") as f:
            return f.read().strip()
    except OSError:
        return None

def parse_kv(text):
    out = {}
    if not text:
        return out
    for line in text.splitlines():
        parts = line.strip().split(None, 1)
        if len(parts) != 2:
            continue
        k, v = parts
        if v.lstrip("-").isdigit():
            out[k] = int(v)
        else:
            out[k] = v
    return out

# Power supply (strictly safe files only: type, scope, online, status, power_now)
ac_online = None
battery_status = None
battery_power_w = None
if ps_dir and os.path.isdir(ps_dir):
    macsmc_ac = os.path.join(ps_dir, "macsmc-ac", "online")
    v = read_text(macsmc_ac)
    if v is not None and v.isdigit():
        ac_online = int(v)
    else:
        for entry in sorted(os.listdir(ps_dir)):
            sub = os.path.join(ps_dir, entry)
            if read_text(os.path.join(sub, "type")) == "Mains":
                ov = read_text(os.path.join(sub, "online"))
                if ov is not None and ov.isdigit():
                    ac_online = int(ov)
                    break

    bat_dir = os.path.join(ps_dir, "macsmc-battery")
    if not os.path.isdir(bat_dir):
        for entry in sorted(os.listdir(ps_dir)):
            sub = os.path.join(ps_dir, entry)
            if read_text(os.path.join(sub, "type")) == "Battery":
                scope = read_text(os.path.join(sub, "scope"))
                if scope in (None, "", "System"):
                    bat_dir = sub
                    break
    if os.path.isdir(bat_dir):
        battery_status = read_text(os.path.join(bat_dir, "status"))
        pnow = read_text(os.path.join(bat_dir, "power_now"))
        if pnow is not None and pnow.lstrip("-").isdigit():
            battery_power_w = round(abs(int(pnow)) / 1_000_000.0, 2)

# Platform profiles (/sys/class/platform-profile/*)
platform_profiles = []
if pp_dir and os.path.isdir(pp_dir):
    for entry in sorted(os.listdir(pp_dir)):
        sub = os.path.join(pp_dir, entry)
        if not os.path.isdir(sub):
            continue
        name = read_text(os.path.join(sub, "name"))
        prof = read_text(os.path.join(sub, "profile"))
        choices = read_text(os.path.join(sub, "choices"))
        if name or prof or choices:
            platform_profiles.append({
                "device": entry,
                "name": name,
                "profile": prof,
                "choices": choices.split() if choices else [],
            })

# GPU sysfs (agx_stats, gpu_mem_limit_pct, gpu_memory)
agx_stats = {}
agx_stats_source = None
gpu_mem_limit_pct = None
gpu_memory = {}
if isinstance(mlx_raw.get("agx_stats_raw"), str) and mlx_raw["agx_stats_raw"]:
    agx_stats = parse_kv(mlx_raw["agx_stats_raw"])
    agx_stats_source = "under_load"
elif isinstance(gles_raw.get("agx_stats_raw"), str) and gles_raw["agx_stats_raw"]:
    agx_stats = parse_kv(gles_raw["agx_stats_raw"])
    agx_stats_source = "under_load"
if gpu_dir and os.path.isdir(gpu_dir):
    if not agx_stats:
        agx_stats = parse_kv(read_text(os.path.join(gpu_dir, "agx_stats")))
        if agx_stats:
            agx_stats_source = "sysfs"
    pct = read_text(os.path.join(gpu_dir, "gpu_mem_limit_pct"))
    if pct is not None and pct.isdigit():
        gpu_mem_limit_pct = int(pct)
    gpu_memory = parse_kv(read_text(os.path.join(gpu_dir, "gpu_memory")))

# Device-tree apple,core-mask popcount -> exact fused GPU core count
dt_gpu_cores = None
if dt_gpu_dir and os.path.isdir(dt_gpu_dir):
    cm_path = os.path.join(dt_gpu_dir, "apple,core-mask")
    try:
        with open(cm_path, "rb") as f:
            raw_cm = f.read()
        if raw_cm:
            dt_gpu_cores = sum(bin(b).count("1") for b in raw_cm)
    except OSError:
        pass

SAFE_INFO_KEYS = (
    "device_name",
    "marketing_name",
    "driver",
    "driver_info",
    "driver_sha",
    "api_version",
    "icd_source",
    "gpu_cores",
    "memory_size",
    "total_memory",
    "max_recommended_working_set_size",
    "unified_memory",
    "cooperative_matrix_f32_8",
    "cooperative_matrix_f16_8",
    "cooperative_matrix_bf16_8",
)

mlx_dev = {}
if isinstance(mlx_raw.get("device_info"), dict):
    for k in SAFE_INFO_KEYS:
        if k in mlx_raw["device_info"]:
            mlx_dev[k] = mlx_raw["device_info"][k]

mlx_gpu_cores = mlx_dev.get("gpu_cores") if isinstance(mlx_dev.get("gpu_cores"), int) else None
mlx_memory_size = mlx_dev.get("memory_size") if isinstance(mlx_dev.get("memory_size"), int) else None

gpu_cores_match = None
if dt_gpu_cores is not None and mlx_gpu_cores is not None:
    gpu_cores_match = (dt_gpu_cores == mlx_gpu_cores)

client_limit = gpu_memory.get("client_limit") if isinstance(gpu_memory.get("client_limit"), int) else None
kernel_client_limit_mib = (client_limit // (1024 * 1024)) if (client_limit is not None and client_limit > 0) else None
mlx_memory_size_mib = (mlx_memory_size // (1024 * 1024)) if (mlx_memory_size is not None and mlx_memory_size > 0) else None
gpu_memory_overpromise_mib = None
if mlx_memory_size_mib is not None and kernel_client_limit_mib is not None:
    gpu_memory_overpromise_mib = mlx_memory_size_mib - kernel_client_limit_mib

util_status = agx_stats.get("utilisation_status")
agx_stats_healthy = None
if util_status is not None:
    agx_stats_healthy = (util_status == "valid" and agx_stats.get("busy_ns") != "stale")

report = {
    "schema_version": 1,
    "dry_run": dry_run,
    "system": {
        "kernel": kernel,
        "power_profile": power_profile,
        "platform_profiles": platform_profiles,
        "ac_online": ac_online,
        "battery_status": battery_status,
        "battery_power_w": battery_power_w,
    },
    "telemetry": {
        "dt_gpu_cores": dt_gpu_cores,
        "mlx_gpu_cores": mlx_gpu_cores,
        "gpu_cores_match": gpu_cores_match,
        "gpu_mem_limit_pct": gpu_mem_limit_pct,
        "gpu_memory": gpu_memory,
        "kernel_client_limit_mib": kernel_client_limit_mib,
        "mlx_memory_size_bytes": mlx_memory_size,
        "mlx_memory_size_mib": mlx_memory_size_mib,
        "gpu_memory_overpromise_mib": gpu_memory_overpromise_mib,
        "agx_stats": agx_stats,
        "agx_stats_source": agx_stats_source,
        "agx_stats_healthy": agx_stats_healthy,
    },
    "gles3": {
        "status": gles_status,
        "available": gles_ready,
        "renderer": gles_raw.get("renderer"),
        "fp32_tflops": gles_raw.get("gles3_fp32_tflops"),
        "mem_bw_gbps": gles_raw.get("gles3_mem_bw_gbps"),
    },
    "mlx_vulkan": {
        "status": mlx_status,
        "available": mlx_ready,
        "mlx_version": mlx_raw.get("mlx_version"),
        "size": mlx_raw.get("mlx_size", mlx_size),
        "iters": mlx_raw.get("mlx_iters", mlx_iters),
        "fp32_gemm_tflops": mlx_raw.get("mlx_vk_fp32_gemm_tflops"),
        "fp16_gemm_tflops": mlx_raw.get("mlx_vk_fp16_gemm_tflops"),
        "bf16_gemm_tflops": mlx_raw.get("mlx_vk_bf16_gemm_tflops"),
        "bf16_nt_gemm_tflops": mlx_raw.get("mlx_vk_bf16_nt_gemm_tflops"),
        "device_info": mlx_dev,
    },
}

if gles_error:
    report["gles3"]["error"] = gles_error
if mlx_error:
    report["mlx_vulkan"]["error"] = mlx_error

print(json.dumps(report, indent=2))
PY
)

if [[ -n $out_file ]]; then
  out_dir=$(dirname "$out_file")
  mkdir -p "$out_dir"
  tmp_out=$(mktemp "$out_dir/.j616c-gpu-bench.XXXXXX")
  printf '%s\n' "$report_json" >"$tmp_out"
  mv -f "$tmp_out" "$out_file"
  tmp_out=""
fi

if ((json_stdout)); then
  printf '%s\n' "$report_json"
else
  python3 - "$report_json" <<'PY'
import json, sys

r = json.loads(sys.argv[1])
s = r["system"]
t = r["telemetry"]
g = r["gles3"]
m = r["mlx_vulkan"]

mode = "dry-run" if r["dry_run"] else "live"
print(f"j616c-gpu-bench ({mode}):")
print(f"  kernel:           {s['kernel']}")
print(f"  power_profile:    {s['power_profile']} (ac_online={s['ac_online']}, battery={s['battery_status']}, power_w={s['battery_power_w']})")
pp_names = ",".join(f"{p['name']}={p['profile']}" for p in s["platform_profiles"]) or "none"
print(f"  platform_profile: {pp_names}")
print(f"  gpu_cores:        dt={t['dt_gpu_cores']} mlx={t['mlx_gpu_cores']} match={t['gpu_cores_match']}")
cl_mib = t.get("kernel_client_limit_mib")
mlx_mib = t.get("mlx_memory_size_mib")
print(f"  gpu_memory:       limit_pct={t['gpu_mem_limit_pct']} kernel_client_mib={cl_mib} mlx_mib={mlx_mib} overpromise_mib={t['gpu_memory_overpromise_mib']}")
agx = t["agx_stats"]
print(f"  agx_stats:        status={agx.get('utilisation_status')} samples={agx.get('utilisation_samples')} pstate={agx.get('pstate_status')} source={t.get('agx_stats_source')} healthy={t['agx_stats_healthy']}")
if g["status"] == "ok":
    print(f"  gles3:            PASS renderer={g['renderer']} fp32={g['fp32_tflops']} TFLOPS bw={g['mem_bw_gbps']} GB/s")
else:
    extra = f" ({g['error']})" if g.get("error") else ""
    print(f"  gles3:            {g['status'].upper()} available={g['available']}{extra}")
if m["status"] == "ok":
    print(f"  mlx_vulkan:       PASS N={m['size']} fp32={m['fp32_gemm_tflops']} fp16={m['fp16_gemm_tflops']} bf16={m['bf16_gemm_tflops']} bf16_nt={m['bf16_nt_gemm_tflops']} TFLOPS")
else:
    extra = f" ({m['error']})" if m.get("error") else ""
    print(f"  mlx_vulkan:       {m['status'].upper()} available={m['available']}{extra}")
PY
fi

exit "$bench_failed"
