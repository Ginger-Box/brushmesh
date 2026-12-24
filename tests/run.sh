#!/bin/bash
# Headless test suite: tests/run.sh [test names...]   (tests the src/ next to it)
# A test passes when Aseprite prints no error and the script reaches its end.
# Tests run JOBS at a time (default 5), each with its own copy of the extension.
# Tests named perf_* only print timings and run alone. Pictures land in tests/out/.
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$(cd "$HERE/../src" && pwd)"
ASE="${ASEPRITE:-/Users/ginger/Library/Application Support/Steam/steamapps/common/Aseprite/Aseprite.app/Contents/MacOS/aseprite}"
OUT="$HERE/out"; mkdir -p "$OUT"

if [ "$1" = "--one" ]; then
  t="$2"
  EXT="$OUT/ext_$t"; rm -rf "$EXT"; mkdir -p "$EXT"; cp "$SRC"/*.lua "$SRC/package.json" "$EXT/"; echo A > "$EXT/build.txt"
  printf 'print(pcall(dofile, app.params.test))\nprint("@@END")\n' > "$OUT/_w_$t.lua"
  log="$("$ASE" -b --script-param out="$OUT" --script-param src="$SRC" --script-param dir="$EXT" ${PARAMS} --script-param test="$HERE/$t.lua" --script "$OUT/_w_$t.lua" 2>&1 | grep -v "pixellab\|crash_report")"
  rm -rf "$OUT/_w_$t.lua" "$EXT"
  if echo "$log" | grep -q '^true' && ! echo "$log" | grep -q '^ *\(ERR\|FAIL\)'; then
    res="PASS $t"; case $t in perf_*) res="$res
$(echo "$log" | grep -v '^ok\|^true\|@@')";; esac
    echo "$res"; exit 0
  fi
  # one write, so parallel results do not mix
  echo "FAIL $t
$(echo "$log" | tail -${LINES_ON_FAIL:-6} | sed 's/^/     /')"; exit 1
fi

if [ $# -eq 0 ]; then set -- $(cd "$HERE" && ls *.lua | grep -v '^perf_\|^lib' | sed 's/\.lua$//'); fi
bad=0; par=(); alone=()
for t in "$@"; do case $t in perf_*) alone+=("$t");; *) par+=("$t");; esac; done
if [ ${#par[@]} -gt 0 ]; then printf '%s\n' "${par[@]}" | xargs -n1 -P "${JOBS:-5}" "$HERE/run.sh" --one || bad=1; fi
for t in "${alone[@]}"; do "$HERE/run.sh" --one "$t" || bad=1; done
exit $bad
