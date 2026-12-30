#!/bin/bash
# Fills build/bench/big/ with 10 000 small files for `make bench`. Keeps a complete one.
set -euo pipefail
cd "$(dirname "$0")/.."

DIR=build/bench/big
COUNT=10000

if [ -d "$DIR" ] && [ "$(find "$DIR" -type f | wc -l)" -eq "$COUNT" ]; then exit 0; fi

rm -rf "$DIR"
mkdir -p "$DIR"
extensions=(txt md jpg png pdf swift json csv zip mov)
for ((i = 0; i < COUNT; i++)); do
    echo "$i" > "$DIR/file$i.${extensions[i % ${#extensions[@]}]}"
done
