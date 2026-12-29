#!/bin/sh
# One-line Bridge installer for Apple Silicon Macs (M1-M5).
# Usage: curl -fsSL https://raw.githubusercontent.com/P-cy/Bridge/main/install.sh | sh
set -eu

REPO="P-cy/Bridge"
VERSION="${BRIDGE_VERSION:-latest}"

echo "=== Installing Bridge for macOS ==="

if [ "$(uname -s)" != "Darwin" ]; then
    echo "Error: Bridge only runs on macOS." >&2
    exit 1
fi

if [ "$(uname -m)" != "arm64" ]; then
    echo "Warning: Bridge is built for Apple Silicon (M1-M5) Macs."
fi

if ! /usr/bin/pgrep -q oahd && [ ! -f /Library/Apple/usr/share/rosetta/rosetta ]; then
    echo "Installing Rosetta 2 (required for Windows x86_64 games)..."
    /usr/sbin/softwareupdate --install-rosetta --agree-to-license || true
fi

TMP=$(mktemp -d "${TMPDIR:-/tmp}/bridge-install.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

if [ "$VERSION" = "latest" ]; then
    ZIP_URL="https://github.com/${REPO}/releases/latest/download/Bridge-macOS.zip"
else
    ZIP_URL="https://github.com/${REPO}/releases/download/${VERSION}/Bridge-macOS.zip"
fi

echo "Downloading Bridge (${VERSION})..."
if ! curl -fSL --progress-bar --retry 3 --retry-all-errors -o "$TMP/Bridge-macOS.zip" "$ZIP_URL"; then
    echo "Error: The download failed. Check your internet connection and try again." >&2
    exit 1
fi

echo "Checking the download..."
curl -fsSL -o "$TMP/SHA256SUMS.txt" "${ZIP_URL%/*}/SHA256SUMS.txt"
WANT=$(awk '$2 == "Bridge-macOS.zip" { print $1 }' "$TMP/SHA256SUMS.txt")
GOT=$(/usr/bin/shasum -a 256 "$TMP/Bridge-macOS.zip" | awk '{ print $1 }')
if [ -z "$WANT" ] || [ "$WANT" != "$GOT" ]; then
    echo "Error: The download is damaged or incomplete. Please try again." >&2
    exit 1
fi

/usr/bin/ditto -xk "$TMP/Bridge-macOS.zip" "$TMP/extracted"

APP_SRC="$TMP/extracted/Bridge-macOS/Bridge.app"
if [ ! -d "$APP_SRC" ]; then
    echo "Error: Downloaded archive did not contain Bridge.app." >&2
    exit 1
fi

xattr -dr com.apple.quarantine "$APP_SRC" 2>/dev/null || true

# Prefer /Applications; fall back to ~/Applications when /Applications is not writable.
# A copy already in ~/Applications is updated in place, so there is only ever one.
if [ -d "$HOME/Applications/Bridge.app" ] && [ ! -d /Applications/Bridge.app ]; then
    APP_DST="$HOME/Applications/Bridge.app"
elif [ -w /Applications ]; then
    APP_DST="/Applications/Bridge.app"
else
    mkdir -p "$HOME/Applications"
    APP_DST="$HOME/Applications/Bridge.app"
fi

# The old app goes only once the new one is ready.
rm -rf "$APP_DST.new"
cp -R "$APP_SRC" "$APP_DST.new"
rm -rf "$APP_DST"
mv "$APP_DST.new" "$APP_DST"
xattr -dr com.apple.quarantine "$APP_DST" 2>/dev/null || true
echo "Installed Bridge.app -> $APP_DST"

# Symlink CLI helper inside Bridge.app (no sudo required).
if [ -w /usr/local/bin ]; then
    ln -sf "$APP_DST/Contents/MacOS/bridge" /usr/local/bin/bridge
    echo "Installed CLI -> /usr/local/bin/bridge"
elif [ -w /opt/homebrew/bin ]; then
    ln -sf "$APP_DST/Contents/MacOS/bridge" /opt/homebrew/bin/bridge
    echo "Installed CLI -> /opt/homebrew/bin/bridge"
else
    mkdir -p "$HOME/.local/bin"
    ln -sf "$APP_DST/Contents/MacOS/bridge" "$HOME/.local/bin/bridge"
    echo "Installed CLI -> $HOME/.local/bin/bridge"
    case ":${PATH:-}:" in
        *":$HOME/.local/bin:"*) ;;
        *)
            echo "To use the 'bridge' command, add this line to ~/.zshrc:"
            echo '  export PATH="$HOME/.local/bin:$PATH"'
            ;;
    esac
fi

echo ""
echo "Opening Bridge..."
open -a "$APP_DST" || true
echo "Done! Click 'Set Up Steam' inside Bridge to finish setup."
