#!/bin/sh
# Builds Bridge from source and installs it to /Applications, or to
# ~/Applications if that is not writable. Usage: install-desktop-app.sh [dest.app]
set -eu

HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/.." && pwd)
if [ -n "${1:-}" ]; then
    DEST="$1"
elif [ -d "$HOME/Applications/Bridge.app" ] && [ ! -d /Applications/Bridge.app ]; then
    # Update the copy that is already there instead of making a second one.
    DEST="$HOME/Applications/Bridge.app"
elif [ -w /Applications ]; then
    DEST="/Applications/Bridge.app"
else
    mkdir -p "$HOME/Applications"
    DEST="$HOME/Applications/Bridge.app"
fi

"$HERE/make-app.sh" "$REPO/.build/Bridge.app"
# The old app goes only once the new one is ready.
rm -rf "$DEST.new"
cp -R "$REPO/.build/Bridge.app" "$DEST.new"
rm -rf "$DEST"
mv "$DEST.new" "$DEST"
echo "Installed Bridge.app -> $DEST"
