#!/bin/bash
# Builds Cursed.app into build/.
#
# usage: ./build.sh [--install]   --install also puts it in /Applications
#                                 and starts it
#
# Needs Xcode's command line tools. Runs on Apple Silicon and Intel, macOS 12
# or later; signed for this Mac only (ad hoc), not by a developer ID.
set -e
cd "$(dirname "$0")"
app=build/Cursed.app
rm -rf "$app" build/AppIcon.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target $arch-apple-macos12.0 -parse-as-library \
    -o "build/Cursed-$arch" Sources/*.swift Sources/LeopardUI/*.swift &
done
wait
lipo -create build/Cursed-arm64 build/Cursed-x86_64 -output "$app/Contents/MacOS/Cursed"
rm build/Cursed-arm64 build/Cursed-x86_64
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
  # A clean environment, so nothing from this terminal reaches Cursor or the engine.
  env -i HOME="$HOME" USER="$USER" PATH=/usr/bin:/bin:/usr/sbin:/sbin open /Applications/Cursed.app
  echo "installed /Applications/Cursed.app"
fi
