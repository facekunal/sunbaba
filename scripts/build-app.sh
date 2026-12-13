#!/usr/bin/env bash
# Builds Sunbaba.app into ./build from a fresh clone.
# Usage: scripts/build-app.sh [debug|release]   (default: release)
set -euo pipefail

CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

APP="$ROOT/build/Sunbaba.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Sunbaba" "$APP/Contents/MacOS/Sunbaba"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"

# Build number = commit count, set on the bundle's copy only. Falls back to 1
# without git history (e.g. a source zip). CFBundleShortVersionString is
# edited by hand in Resources/Info.plist.
BUILD_NUMBER="$(git rev-list --count HEAD 2>/dev/null || echo 1)"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"

# Ad-hoc signature so macOS can track permissions (microphone,
# accessibility) for the app bundle during development.
codesign --force --sign - "$APP"

echo "Built $APP"
echo "Run it with: open \"$APP\""
