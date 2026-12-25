#!/bin/bash
# The whole suite twice: with the keys of macOS and with those of Windows/Linux.
# Prints what failed and a count; full logs in tests/out/all_mac.log, all_win.log
cd "$(dirname "$0")"; mkdir -p out
JOBS=${JOBS:-5} ./run.sh > out/all_mac.log & a=$!
JOBS=${JOBS:-5} KEYS=win ./run.sh > out/all_win.log & b=$!
bad=0; wait $a || bad=1; wait $b || bad=1
for k in mac win; do grep -v "^PASS" out/all_$k.log; echo "$k keys: $(grep -c "^PASS" out/all_$k.log) passed, $(grep -c "^FAIL" out/all_$k.log) failed"; done
exit $bad
