#!/bin/sh
# Builds the extension (tools/build.sh) and updates the installed copy in
# Aseprite's extensions folder. A running Aseprite picks the new code up by
# itself (build.txt changes; see plugin.lua) - no reinstall, no restart.
set -e
cd "$(dirname "$0")/.."
tools/build.sh
EXT="$HOME/Library/Application Support/Aseprite/extensions"
DEST="$EXT/brushmesh"
# before the release it was called pixel3d: the folder moves, its settings too.
# Not while Aseprite runs, which has that folder in use
if [ -d "$EXT/pixel3d" ] && [ ! -d "$DEST" ]; then
  if pgrep -xq aseprite; then
    echo "NOT installed: close Aseprite first (the folder pixel3d becomes brushmesh)"; exit 1
  fi
  mv "$EXT/pixel3d" "$DEST"
fi
if [ -d "$DEST" ]; then
  # code first, build stamp last, so a reload never sees half-copied files
  rm -f "$DEST"/x_*.lua
  for f in src/x_*.lua src/package.json LICENSE NOTICE.txt src/mesh.lua src/render.lua src/panel.lua src/plugin.lua; do cp "$f" "$DEST/"; done
  cp src/build.txt "$DEST/build.txt"
  echo "installed build $(cat src/build.txt) into $DEST"
else
  echo "Brushmesh is not installed yet: add dist/brushmesh.aseprite-extension once via Preferences > Extensions"
fi
