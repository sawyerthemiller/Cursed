#!/bin/sh
# Builds the release APK and installs it on the connected phone. With more than
# one, pass the phone's adb address, or keep it in CURSED_PHONE.
phone="${1:-$CURSED_PHONE}"
./gradlew assembleRelease && adb ${phone:+-s "$phone"} install -r app/build/outputs/apk/release/app-release.apk
