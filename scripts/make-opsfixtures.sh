#!/bin/bash
# Rebuilds build/opsfixtures/ for the UI checks that change files. The "mxops-" names tell what
# those checks may have left in the Trash.
set -euo pipefail
cd "$(dirname "$0")/.."

DIR=build/opsfixtures

rm -rf "$DIR"
mkdir -p "$DIR/mxops-folder"
echo "inside" > "$DIR/mxops-folder/inside.txt"
echo "alpha" > "$DIR/mxops-alpha.txt"
echo "beta" > "$DIR/mxops-beta.txt"
echo "gamma" > "$DIR/mxops-gamma.txt"
