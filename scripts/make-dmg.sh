#!/bin/sh
# Builds build/Chordy-G3n.dmg from the shareable app (no organ recordings).
set -e
cd "$(dirname "$0")/.."
./scripts/build-app.sh --share
APP="build/share/Chordy G3n.app"
[ ! -e "$APP/Contents/Resources/Organ" ] || { echo "Organ recordings must not be shared"; exit 1; }
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Chordy G3n.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -ov -volname "Chordy G3n" -srcfolder "$STAGE" -format UDZO build/Chordy-G3n.dmg
echo "Built build/Chordy-G3n.dmg"
