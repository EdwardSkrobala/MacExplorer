#!/bin/bash
# Measures build/Explorer.app against the performance budgets and prints a table.
# Needs an unlocked GUI session. Exit code 1 if any budget fails, 2 if it cannot measure.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/Explorer.app
RUNS=5
OUT=build/bench
SMALL="$PWD/build/fixtures"
BIG="$PWD/$OUT/big"

./scripts/make-bigdir.sh

die() { echo "bench: $*" >&2; exit 2; }

if ioreg -n Root -d1 -a | grep -q CGSSessionScreenIsLocked; then die "the screen is locked"; fi

PID=
quit() {
    [ -n "$PID" ] || return 0
    kill "$PID" 2>/dev/null || true
    while kill -0 "$PID" 2>/dev/null; do sleep 0.05; done
    PID=
}
trap quit EXIT

# value <log> <name>: the number or word after "BENCH <name>=".
value() { sed -n "s/^BENCH $2=//p" "$1" | head -n 1; }

# launch <folder> <log>: starts the app and waits for its metadata pass.
launch() {
    rm -f "$2"
    open -n --env EXPLORER_BENCH=1 --env EXPLORER_UI_TEST=1 --stderr "$PWD/$2" "$APP" --args --open "$1"
    for _ in $(seq 200); do
        if [ -f "$2" ]; then
            PID=$(value "$2" pid)
            [ -z "$(value "$2" error)" ] || die "$(value "$2" error) (see $2)"
            [ -z "$(value "$2" metadata_ms)" ] || return 0
        fi
        sleep 0.05
    done
    die "no timings within 10 s; did the window show? (see $2)"
}

median() { printf '%s\n' "$@" | sort -n | awk '{ v[NR] = $1 } END { print v[int((NR + 1) / 2)] }'; }

launches=()
for run in $(seq "$RUNS"); do
    launch "$SMALL" "$OUT/launch-$run.log"
    launches+=("$(value "$OUT/launch-$run.log" launch_ms)")
    quit
done

paints=()
metadata=()
for run in $(seq "$RUNS"); do
    launch "$BIG" "$OUT/big-$run.log"
    paints+=("$(value "$OUT/big-$run.log" firstpaint_ms)")
    metadata+=("$(value "$OUT/big-$run.log" metadata_ms)")
    # The last one stays up, to have its memory measured.
    if [ "$run" -lt "$RUNS" ]; then quit; fi
done

sleep 3
memory=$(footprint "$PID" | awk '/Footprint:/ {
    for (i = 1; i < NF; i++) if ($i == "Footprint:") {
        v = $(i + 1); unit = $(i + 2)
        if (unit == "KB") v /= 1024
        if (unit == "GB") v *= 1024
        printf "%.1f", v; exit
    } }')
[ -n "$memory" ] || die "could not read the footprint of process $PID"
quit

bundle=$(du -sk "$APP" | awk '{ printf "%.2f", $1 / 1024 }')

status=0
# row <metric> <value> <budget>
row() {
    local verdict=PASS
    if ! awk -v v="$2" -v b="$3" 'BEGIN { exit !(v < b) }'; then verdict=FAIL; status=1; fi
    printf '%-15s | %8s | %6s | %s\n' "$1" "$2" "<$3" "$verdict"
}

printf '%-15s | %8s | %6s | %s\n' metric value budget PASS/FAIL
row launch_ms "$(median "${launches[@]}")" 300
row firstpaint_ms "$(median "${paints[@]}")" 150
row metadata_ms "$(median "${metadata[@]}")" 500
row idle_memory_mb "$memory" 60
row bundle_mb "$bundle" 10

echo "launches: ${launches[*]}"
echo "firstpaint: ${paints[*]}"
echo "metadata: ${metadata[*]}"
exit "$status"
