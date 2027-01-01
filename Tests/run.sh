#!/bin/bash
# Builds Cursed without its menu and tests it against stand-in servers.
# Uses the Claude app's real engine, but no account and no plan usage.
set -e
cd "$(dirname "$0")/.."
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
sources=()
for file in Sources/*.swift; do case "$file" in */App.swift|*/Hub.swift|*/SetupView.swift) ;; *) sources+=("$file") ;; esac; done
swiftc -swift-version 5 -target arm64-apple-macos12.0 -o "$out/cursed-test" "${sources[@]}" Tests/main.swift
results=$("$out/cursed-test" settings; "$out/cursed-test" replace; "$out/cursed-test" usage; "$out/cursed-test" statsig)
echo "$results"
if grep -q '^FAIL' <<<"$results"; then exit 1; fi
python3 Tests/e2e.py "$out/cursed-test"
