#!/bin/bash
# Does Aurora's Rusticl run OpenCL on the Mac's GPU, and under which
# RUSTICL_ENABLE name? A `lab run --script` test (OMS-108) that installs
# nothing: pacman downloads opencl-aurora and what it needs into a
# temporary root, and the OpenCL loader is pointed at it.
#
#   lab run <mac> --script tools/lab-opencl-probe.sh --script-timeout 40m \
#       --payload clpeak.tar.gz=bench-clpeak-linux-arm64.tar.gz
#
# clpeak is the Lab's pinned build (bench-3: clpeak 3.0.5, sha256 d029b352...).
# The Lab's benchmark runs it with RUSTICL_ENABLE=asahi; a desktop program has
# it unset. Each clpeak run is capped (3 x 5 + 10 min), and the script exits
# non-zero when one fails.
set -euo pipefail

in=${MACLAB_IN:?run this through lab run --script with --payload clpeak.tar.gz=...}
work=$(mktemp -d /var/tmp/oms108-cl.XXXXXX)
trap 'rm -rf "$work"' EXIT
tar -xzf "$in/clpeak.tar.gz" -C "$work"
clpeak=$work/bench-clpeak/bin/clpeak

echo "== kernel $(uname -r); DRM driver $(basename "$(readlink /sys/class/drm/renderD128/device/driver)")"
pacman -Q mesa-aurora vulkan-aurora 2>&1 || true
pacman -Q opencl-aurora ocl-icd 2>&1 || true
ls /etc/OpenCL/vendors 2>&1 || true
pacman -Si opencl-aurora 2>&1 | grep -E '^(Repository|Version|Depends On)' || true

mkdir -p "$work/cache" "$work/root"
# pacman 7 downloads as its DownloadUser (alpm), which must reach the cache.
# Without one, pacman downloads as root, which owns the cache already.
dl_user=$(pacman-conf DownloadUser 2>/dev/null || true)
if [[ -n $dl_user ]] && id "$dl_user" >/dev/null 2>&1; then
    chmod 755 "$work"
    chown "$dl_user:" "$work/cache"
fi
pacman -Sw --noconfirm --cachedir "$work/cache" opencl-aurora ocl-icd >/dev/null
for p in "$work"/cache/*.pkg.tar.*; do
    [[ $p == *.sig ]] && continue
    bsdtar -xf "$p" -C "$work/root" --exclude '.PKGINFO' --exclude '.BUILDINFO' --exclude '.MTREE' --exclude '.INSTALL'
done
ls "$work/cache" | grep -v '\.sig$'

export LD_LIBRARY_PATH=$work/root/usr/lib
export OCL_ICD_VENDORS=$work/root/etc/OpenCL/vendors
failed=0
run() { # enable-name|unset seconds clpeak-args...
    local rc=0 env=(env -u RUSTICL_ENABLE)
    [[ $1 == unset ]] || env=(env "RUSTICL_ENABLE=$1")
    "${env[@]}" timeout "$2" "$clpeak" --opencl "${@:3}" 2>&1 || rc=$?
    ((rc == 0)) || { echo "clpeak exit $rc"; failed=1; }
}
for name in unset asahi aurora; do
    echo "== RUSTICL_ENABLE=$name"
    run "$name" 300 --global-memory-bandwidth
done
echo "== RUSTICL_ENABLE=aurora single-precision compute"
run aurora 600 --single-precision-compute
exit "$failed"
