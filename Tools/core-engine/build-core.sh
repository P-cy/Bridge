#!/bin/sh
# Builds Bridge's "core" Wine 11 engine (`cxwine-11.0-core-1`):
# CrossOver 26.3.0 Wine 11 + the three universal zero-pause patches from Recall:
#   1. wine-server-registry-save.patch  (fork-based registry save: eliminates ~0.1s pauses every 30s)
#   2. wine-ntdll-syscall-log.patch     (lock-free Unix dlopen, msync fd fix, WINE_GAME_MODE exec hook)
#   3. wine-win32u-display-log.patch    (font-handle hang fix, per-app DPI)
#
# Leaves Mac driver & D3DMetal untouched so the resulting engine hosts BOTH
# stock DXMT v0.81 and Apple D3DMetal 3.0 safely.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
WORK="${BRIDGE_CORE_WORK:-$REPO/research/core-build}"
ENGINES="${BRIDGE_ENGINES:-$HOME/Library/Application Support/Bridge/Engines}"
BASE_ENGINE="$ENGINES/cxwine-11.0"
TARGET_ENGINE="$ENGINES/cxwine-11.0-core-1"
PATCH_DIR="$REPO/research/recall-src/recall/patches"

for p in wine-server-registry-save.patch wine-ntdll-syscall-log.patch wine-win32u-display-log.patch; do
    if [ ! -f "$PATCH_DIR/$p" ]; then
        echo "Missing patch: $PATCH_DIR/$p" >&2
        exit 1
    fi
done

if [ ! -d "$REPO/research/crossover-src/sources/wine" ] || [ ! -d "$REPO/research/build-cx" ]; then
    echo "Missing research/crossover-src or research/build-cx. See docs/building-the-engine.md." >&2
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

    echo "Applying the 3 core patches ..."
    cd "$WORK/crossover-src/sources/wine"
    for p in wine-server-registry-save.patch wine-ntdll-syscall-log.patch wine-win32u-display-log.patch; do
        echo "  -> $p"
        /usr/bin/patch -p1 --forward < "$PATCH_DIR/$p"
    done

    # Point build-cx Makefile/config paths to the cloned source tree instead of original research/crossover-src.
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

echo "Building patched Wine targets (wineserver, ntdll, win32u) ..."
date '+start %H:%M:%S'
# Touch patched sources so make rebuilds them cleanly against the cloned tree.
touch \
    "$WORK/crossover-src/sources/wine/server/registry.c" \
    "$WORK/crossover-src/sources/wine/dlls/ntdll/unix/loader.c" \
    "$WORK/crossover-src/sources/wine/dlls/ntdll/unix/msync.c" \
    "$WORK/crossover-src/sources/wine/dlls/win32u/font.c" 2>/dev/null || true

make -j6
date '+built %H:%M:%S'

STAGE="$WORK/stage"
rm -rf "$STAGE"
mkdir -p "$STAGE"
make install DESTDIR="$STAGE"

STAGE_ROOT="$STAGE$REPO/research/cxwine"
if [ ! -x "$STAGE_ROOT/bin/wine" ]; then
    # Fallback: find staged prefix containing bin/wine
    STAGE_ROOT=$(find "$STAGE" -path "*/bin/wine" -type f | head -n 1 | sed 's|/bin/wine$||')
fi

if [ -z "$STAGE_ROOT" ] || [ ! -x "$STAGE_ROOT/bin/wine" ]; then
    echo "Could not locate staged wine install under $STAGE" >&2
    exit 1
fi

TMP_ENGINE="$ENGINES/.build-core-$$"
rm -rf "$TMP_ENGINE"
/bin/cp -Rc "$BASE_ENGINE" "$TMP_ENGINE"
python3 "$REPO/Tools/tuned-engine/overlay.py" "$STAGE_ROOT" "$TMP_ENGINE"

# Verify WINE_GAME_MODE and WINEMSYNC symbols are present in the new ntdll.so.
if ! strings "$TMP_ENGINE/lib/wine/x86_64-unix/ntdll.so" | grep -q "WINE_GAME_MODE"; then
    echo "ERROR: Built ntdll.so is missing WINE_GAME_MODE!" >&2
    rm -rf "$TMP_ENGINE"
    exit 1
fi
if ! strings "$TMP_ENGINE/lib/wine/x86_64-unix/ntdll.so" | grep -q "WINEMSYNC"; then
    echo "ERROR: Built ntdll.so is missing WINEMSYNC!" >&2
    rm -rf "$TMP_ENGINE"
    exit 1
fi

rm -rf "$TARGET_ENGINE"
mv "$TMP_ENGINE" "$TARGET_ENGINE"
# Clear stale derived graphics clones of core so Bridge rebuilds them with the new core Wine.
rm -rf "$ENGINES/cxwine-11.0-core-1-dxmt-"* "$ENGINES/cxwine-11.0-core-1-d3dmetal-"*

echo "Installed $TARGET_ENGINE successfully!"
"$TARGET_ENGINE/bin/wine" --version
