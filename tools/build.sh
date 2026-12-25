#!/bin/sh
# Builds dist/brushmesh.aseprite-extension. Installs nothing.
set -e
cd "$(dirname "$0")/.."
MODULES="$(cd src && ls x_*.lua)"
# build.txt length changes every build (the size is the reload signature)
N=$(( ($(cat src/build.txt 2>/dev/null | wc -c) % 40) + 1 ))
printf "build %s %*s\n" "$(date +%Y%m%d%H%M%S)" "$N" "" > src/build.txt
mkdir -p dist
T="$(pwd)/dist/brushmesh.aseprite-extension"
rm -f "$T"
(cd src && zip -q -X "$T" package.json plugin.lua mesh.lua render.lua panel.lua $MODULES build.txt)
zip -q -X "$T" LICENSE NOTICE.txt
echo "built $T, $(cat src/build.txt)"
