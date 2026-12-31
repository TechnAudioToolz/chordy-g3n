#!/bin/sh
# Builds build/Chordy G3n.app
# With --share, builds build/share/Chordy G3n.app without the organ, whose
# recordings are licensed for personal use only. That one also runs on Intel Macs.
set -e
cd "$(dirname "$0")/.."
if [ "$1" = "--share" ]; then
  APP="build/share/Chordy G3n.app"
  set -- "$1" --arch arm64 --arch x86_64
else
  APP="build/Chordy G3n.app"
  set -- normal
fi
KIND=$1; shift
swift build -c release --product ChordyG3n --scratch-path ".build/$KIND" "$@"
BIN=$(swift build -c release --product ChordyG3n --scratch-path ".build/$KIND" "$@" --show-bin-path)
rm -rf "$APP" build/icon.iconset
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/ChordyG3n" "$APP/Contents/MacOS/ChordyG3n"
strip -S "$APP/Contents/MacOS/ChordyG3n" # drops build paths, which name the user
cp -R Resources/Piano "$APP/Contents/Resources/Piano"
if [ "$KIND" != "--share" ] && [ -d Resources/Organ ]; then cp -R Resources/Organ "$APP/Contents/Resources/Organ"; fi
swift scripts/icon.swift build/icon.iconset
iconutil -c icns build/icon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf build/icon.iconset
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Chordy G3n</string>
<key>CFBundleExecutable</key><string>ChordyG3n</string>
<key>CFBundleIdentifier</key><string>local.chordyg3n</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.1</string>
<key>CFBundleVersion</key><string>2</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.music</string>
<key>NSHighResolutionCapable</key><true/>
<key>UTExportedTypeDeclarations</key><array><dict>
<key>UTTypeIdentifier</key><string>local.chordyg3n.chord-clip</string>
<key>UTTypeDescription</key><string>Chordy G3n chord</string>
<key>UTTypeConformsTo</key><array><string>public.data</string></array>
</dict><dict>
<key>UTTypeIdentifier</key><string>local.chordyg3n.song</string>
<key>UTTypeDescription</key><string>Chordy G3n song</string>
<key>UTTypeConformsTo</key><array><string>public.json</string></array>
<key>UTTypeTagSpecification</key><dict><key>public.filename-extension</key><array><string>chordy</string></array></dict>
</dict></array>
<key>CFBundleDocumentTypes</key><array><dict>
<key>CFBundleTypeName</key><string>Chordy G3n song</string>
<key>CFBundleTypeRole</key><string>Editor</string>
<key>LSHandlerRank</key><string>Owner</string>
<key>LSItemContentTypes</key><array><string>local.chordyg3n.song</string></array>
</dict></array>
<key>NSMicrophoneUsageDescription</key><string>The tuner listens to your guitar to measure its pitch. Sound is never recorded or sent anywhere.</string>
</dict></plist>
P
codesign --force --sign - "$APP"
echo "Built $APP"
