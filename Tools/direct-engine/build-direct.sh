#!/bin/sh
# Builds Bridge's isolated "direct" Wine 11 engine (`cxwine-11.0-direct-1`):
# CrossOver 26.3.0 Wine 11 +
#   1. wine-server-registry-save.patch   (forked registry saves: no 30s pauses)
#   2. wine-ntdll-syscall-log.patch      (lock-free Unix dlopen, msync fd fix, WINE_GAME_MODE)
#   3. wine-win32u-display-log.patch     (font-handle fix, per-app DPI)
#   4. wine-winemac-activation.patch     (Recall: skips ~16ms display re-read on left click, hides menu/Dock)
#   5. wine-mouselook.patch              (Recall: opt-in raw mouselook via WINEMAC_MOUSELOOK)
#   6. wine-audio-devices.patch          (Recall: audio device hot-swap)
#   7. winemac-direct-scanout.patch      (Bridge: opt-in WINEMAC_DIRECT_SCANOUT=1 Cocoa layer clearing)
#
# Installed in an ISOLATED engine folder (`cxwine-11.0-direct-1`) so `cxwine-11.0-core-1`
# (Golden Baseline) is NEVER modified or overwritten. Hosts BOTH DXMT v0.81 and D3DMetal 3.0.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
WORK="${BRIDGE_DIRECT_WORK:-$REPO/research/direct-build}"
ENGINES="${BRIDGE_ENGINES:-$HOME/Library/Application Support/Bridge/Engines}"
BASE_ENGINE="$ENGINES/cxwine-11.0"
TARGET_ENGINE="$ENGINES/cxwine-11.0-direct-1"
RECALL_PATCHES="$REPO/research/recall-src/recall/patches"
DIRECT_PATCH="$HERE/winemac-direct-scanout.patch"

# Recall patches MUST stay in Recall's exact dependency order:
# wine-v1-canvas -> wine-mouselook -> wine-server-registry-save ->
# wine-ntdll-syscall-log -> wine-win32u-display-log ->
# wine-winemac-activation -> wine-audio-devices -> Bridge winemac-direct-scanout.
PATCH_LIST="
$RECALL_PATCHES/wine-v1-canvas.patch
$RECALL_PATCHES/wine-mouselook.patch
$RECALL_PATCHES/wine-server-registry-save.patch
$RECALL_PATCHES/wine-ntdll-syscall-log.patch
$RECALL_PATCHES/wine-win32u-display-log.patch
$RECALL_PATCHES/wine-winemac-activation.patch
$RECALL_PATCHES/wine-audio-devices.patch
$DIRECT_PATCH
"

for p in $PATCH_LIST; do
    if [ ! -f "$p" ]; then
        echo "Missing patch: $p" >&2
        exit 1
    fi
done

if [ ! -d "$REPO/research/crossover-src/sources/wine" ] || [ ! -d "$REPO/research/build-cx" ]; then
    echo "Missing research/crossover-src or research/build-cx." >&2
    exit 1
fi

if [ ! -x "$BASE_ENGINE/bin/wine" ]; then
    echo "Missing base standard engine at $BASE_ENGINE" >&2
    exit 1
fi

if [ ! -d "$WORK/crossover-src" ]; then
    echo "Cloning CrossOver source and build tree (APFS copy-on-write) into $WORK ..."
    mkdir -p "$WORK"
    /bin/cp -Rc "$REPO/research/crossover-src" "$WORK/crossover-src"
    /bin/cp -Rc "$REPO/research/build-cx" "$WORK/build-cx"

    echo "Applying core + Recall MacDrv + Bridge direct-scanout patches ..."
    cd "$WORK/crossover-src/sources/wine"
    for p in $PATCH_LIST; do
        echo "  -> $(basename "$p")"
        /usr/bin/patch -p1 --forward < "$p"
    done

    echo "Updating source paths in cloned build-cx ..."
    python3 - "$REPO/research/crossover-src" "$WORK/crossover-src" "$WORK/build-cx" <<'PY'
import pathlib, sys
old_src, new_src, build_dir = sys.argv[1], sys.argv[2], pathlib.Path(sys.argv[3])
for name in ["Makefile", "config.status"]:
    p = build_dir / name
    if p.exists():
        data = p.read_text(errors="surrogateescape")
        updated = data.replace(old_src, new_src)
        if updated != data:
            p.write_text(updated, errors="surrogateescape")
PY
fi

cd "$WORK/build-cx"
set +u
. ./env.sh
set -u

echo "Building patched Wine targets (wineserver, ntdll, win32u, winemac, audio) ..."
date '+start %H:%M:%S'
make -j6
date '+built %H:%M:%S'

STAGE="$WORK/stage"
rm -rf "$STAGE"
mkdir -p "$STAGE"
make install DESTDIR="$STAGE"

STAGE_ROOT="$STAGE$REPO/research/cxwine"
if [ ! -x "$STAGE_ROOT/bin/wine" ]; then
    STAGE_ROOT=$(find "$STAGE" -path "*/bin/wine" -type f | head -n 1 | sed 's|/bin/wine$||')
fi

TMP_ENGINE="$ENGINES/.build-direct-$$"
rm -rf "$TMP_ENGINE"
/bin/cp -Rc "$BASE_ENGINE" "$TMP_ENGINE"
python3 "$REPO/Tools/tuned-engine/overlay.py" "$STAGE_ROOT" "$TMP_ENGINE"

# Verify all required markers exist in the built libraries.
strings "$TMP_ENGINE/lib/wine/x86_64-unix/ntdll.so" | grep -q "WINE_GAME_MODE"
strings "$TMP_ENGINE/lib/wine/x86_64-unix/ntdll.so" | grep -q "WINEMSYNC"
strings "$TMP_ENGINE/lib/wine/x86_64-unix/winemac.so" | grep -q "WINEMAC_DIRECT_SCANOUT"
strings "$TMP_ENGINE/lib/wine/x86_64-unix/winemac.so" | grep -q "WINEMAC_MOUSELOOK"

rm -rf "$TARGET_ENGINE"
mv "$TMP_ENGINE" "$TARGET_ENGINE"
rm -rf "$ENGINES/cxwine-11.0-direct-1-dxmt-"* "$ENGINES/cxwine-11.0-direct-1-d3dmetal-"*

echo "Installed $TARGET_ENGINE successfully (core engine untouched)!"
"$TARGET_ENGINE/bin/wine" --version
