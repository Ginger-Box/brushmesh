#!/bin/sh
# Builds dist/pixel3d.aseprite-extension and updates the installed copy in
# Aseprite's extensions folder. A running Aseprite picks the new code up by
# itself (build.txt changes; see plugin.lua) - no reinstall, no restart.
set -e
cd "$(dirname "$0")/.."
FILES="package.json plugin.lua mesh.lua render.lua panel.lua build.txt"
date +%Y%m%d%H%M%S > src/build.txt
mkdir -p dist
rm -f dist/pixel3d.aseprite-extension
(cd src && zip -q -X ../dist/pixel3d.aseprite-extension $FILES)
DEST="$HOME/Library/Application Support/Aseprite/extensions/pixel3d"
if [ -d "$DEST" ]; then
  # code first, build stamp last, so a reload never sees half-copied files
  for f in package.json mesh.lua render.lua panel.lua plugin.lua; do cp "src/$f" "$DEST/$f"; done
  cp src/build.txt "$DEST/build.txt"
  echo "installed build $(cat src/build.txt) into $DEST"
else
  echo "Pixel 3D is not installed yet: add dist/pixel3d.aseprite-extension once via Preferences > Extensions"
fi
