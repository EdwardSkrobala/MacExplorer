#!/bin/bash
# Runs UITests/scenarios/*.json (or SCENARIO=name) against build/Explorer.app.
# Exit code: number of failed scenarios; 2 without running any if Accessibility is not granted.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build --product axdrive
AXDRIVE="$(swift build --show-bin-path)/axdrive"
"$AXDRIVE" check-permissions || exit 2

if [ -n "${SCENARIO:-}" ]; then
    scenarios=("UITests/scenarios/${SCENARIO%.json}.json")
else
    scenarios=(UITests/scenarios/*.json)
fi

failures=0
for scenario in "${scenarios[@]}"; do
    "$AXDRIVE" run "$scenario" --app build/Explorer.app --fixtures build/fixtures || failures=$((failures + 1))
done
exit "$failures"
