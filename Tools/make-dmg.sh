#!/bin/sh
# Creates a clean drag-and-drop macOS disk image (`dist/Bridge-macOS.dmg`)
# containing Bridge.app, an Applications symlink and a short Read Me, laid out over
# the picture that Tools/dmg/background.swift draws.
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
APP_SRC="${1:-$REPO/dist/Bridge-macOS/Bridge.app}"
DMG_OUT="${2:-$REPO/dist/Bridge-macOS.dmg}"

if [ ! -d "$APP_SRC" ]; then
    echo "ERROR: Bridge.app not found at $APP_SRC. Run Tools/package-release.sh first." >&2
    exit 1
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/bridge-dmg.XXXXXX")
trap 'hdiutil detach "$WORK/mount/Bridge" -force >/dev/null 2>&1 || true; rm -rf "$WORK"' EXIT
STAGE="$WORK/stage"
mkdir "$STAGE"

cp -R "$APP_SRC" "$STAGE/Bridge.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Read Me.txt" <<'NOTE'
BRIDGE
Windows games on your Mac


INSTALL

  1. Drag Bridge into the Applications folder.
  2. Open Bridge. macOS blocks it the first time. Click Done.
  3. Open System Settings > Privacy & Security.
     Scroll down and click Open Anyway.

  You only do this once. macOS asks because Bridge is free
  and is not notarized by Apple.


PLAY

  1. Click Set Up Steam and wait a few minutes.
  2. Click Open Steam, sign in and install a game.
  3. Click Close Steam, pick your game and click Play.


"BRIDGE IS DAMAGED"?

  Open Terminal, paste this line and press Return:

  xattr -dr com.apple.quarantine /Applications/Bridge.app


HELP

  https://github.com/P-cy/Bridge
NOTE

# The picture behind the icons, sharp on Retina and normal screens.
mkdir "$STAGE/.background"
swift "$HERE/dmg/background.swift" 1 "$WORK/1.png"
swift "$HERE/dmg/background.swift" 2 "$WORK/2.png"
tiffutil -cathidpicheck "$WORK/1.png" "$WORK/2.png" -out "$STAGE/.background/bridge.tiff" >/dev/null 2>&1
cp "$APP_SRC/Contents/Resources/AppIcon.icns" "$STAGE/.VolumeIcon.icns"

rm -f "$DMG_OUT"
mkdir -p "$(dirname "$DMG_OUT")"

# Finder's layout file points at the picture, so it is written inside the image.
hdiutil create -volname "Bridge" -srcfolder "$STAGE" -fs HFS+ -format UDRW -ov "$WORK/rw.dmg" >/dev/null
mkdir "$WORK/mount"
MOUNT="$WORK/mount/Bridge"
hdiutil attach "$WORK/rw.dmg" -mountpoint "$MOUNT" -nobrowse -noautoopen >/dev/null
python3 "$HERE/dmg/layout.py" "$MOUNT" .background/bridge.tiff
# "This disk has its own icon".
xattr -wx com.apple.FinderInfo 0000000000000000040000000000000000000000000000000000000000000000 "$MOUNT"
rm -rf "$MOUNT/.fseventsd" "$MOUNT/.Trashes"
hdiutil detach "$MOUNT" >/dev/null || { sleep 3; hdiutil detach "$MOUNT" -force >/dev/null; }
hdiutil convert "$WORK/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG_OUT" >/dev/null

hdiutil verify "$DMG_OUT" >/dev/null
ls -lh "$DMG_OUT"
echo "Created verified DMG: $DMG_OUT"
