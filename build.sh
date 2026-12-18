#!/bin/bash
# Builds Cursed.app into build/.
#
# usage: ./build.sh [--install]   --install also puts it in /Applications
#                                 and starts it
#
# Needs Xcode's command line tools. Apple Silicon, macOS 15 or later; signed
# for this Mac only (ad hoc), not by a developer ID.
set -e
cd "$(dirname "$0")"
app=build/Cursed.app
rm -rf "$app" build/AppIcon.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

swiftc -O -swift-version 5 -target arm64-apple-macos15.0 -parse-as-library \
  -o "$app/Contents/MacOS/Cursed" Sources/*.swift Sources/LeopardUI/*.swift
cp Info.plist "$app/Contents/Info.plist"
cp Resources/*.ttf LICENSE "$app/Contents/Resources/"

swiftc -O -o build/make-icon make-icon.swift
build/make-icon build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$app"
echo "built $app"

if [ "$1" = "--install" ]; then
  osascript -e 'tell application id "com.leopard.cursed" to quit' >/dev/null 2>&1 || true
  sleep 1
  rm -rf /Applications/Cursed.app
  ditto "$app" /Applications/Cursed.app
  open /Applications/Cursed.app
  echo "installed /Applications/Cursed.app"
fi
