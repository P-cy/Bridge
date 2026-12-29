#!/bin/sh
# Builds Bridge.app at the given path: release binaries, icon, recipes, licenses.
# Usage: make-app.sh <path/to/Bridge.app>
set -eu

[ $# -eq 1 ] || { echo "Usage: $0 <path/to/Bridge.app>" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
APP="$1"
VERSION="${BRIDGE_VERSION:-0.1.0}"
BUILD_NUM="${BRIDGE_BUILD:-10}"

# Always build: a stale binary in a release is worse than a slow script.
(cd "$REPO" && swift build -c release)
BIN_DIR=$(cd "$REPO" && swift build -c release --show-bin-path)

rm -rf "$APP"
RES="$APP/Contents/Resources"
mkdir -p "$APP/Contents/MacOS" "$RES/Licenses"

# One program under two names. As two files, macOS kept forgetting the player's
# answers and asked about the microphone and folders every time a game started.
cp "$BIN_DIR/BridgeApp" "$APP/Contents/MacOS/"
chmod 755 "$APP/Contents/MacOS/BridgeApp"
/usr/bin/strip "$APP/Contents/MacOS/BridgeApp"
ln -s BridgeApp "$APP/Contents/MacOS/bridge"
swift "$HERE/make-icon.swift" "$RES/AppIcon.icns"
cp -R "$BIN_DIR/Bridge_BridgeCore.bundle" "$RES/"

# The GPL and the licenses of the code compiled in must travel with the app.
cp "$REPO/LICENSE" "$RES/Licenses/LICENSE.txt"
cp "$REPO/THIRD_PARTY_LICENSES.md" "$RES/Licenses/"
cp "$REPO/.build/checkouts/swift-argument-parser/LICENSE.txt" "$RES/Licenses/swift-argument-parser-LICENSE.txt"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>th</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>BridgeApp</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.p-cy.bridge</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Bridge</string>
    <key>CFBundleDisplayName</key>
    <string>Bridge</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUM}</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.games</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Steam and some games use it for voice chat. You can say no and still play.</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Steam looks for other computers at home, and games use it to play over your own network. You can say no and still play online.</string>
    <key>NSHumanReadableCopyright</key>
    <string>GPLv3. Not affiliated with Apple, Valve or CodeWeavers.</string>
</dict>
</plist>
PLIST

mkdir -p "$RES/en.lproj" "$RES/th.lproj"
echo 'NSMicrophoneUsageDescription = "Steam and some games use it for voice chat. You can say no and still play.";' \
    > "$RES/en.lproj/InfoPlist.strings"
echo 'NSLocalNetworkUsageDescription = "Steam looks for other computers at home, and games use it to play over your own network. You can say no and still play online.";' \
    >> "$RES/en.lproj/InfoPlist.strings"
echo 'NSMicrophoneUsageDescription = "Steam และบางเกมใช้สำหรับคุยเสียง ถ้าไม่อนุญาตก็ยังเล่นเกมได้ตามปกติ";' \
    > "$RES/th.lproj/InfoPlist.strings"
echo 'NSLocalNetworkUsageDescription = "Steam ใช้หาคอมเครื่องอื่นในบ้าน และเกมใช้เล่นผ่านวง LAN ถ้าไม่อนุญาตก็ยังเล่นออนไลน์ได้";' \
    >> "$RES/th.lproj/InfoPlist.strings"

find "$APP" -name .DS_Store -delete
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
