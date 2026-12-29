#!/bin/sh
# Builds Bridge's relocatable "standard" engine (cxwine-11.0) from the LGPL
# Wine source inside CrossOver 26.3.0 plus the fixes in patches/, on an Apple
# Silicon Mac.
#
# Usage: build-standard.sh <work-dir>
# Output: <work-dir>/cxwine-11.0, <work-dir>/release/*
#
# Runtime libraries (FreeType, GnuTLS, SDL2, MoltenVK) come from Gcenx's Wine
# package. Homebrew no longer ships Intel bottles, and libraries compiled on the
# build machine would only load on that macOS version or newer.
# Homebrew supplies only headers and compilers:
#   brew install mingw-w64 bison flex freetype gnutls sdl2-compat
set -eu

[ $# -eq 1 ] || { echo "Usage: $0 <work-dir>" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$1"
WORK=$(cd "$1" && pwd)
JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"
BREW=$(brew --prefix)

SRC_URL="https://media.codeweavers.com/pub/crossover/source/crossover-sources-26.3.0.tar.gz"
SRC_SHA="ac99c8ca4b3848f3e81784135f023df266b61c2345726ea55a50b3e030dd6872"
LIB_URL="https://github.com/Gcenx/macOS_Wine_builds/releases/download/11.0_1/wine-stable-11.0_1-macos-x64.tar.xz"
LIB_SHA="b50dc50ec7f41d58b115a6b685d4d1315ba3c797bd3aa0f49213f2703cb82388"

# fetch <url> <sha256> <file>
fetch() {
    [ -f "$3" ] || { curl -fSL --retry 3 -sS -o "$3.part" "$1" && mv "$3.part" "$3"; }
    echo "$2  $3" | shasum -a 256 -c - >/dev/null || { echo "Checksum mismatch: $3" >&2; exit 1; }
}

cd "$WORK"
fetch "$SRC_URL" "$SRC_SHA" crossover-sources.tar.gz
fetch "$LIB_URL" "$LIB_SHA" wine-libs.tar.xz
if [ ! -d sources ]; then
    rm -rf sources.part && mkdir sources.part
    tar -xzf crossover-sources.tar.gz -C sources.part --strip-components 1 sources/wine
    for p in "$HERE"/patches/*.patch; do
        patch -d sources.part/wine -p1 --forward < "$p"
    done
    mv sources.part sources
fi
if [ ! -d libs ]; then
    rm -rf unpack libs.part && mkdir unpack libs.part
    tar -xf wine-libs.tar.xz -C unpack
    find unpack -path '*/Resources/wine/lib/*.dylib' -maxdepth 7 -exec cp -P {} libs.part/ \;
    [ -f libs.part/libfreetype.6.dylib ] || { echo "Runtime libraries not found in package" >&2; exit 1; }
    # The package names its libraries "libfoo.dylib" with no folder. configure
    # cannot read that name, and build tools linked to them do not start.
    for lib in libs.part/*.dylib; do
        [ -L "$lib" ] && continue
        install_name_tool -id "@rpath/$(basename "$lib")" "$lib" 2>/dev/null
        codesign --force --sign - "$lib" 2>/dev/null
    done
    mv libs.part libs
fi

SRC="$WORK/sources/wine"
# CodeWeavers generates this header at build time and leaves it out of the archive.
if [ ! -f "$SRC/include/distversion.h" ]; then
    cat > "$SRC/include/distversion.h" <<'H'
#define WINDEBUG_WHAT_HAPPENED_MESSAGE "This can be caused by a problem in the program or a deficiency in Wine."
#define WINDEBUG_USER_SUGGESTION_MESSAGE "Use Copy Report in Bridge when reporting this problem."
H
fi

export MACOSX_DEPLOYMENT_TARGET=13.0
export PATH="$BREW/opt/bison/bin:$BREW/opt/flex/bin:$PATH"
MAP="-ffile-prefix-map=$WORK=."
L="-L$WORK/libs"

mkdir -p build
cd build
if [ ! -f Makefile ]; then
    # The macOS 27 SDK declares pipe2, which older systems do not have. Wine
    # would call it without checking and crash at startup.
    # Without --build/--host, configure targets this Mac's own ARM processor.
    # PKG_CONFIG=false keeps configure away from Homebrew's arm64 libraries.
    "$SRC/configure" --build=x86_64-apple-darwin --host=x86_64-apple-darwin \
        CC="clang -arch x86_64" \
        CFLAGS="-O2 $MAP" CROSSCFLAGS="-O2 $MAP" \
        LDFLAGS="$L -Wl,-rpath,$WORK/libs -Wl,-headerpad_max_install_names" \
        PKG_CONFIG=false ac_cv_func_pipe2=no \
        FREETYPE_CFLAGS="-I$BREW/include/freetype2" FREETYPE_LIBS="$L -lfreetype" \
        GNUTLS_CFLAGS="-I$BREW/include" GNUTLS_LIBS="$L -lgnutls" \
        SDL2_CFLAGS="-I$BREW/include/SDL2 -I$BREW/include" SDL2_LIBS="$L -lSDL2" \
        --enable-archs=i386,x86_64 --disable-tests \
        --without-x --without-gstreamer --without-ffmpeg --without-krb5 \
        --without-cups --without-sane --without-dbus --without-inotify \
        --without-pcsclite --without-pcap --without-usb \
        --with-freetype --with-gnutls --with-sdl --with-vulkan \
        --prefix=/opt/bridge-wine
fi
for name in FREETYPE:libfreetype.6 GNUTLS:libgnutls.30 SDL2:libSDL2-2.0.0 MOLTENVK:libMoltenVK; do
    grep -q "^#define SONAME_LIB${name%%:*} \"${name#*:}.dylib\"" include/config.h \
        || { echo "configure did not find ${name#*:}.dylib" >&2; exit 1; }
done
make -j"$JOBS"

cd "$WORK"
rm -rf stage cxwine-11.0
make -C build install-lib DESTDIR="$WORK/stage" >/dev/null
mv stage/opt/bridge-wine cxwine-11.0

# Wine opens these at run time, so they never show up as linked dependencies.
for lib in libfreetype.6.dylib libgnutls.30.dylib libSDL2-2.0.0.dylib libMoltenVK.dylib; do
    cp -L "libs/$lib" "cxwine-11.0/lib/$lib"
done
python3 "$HERE/../bundle-engine-dylibs.py" "$WORK/cxwine-11.0" "$WORK/libs"

cp "$SRC/COPYING.LIB" cxwine-11.0/COPYING.LIB
cp "$HERE/ENGINE-LICENSES.txt" cxwine-11.0/THIRD-PARTY-LICENSES.txt
cp -R "$HERE/licenses" cxwine-11.0/licenses
"$HERE/verify-engine.sh" "$WORK/cxwine-11.0"

rm -rf release
mkdir release
tar --options xz:threads=0 -cJf release/cxwine-11.0-macos-x64.tar.xz cxwine-11.0
tar --options xz:threads=0 -cJf release/cxwine-11.0-source.tar.xz sources/wine
cp "$SRC/COPYING.LIB" release/
cp "$HERE/ENGINE-LICENSES.txt" release/THIRD-PARTY-LICENSES.txt
(cd release && shasum -a 256 ./*.tar.xz | sed 's| \./| |' | tee SHA256SUMS.txt)
