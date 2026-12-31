#!/bin/bash
# Runs UITests/scenarios/*.json (or SCENARIO=name) against build/MacExplorer.app.
# Exit code: number of failed scenarios (at most 63), or 64 if none could run
# (axdrive does not build, or Accessibility is not granted).
# `make` itself exits 2 on any of these and shows this code as "Error N".
set -euo pipefail
cd "$(dirname "$0")/.."

CANNOT_RUN=64
swift build --product axdrive || exit "$CANNOT_RUN"
BIN=$(swift build --show-bin-path) || exit "$CANNOT_RUN"
AXDRIVE="$BIN/axdrive"
"$AXDRIVE" check-permissions || exit "$CANNOT_RUN"

if [ -n "${SCENARIO:-}" ]; then
    scenarios=("UITests/scenarios/${SCENARIO%.json}.json")
else
    scenarios=(UITests/scenarios/*.json)
fi

# Should a volume scenario be interrupted, its disk image still goes.
trap './scripts/ui-volume.sh destroy || true' EXIT

failures=0
for scenario in "${scenarios[@]}"; do
    # The 5x, 6x, 7x and 9x scenarios change files, each in a fresh copy of its own fixtures.
    case "$(basename "$scenario")" in
    [5679]*) ./scripts/make-opsfixtures.sh ;;
    esac
    "$AXDRIVE" run "$scenario" --app build/MacExplorer.app --fixtures build/fixtures || failures=$((failures + 1))
done
exit $((failures < CANNOT_RUN ? failures : CANNOT_RUN - 1))
