#!/bin/bash
# Compiles the Swift package and wraps the binary in a .app bundle,
# which macOS needs for menu bar apps, permissions, and Info.plist settings.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release

APP=build/RadialDrop.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/RadialDrop "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
codesign --force --sign - "$APP"

echo "Built $APP"
