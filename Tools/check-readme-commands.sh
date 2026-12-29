#!/bin/sh
# Runs every `bridge` command shown in the READMEs against an empty data folder.
# They must all get as far as "no such bottle": a usage error means the README
# or the argument parsing is wrong.
set -eu

REPO=$(cd "$(dirname "$0")/.." && pwd)
BRIDGE="${1:-$REPO/.build/debug/bridge}"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/bridge-readme.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
export BRIDGE_BOTTLES="$TMP/Bottles" BRIDGE_ENGINES="$TMP/Engines"

# `setup` would start downloading; `custom play` looks in the real library.
grep -hE '^bridge ' "$REPO/README.md" "$REPO/docs/README.th.md" "$REPO/docs/architecture.md" "$REPO/docs/mkss.md" \
    | sed 's/ *#.*//' | grep -vE '^bridge (setup|custom play)|<' | sort -u > "$TMP/commands"
failed=0
while IFS= read -r line; do
    out=$(eval "\"$BRIDGE\" ${line#bridge }" 2>&1 </dev/null || true)
    case "$out" in
        *"Unknown option"*|*"Unexpected argument"*|*"Missing expected"*|*"The value "*"is invalid"*)
            echo "BROKEN: $line"; echo "$out" | head -2; failed=1 ;;
    esac
done < "$TMP/commands"
echo "Checked $(wc -l < "$TMP/commands" | tr -d ' ') commands."
exit $failed
