#!/bin/bash
# Assembles and signs build/MacExplorer.app from a release build.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/MacExplorer.app

swift build -c release --product Explorer
BIN=$(swift build -c release --show-bin-path)

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp "$BIN/Explorer" "$APP/Contents/MacOS/Explorer"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc unless opted in, e.g. EXPLORER_SIGN_IDENTITY="Explorer Local Dev" (see setup-signing.sh).
SIGN_IDENTITY="${EXPLORER_SIGN_IDENTITY:--}"
codesign --force --sign "$SIGN_IDENTITY" "$APP"
