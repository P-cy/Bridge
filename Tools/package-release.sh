#!/bin/sh
# Packages Bridge into clean, shareable macOS release artifacts:
#   - dist/Bridge-macOS.zip (Bridge.app + CLI + install.sh + docs + licenses)
#   - dist/Bridge-macOS.dmg (drag-and-drop Bridge.app + Applications symlink)
# Contains ONLY Bridge binaries and docs (no bottles, no Steam logins/saves,
# no Apple D3DMetal binaries).
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
DIST="$REPO/dist"
STAGE="$DIST/Bridge-macOS"
ZIP="$DIST/Bridge-macOS.zip"

rm -rf "$STAGE" "$ZIP" "$DIST/Bridge-macOS.dmg"
mkdir -p "$STAGE"

# 1. Bridge.app
"$HERE/make-app.sh" "$STAGE/Bridge.app"

# 2. User-facing docs and license files
cp "$REPO/README.md" "$STAGE/README.md"
cp "$REPO/LICENSE" "$STAGE/LICENSE"
cp "$REPO/THIRD_PARTY_LICENSES.md" "$STAGE/THIRD_PARTY_LICENSES.md"
cp "$REPO/CHANGELOG.md" "$STAGE/CHANGELOG.md"
find "$STAGE" -name ".DS_Store" -delete

# 3. Local installer script for zip users (installs app + symlinks CLI to app bundle)
cat > "$STAGE/install.sh" <<'INSTALL'
#!/bin/sh
# Bridge installer for Apple Silicon Macs (M1-M5)
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)

echo "=== Installing Bridge ==="

if [ "$(uname -m)" != "arm64" ]; then
    echo "Warning: Bridge is built for Apple Silicon (arm64) Macs."
fi

if ! /usr/bin/pgrep -q oahd && [ ! -f /Library/Apple/usr/share/rosetta/rosetta ]; then
    echo "Installing Rosetta 2 (required for Windows x86_64 games)..."
    /usr/sbin/softwareupdate --install-rosetta --agree-to-license || true
fi

xattr -dr com.apple.quarantine "$HERE/Bridge.app" 2>/dev/null || true

if [ -w /Applications ]; then
    APP_DST="/Applications/Bridge.app"
else
    mkdir -p "$HOME/Applications"
    APP_DST="$HOME/Applications/Bridge.app"
fi

# The old app goes only once the new one is ready.
rm -rf "$APP_DST.new"
cp -R "$HERE/Bridge.app" "$APP_DST.new"
rm -rf "$APP_DST"
mv "$APP_DST.new" "$APP_DST"
xattr -dr com.apple.quarantine "$APP_DST" 2>/dev/null || true
echo "Installed Bridge.app -> $APP_DST"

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
            echo ""
            echo "Tip: Add ~/.local/bin to your shell PATH:"
            echo '  export PATH="$HOME/.local/bin:$PATH"'
            ;;
    esac
fi

echo ""
echo "Opening Bridge..."
open -a "$APP_DST" || true
echo "Done! Click 'Set Up Steam' inside Bridge to finish setup."
INSTALL
chmod 755 "$STAGE/install.sh"

# 4. Concise Quick Start guide
cat > "$STAGE/QUICKSTART.md" <<'DOC'
# Bridge Quick Start

Bridge is a native macOS launcher for running Windows games on Apple Silicon Macs (M1-M5).

## 1. Install

Extract `Bridge-macOS.zip`, open Terminal in the extracted folder, and run:

```sh
sh install.sh
```

This checks Rosetta 2, clears macOS download quarantine, installs **Bridge.app** to `/Applications/Bridge.app` (or `~/Applications/Bridge.app`), symlinks the `bridge` CLI, and opens Bridge.

If you prefer dragging `Bridge.app` into `/Applications`, macOS blocks the first start because Bridge is not notarized by Apple. Open it once, click **Done**, then go to **System Settings > Privacy & Security** and click **Open Anyway**.

## 2. First-Run Setup

1. Open **Bridge.app** and click **Set Up Steam** (or run `bridge setup` in Terminal).
2. Bridge downloads about 350 MB (Wine 11, the graphics layer and Steam) and sets everything up. This takes a few minutes.
3. Click **Open Steam**, sign in, and download a Windows game from your library.
4. Click **Close Steam** inside Bridge (or exit Steam), select your game, and click **Play**.
DOC

# 5. Privacy & hygiene check before zipping (path-anchored so CI user "runner" does not collide with code)
ME=$(id -un)
if grep -rnI -E "/Users/$ME|users\\\\$ME|users/$ME" "$STAGE" >/dev/null 2>&1; then
    echo "ERROR: Local user path found in staged text files!" >&2
    grep -rnI -E "/Users/$ME|users\\\\$ME|users/$ME" "$STAGE" | head -10 >&2
    exit 1
fi

# 6. Zip cleanly and verify integrity
(cd "$DIST" && /usr/bin/zip -r -y -q "$ZIP" "Bridge-macOS")
/usr/bin/unzip -t -q "$ZIP"

# 7. Also build the drag-and-drop DMG
"$HERE/make-dmg.sh" "$STAGE/Bridge.app" "$DIST/Bridge-macOS.dmg"

ls -lh "$ZIP" "$DIST/Bridge-macOS.dmg"
echo "Created clean release artifacts in $DIST"
