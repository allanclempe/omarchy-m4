#!/bin/bash
# Does Aurora's Rusticl run OpenCL on the Mac's GPU, and under which
# RUSTICL_ENABLE name? A `lab run --script` test (OMS-108) that installs
# nothing: pacman downloads opencl-aurora and what it needs into a
# temporary root, and the OpenCL loader is pointed at it.
#
#   lab run <mac> --script tools/lab-opencl-probe.sh --script-timeout 30m \
#       --payload clpeak.tar.gz=bench-clpeak-linux-arm64.tar.gz
#
# clpeak is the Lab's pinned build (bench-3: clpeak 3.0.5, sha256 d029b352...).
# The Lab's benchmark runs it with RUSTICL_ENABLE=asahi.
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
chmod 755 "$work"
chown alpm: "$work/cache" 2>/dev/null || chmod 777 "$work/cache"
pacman -Sw --noconfirm --cachedir "$work/cache" opencl-aurora ocl-icd >/dev/null
for p in "$work"/cache/*.pkg.tar.*; do
    [[ $p == *.sig ]] && continue
    bsdtar -xf "$p" -C "$work/root" --exclude '.PKGINFO' --exclude '.BUILDINFO' --exclude '.MTREE' --exclude '.INSTALL'
done
ls "$work/cache" | grep -v '\.sig$'

export LD_LIBRARY_PATH=$work/root/usr/lib
export OCL_ICD_VENDORS=$work/root/etc/OpenCL/vendors
for name in asahi aurora; do
    echo "== RUSTICL_ENABLE=$name"
    RUSTICL_ENABLE=$name timeout 600 "$clpeak" --opencl --global-memory-bandwidth 2>&1 | head -25 || true
done
echo "== RUSTICL_ENABLE=aurora single-precision compute"
RUSTICL_ENABLE=aurora timeout 900 "$clpeak" --opencl --single-precision-compute 2>&1 | head -25 || true
