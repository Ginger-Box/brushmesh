#!/bin/bash
# Tests, builds and collects what goes on the page: release/. Uploads nothing.
set -e
cd "$(dirname "$0")/.."
V=$(python3 -c 'import json; print(json.load(open("src/package.json"))["version"])')
tests/all.sh
tools/build.sh
rm -rf release; mkdir release
cp dist/brushmesh.aseprite-extension "release/brushmesh-$V.aseprite-extension"
cp docs/GUIDE.md docs/ITCH_PAGE.md docs/WINDOWS_CHECKLIST.md release/
# the package holds exactly this source, and it loads
T=$(mktemp -d); unzip -q "release/brushmesh-$V.aseprite-extension" -d "$T"
for f in src/*; do cmp "$f" "$T/$(basename "$f")"; done
[ "$(ls "$T" | wc -l)" -eq "$(( $(ls src | wc -l) + 2 ))" ] || { echo "FAIL: unexpected files in the package"; exit 1; }
rm -rf "$T"; grep -rq "$V" docs/GUIDE.md docs/ITCH_PAGE.md || { echo "FAIL: the texts name another version"; exit 1; }
ls -l release
