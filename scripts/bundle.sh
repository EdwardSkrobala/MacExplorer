#!/bin/bash
# Assembles and signs build/Explorer.app from a release build.
set -euo pipefail
cd "$(dirname "$0")/.."

IDENTITY="Explorer Local Dev"
APP=build/Explorer.app

swift build -c release --product Explorer
BIN=$(swift build -c release --show-bin-path)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "$BIN/Explorer" "$APP/Contents/MacOS/Explorer"

# Ad-hoc by default. The identity from setup-signing.sh is optional, and codesign may be
# unable to use its key, so that falls back too.
if security find-identity -p codesigning | grep -qF "\"$IDENTITY\"" \
	&& codesign --force --sign "$IDENTITY" "$APP" 2>/dev/null; then
	echo "Signed with \"$IDENTITY\""
else
	codesign --force --sign - "$APP"
	echo "note: signed ad-hoc (\"$IDENTITY\" not available)"
fi
