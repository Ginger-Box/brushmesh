#!/bin/bash
# Headless test suite: tests/run.sh [test names...]   (tests the src/ next to it)
# A test passes when Aseprite prints no error and the script reaches its end.
# Tests run JOBS at a time (default 6), each with its own copy of the extension.
# KEYS=win tests/run.sh ...  runs them with the keys of Windows and Linux: on a
# copy of src/ where X.MAC is false. tests/all.sh runs both.
# Tests named perf_* only print timings and run alone. Pictures land in tests/out/.
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="$(cd "$HERE/../src" && pwd)"
ASE="${ASEPRITE:-/Users/ginger/Library/Application Support/Steam/steamapps/common/Aseprite/Aseprite.app/Contents/MacOS/aseprite}"
OUT="$HERE/out"; mkdir -p "$OUT"
if [ "$KEYS" = "win" ]; then
  if [ "$1" != "--one" ]; then   # once per run, not once per test
    rm -rf "$HERE/out/win"; mkdir -p "$HERE/out/win/src" "$HERE/out/win/out"; cp "$SRC"/* "$HERE/out/win/src/"
    for f in tests dist tools testfiles; do ln -s "$HERE/../$f" "$HERE/out/win/$f"; done
    sed -i.bak 's/X\.MAC = ok and mac or false/X.MAC = false/' "$HERE/out/win/src/panel.lua"
    if cmp -s "$HERE/out/win/src/panel.lua" "$SRC/panel.lua"; then echo "FAIL KEYS=win: the X.MAC line in panel.lua was not found"; exit 1; fi
    rm -f "$HERE/out/win/src/"*.bak
  fi
  SRC="$HERE/out/win/src"; OUT="$HERE/out/win/out"
fi

if [ "$1" = "--one" ]; then
  t="$2"
  EXT="$OUT/ext_$t"; rm -rf "$EXT"; mkdir -p "$EXT"; cp "$SRC"/*.lua "$SRC/package.json" "$EXT/"; echo A > "$EXT/build.txt"
  W="$OUT/_w_$t.$$.lua"; L="$OUT/_l_$t.$$.txt"
  printf 'print(pcall(dofile, app.params.test))\nprint("@@END")\n' > "$W"
  "$ASE" -b --script-param out="$OUT" --script-param src="$SRC" --script-param dir="$EXT" ${PARAMS} --script-param test="$HERE/$t.lua" --script "$W" > "$L" 2>&1 &
  pid=$!
  # Aseprite sometimes hangs on its way out, after the script is through: wait
  # for @@END, not for the program (and never longer than LIMIT seconds)
  for _ in $(seq $((${LIMIT:-90} * 10))); do
    if grep -q "@@END" "$L" || ! kill -0 $pid 2>/dev/null; then break; fi
    sleep 0.1
  done
  grep -q "@@END" "$L" || echo "FAIL no end: it hung or crashed" >> "$L"
  sleep 0.2; kill $pid 2>/dev/null; wait $pid 2>/dev/null
  log="$(grep -v "pixellab\|crash_report" "$L")"
  rm -rf "$L" "$W" "$EXT"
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
if [ ${#par[@]} -gt 0 ]; then printf '%s\n' "${par[@]}" | xargs -n1 -P "${JOBS:-6}" "$HERE/run.sh" --one || bad=1; fi
for t in "${alone[@]}"; do "$HERE/run.sh" --one "$t" || bad=1; done
exit $bad
