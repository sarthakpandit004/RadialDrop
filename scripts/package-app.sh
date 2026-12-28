#!/bin/bash
# Builds RadialDrop.app and wraps it in a zip that GitHub Releases can host.
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
mkdir -p dist
ZIP="dist/RadialDrop-${VERSION}.zip"
rm -f "$ZIP"
ditto -c -k --keepParent build/RadialDrop.app "$ZIP"
echo "Packaged $ZIP"
