#!/bin/bash
# Makes a new version ready to publish: the installer, the self-update file and its signature, all inside site/.
# Usage: scripts/release.sh "What's new, first line" "Second line"      (set the number in VERSION first)
# Nothing goes live until you commit and push. The signing key is ~/.cloudy-release/update-key. Keep a copy somewhere safe:
# without it, nobody who already has Cloudy can be updated.
set -euo pipefail
cd "$(dirname "$0")/.."
V=$(cat VERSION)
[ $# -ge 1 ] || { echo "Say what's new, in plain words"; exit 1; }
./scripts/make-dmg.sh
rm -f site/download/Cloudy-*.zip
ditto -c -k --keepParent build/Cloudy.app "site/download/Cloudy-$V.zip"
cp "build/Cloudy-$V.dmg" site/download/Cloudy.dmg
mkdir -p build/sign && cp scripts/sign-update.swift build/sign/main.swift
swiftc -swift-version 5 build/sign/main.swift Sources/CloudyCore/Update.swift -o build/sign/sign-update
build/sign/sign-update "$V" "site/download/Cloudy-$V.zip" site/update.json "$@"
