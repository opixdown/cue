#!/bin/bash
# Builds a universal Cue.app (Apple Silicon and Intel) and packs it into build/Cue.dmg.
# Usage: Tools/make-dmg.sh
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --triple arm64-apple-macosx14.0
swift build -c release --triple x86_64-apple-macosx14.0

APP=build/Cue.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create -output "$APP/Contents/MacOS/Cue" \
  .build/arm64-apple-macosx/release/Cue .build/x86_64-apple-macosx/release/Cue
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/remote.html "$APP/Contents/Resources/remote.html"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP" >/dev/null

# A window with the app and a shortcut to Applications to drag it onto.
STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f build/Cue.dmg
hdiutil create -quiet -volname Cue -srcfolder "$STAGE" -format UDZO -fs HFS+ build/Cue.dmg
rm -rf "$STAGE"
lipo -info "$APP/Contents/MacOS/Cue"
ls -lh build/Cue.dmg
