#!/bin/sh
# Builds the DXMT that goes with the tuned engine: NerRobDog/dxmt@c5dc3a0d plus
# Recall 1.6.7's seven patches, against the patched Wine build tree.
# See docs/building-the-engine.md.
#
#   build-dxmt.sh          64-bit DLLs and winemetal.so  -> dxmt-install-plain
#   build-dxmt.sh win32    32-bit DLLs                   -> dxmt-install-plain-win32
#
# "plain" means no NVIDIA stand-ins (nvapi64.dll, nvngx.dll) and no d3d12, so
# the MetalFX-through-DLSS path is not in this build.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=$(cd "${BRIDGE_ENGINE_WORK:-$HERE/../../research/recall-build}" && pwd)
T="$WORK/tools"
S="$WORK/dxmt-source"
case "${1:-win64}" in
  win64) CROSS=build-win64.txt; NAME=plain ;;
  win32) CROSS=build-win32.txt; NAME=plain-win32 ;;
  *) echo "usage: $0 [win64|win32]" >&2; exit 2 ;;
esac
# llvm-mingw compiles the Windows side; Apple's command line tools compile
# winemetal.so. The shader wrapper in the source calls Xcode's Metal compiler.
export PATH="$T/llvm-mingw-20251216-ucrt-macos-universal/bin:$T/python/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
date '+start %H:%M:%S'
RECONF=""
[ -f "$WORK/dxmt-build-$NAME/meson-private/coredata.dat" ] && RECONF="--reconfigure"
meson setup "$WORK/dxmt-build-$NAME" "$S" --cross-file "$S/$CROSS" --buildtype=release \
  --prefix "$WORK/dxmt-install-$NAME" --strip \
  -Dnative_llvm_path="$T/clang+llvm-15.0.7-x86_64-apple-darwin21.0" \
  -Dwine_build_path="$WORK/build-cx" -Denable_tests=false \
  -Denable_nvapi=false -Denable_nvngx=false -Denable_d3d12=false $RECONF
if [ "$NAME" = plain ]; then
  meson compile -C "$WORK/dxmt-build-$NAME" -j 5
  meson install -C "$WORK/dxmt-build-$NAME" --no-rebuild
else
  # The source's replay tools are written for 64-bit only, so a full 32-bit
  # build stops there. Build just the four DLLs (each .postproc step marks its
  # DLL as one of Wine's own) and copy them out, stripped as an install would.
  OUT="$WORK/dxmt-install-$NAME/i386-windows"
  ninja -C "$WORK/dxmt-build-$NAME" -j 5 src/winemetal/winemetal.dll.postproc \
    src/dxgi/dxgi.dll.postproc src/d3d11/d3d11.dll.postproc src/d3d10/d3d10core.dll.postproc
  mkdir -p "$OUT"
  for f in winemetal/winemetal.dll dxgi/dxgi.dll d3d11/d3d11.dll d3d10/d3d10core.dll; do
    cp "$WORK/dxmt-build-$NAME/src/$f" "$OUT/"
    i686-w64-mingw32-strip "$OUT/${f##*/}"
  done
fi
date '+done %H:%M:%S'
