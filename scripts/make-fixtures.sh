#!/bin/bash
# Rebuilds build/fixtures/ for the UI checks: same names, contents and dates every time.
set -euo pipefail
cd "$(dirname "$0")/.."

DIR=build/fixtures
STAMP=202601150900.00

# A mode-000 folder cannot be emptied, so unlock it before deleting.
if [ -d "$DIR/Locked" ]; then chmod 755 "$DIR/Locked"; fi
rm -rf "$DIR"

mkdir -p "$DIR/Alpha/Nested" "$DIR/Beta" "$DIR/Pkg.app/Contents" "$DIR/Locked"
echo "deep" > "$DIR/Alpha/Nested/deep.txt"
echo "two" > "$DIR/file2.txt"
echo "ten ten ten" > "$DIR/file10.txt"
echo "hidden" > "$DIR/.hidden"
echo "smile" > "$DIR/🙂 emoji.txt"
cat > "$DIR/Pkg.app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict><key>CFBundlePackageType</key><string>APPL</string></dict></plist>
PLIST
ln -s Alpha "$DIR/link-to-Alpha"
ln -s missing-target "$DIR/broken-link"

# Deepest first, so creating entries does not bump an already stamped folder.
find "$DIR" -depth -exec touch -h -t "$STAMP" {} +
chmod 000 "$DIR/Locked"
