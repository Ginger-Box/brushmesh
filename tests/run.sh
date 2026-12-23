#!/bin/bash
# Headless test suite: tests/run.sh [test names...]   (tests the src/ next to it)
# A test passes when Aseprite prints no error and the script reaches its end.
# Tests named perf_* only print timings. Pictures land in tests/out/.
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$(cd "$HERE/../src" && pwd)"
ASE="${ASEPRITE:-/Users/ginger/Library/Application Support/Steam/steamapps/common/Aseprite/Aseprite.app/Contents/MacOS/aseprite}"
OUT="$HERE/out"; mkdir -p "$OUT"
EXT="$OUT/ext"; rm -rf "$EXT"; mkdir -p "$EXT"; cp "$SRC"/*.lua "$SRC/package.json" "$EXT/"; echo A > "$EXT/build.txt"
if [ $# -eq 0 ]; then set -- $(cd "$HERE" && ls *.lua | grep -v '^perf_\|^lib' | sed 's/\.lua$//'); fi
bad=0
for t in "$@"; do
  printf 'print(pcall(dofile, app.params.test))\nprint("@@END")\n' > "$OUT/_w_$t.lua"
  log="$("$ASE" -b --script-param out="$OUT" --script-param src="$SRC" --script-param dir="$EXT" ${PARAMS} --script-param test="$HERE/$t.lua" --script "$OUT/_w_$t.lua" 2>&1 | grep -v "pixellab\|crash_report")"
  rm -f "$OUT/_w_$t.lua"
  if echo "$log" | grep -q '^true' && ! echo "$log" | grep -q '^ *\(ERR\|FAIL\)'; then
    echo "PASS $t"; case $t in perf_*) echo "$log" | grep -v '^ok\|^true\|@@';; esac
  else bad=1; echo "FAIL $t"; echo "$log" | tail -${LINES_ON_FAIL:-6} | sed 's/^/     /'; fi
done
exit $bad
