#!/bin/sh
# Rebuilds the patched Wine tree for the tuned engine. See docs/building-the-engine.md.
#
# Expects, under the work folder (default: research/recall-build):
#   crossover-src/sources/wine   CrossOver's Wine source with the ten patches applied
#   build-cx/                    a configured build tree for it, with env.sh
#   soju/soju-<commit>/          Soju's source (for the inotify header)
#
# File-change notifications: the first build of this tree linked libinotify but
# had no header for it, so server/change.c was compiled without it. This script
# compiles that one file with the header from Soju's third_party folder, as
# Recall's own build does, and then runs the normal build.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=$(cd "${BRIDGE_ENGINE_WORK:-$HERE/../../research/recall-build}" && pwd)
SOJU="$WORK/soju/soju-3a350b32bf906dd2a509b18c642a5a2676de022a"
cd "$WORK/build-cx"
. ./env.sh
BASE_CFLAGS="-g -O2 -DIS_WOW64_BUILD -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0"
date '+start %H:%M:%S'
make server/change.o CFLAGS="$BASE_CFLAGS -I$SOJU/third_party/libinotify-kqueue -DHAVE_SYS_INOTIFY_H=1"
make -j6
date '+done %H:%M:%S'
