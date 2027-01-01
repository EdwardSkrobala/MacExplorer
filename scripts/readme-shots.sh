#!/bin/bash
# Takes the README screenshots (UITests/readme/*.json) into docs/images/. Needs what `make ui-check`
# needs; leave the mouse and keyboard alone while it runs, and look at every picture before
# committing it.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build --product axdrive
AXDRIVE="$(swift build --show-bin-path)/axdrive"
"$AXDRIVE" check-permissions

SHOTS=build/screens
rm -f "$SHOTS"/readme-*.png
for scenario in UITests/readme/*.json; do
    ./scripts/readme-demo.sh
    "$AXDRIVE" run "$scenario" --app build/MacExplorer.app --fixtures build/fixtures
done

for name in main-light main-dark dual-pane quick-look context-menu batch-rename; do
    sips -Z 1600 "$SHOTS/readme-$name.png" --out "docs/images/$name.png" >/dev/null
done
ls -l docs/images
