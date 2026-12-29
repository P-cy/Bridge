#!/bin/sh
# Checks that a built Wine engine works from any folder on a clean Mac.
# Usage: verify-engine.sh <engine-dir>
set -eu

ENGINE=$(cd "$1" && pwd)
HERE=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d "${TMPDIR:-/tmp}/bridge-verify.XXXXXX")
cleanup() {
    WINEPREFIX="$T/prefix" "$T/moved engine/bin/wineserver" -k 2>/dev/null || true
    rm -rf "$T"
}
trap cleanup EXIT
fail() { echo "FAILED: $1" >&2; exit 1; }

U="$ENGINE/lib/wine/x86_64-unix"
grep -q WINEMSYNC "$U/ntdll.so" || fail "msync support missing"
grep -q CX_APPLEGPTK_LIBD3DSHARED_PATH "$U/ntdll.so" || fail "D3DMetal hook missing"
grep -q CX_ACTIVE_GRAPHICS_BACKEND "$U/win32u.so" || fail "graphics backend hook missing"
[ ! -e "$ENGINE/lib/external/D3DMetal.framework" ] || fail "Apple D3DMetal must not be bundled"
if grep -rlE '/Users/[A-Za-z0-9_-]+/' "$ENGINE" | head -5 | grep .; then fail "build machine paths inside engine"; fi

# Every library must load on the oldest macOS the README promises.
for f in "$ENGINE"/lib/*.dylib "$U"/*.so "$ENGINE/bin/wine" "$ENGINE/bin/wineserver"; do
    min=$(otool -l "$f" | awk '/LC_BUILD_VERSION/{b=1} /LC_VERSION_MIN_MACOSX/{v=1} b&&$1=="minos"{print $2;exit} v&&$1=="version"{print $2;exit}')
    [ "${min%%.*}" -le 13 ] || fail "$(basename "$f") needs macOS $min"
done

# A weak system function is missing on older systems, so calling it unchecked
# crashes there. These ones Wine checks before it calls them, except the last:
# Xcode 16 marks it weak, but every macOS since 10.6 has it.
KNOWN='os_sync_wait_on_address|os_sync_wake_by_address|__ulock_wait2|_availability_version_check|_dispatch_once_f'
if nm -mA "$U"/*.so "$ENGINE"/bin/* 2>/dev/null | grep 'weak external.*from libSystem' | grep -vE "$KNOWN"; then
    fail "calls system functions that older macOS versions do not have"
fi

# Run from another folder, with a space in its name like "Application Support".
cp -Rc "$ENGINE" "$T/moved engine" 2>/dev/null || cp -R "$ENGINE" "$T/moved engine"
W="$T/moved engine"
export WINEPREFIX="$T/prefix" WINEMSYNC=1 WINEDLLOVERRIDES="mscoree=d;mshtml=d;winemenubuilder.exe=d"
export DYLD_FALLBACK_LIBRARY_PATH="$W/lib"
"$W/bin/wine" --version
"$W/bin/wine" wineboot --init >"$T/boot.log" 2>&1 || { tail -40 "$T/boot.log"; fail "wineboot"; }
"$W/bin/wineserver" -w
[ -f "$T/prefix/drive_c/windows/system32/kernel32.dll" ] || fail "64-bit system files missing"
[ -f "$T/prefix/drive_c/windows/syswow64/kernel32.dll" ] || fail "32-bit system files missing"
if grep -iE 'cannot find the FreeType|failed to load libgnutls|Library not loaded' "$T/boot.log"; then
    fail "a runtime library did not load"
fi
"$W/bin/wine" cmd /c ver 2>/dev/null | grep -q "Microsoft Windows" || fail "64-bit cmd.exe"
"$W/bin/wine" 'C:\windows\syswow64\cmd.exe' /c ver 2>/dev/null | grep -q "Microsoft Windows" || fail "32-bit cmd.exe"
if command -v x86_64-w64-mingw32-gcc >/dev/null; then
    x86_64-w64-mingw32-gcc -O1 "$HERE/tests/patched-code.c" -o "$T/patched-code.exe"
    "$W/bin/wine" "$T/patched-code.exe" 2>/dev/null || fail "code that is being patched crashes the program"
fi
echo "Engine verified: $ENGINE"
