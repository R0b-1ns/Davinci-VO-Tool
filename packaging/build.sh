#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
APP=dist/VO.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/VO "$APP/Contents/MacOS/VO"
cp packaging/Info.plist "$APP/Contents/Info.plist"
if [ -f bridge/resolve_bridge.py ]; then cp bridge/resolve_bridge.py "$APP/Contents/Resources/"; fi
IDENTITY=$(security find-identity -v -p codesigning | awk '/[0-9]+\)/ {print $2; exit}')
[ -n "$IDENTITY" ] || { echo "Aucune identité de signature trouvée." >&2; exit 1; }
codesign --force --options runtime --entitlements packaging/VO.entitlements --sign "$IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "OK : $APP"
