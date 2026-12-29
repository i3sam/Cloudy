#!/bin/bash
# Builds Cloudy.app (release), bundles fonts + icon, and ad-hoc signs it.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${VERSION:-$(cat VERSION)}"
swift build -c release --arch arm64 2>&1 | grep -E "error|warning: unre|Compiling|Build" | tail -5
BIN="$(swift build -c release --arch arm64 --show-bin-path)/Cloudy"; [ -f "$BIN" ] || BIN=".build/out/Products/Release/Cloudy"
APP="build/Cloudy.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Fonts"
cp "$BIN" "$APP/Contents/MacOS/Cloudy"
strip -S -x "$APP/Contents/MacOS/Cloudy" 2>/dev/null # no debug notes: smaller, and no folder names from the build Mac
cp Resources/Fonts/Outfit.ttf Resources/Fonts/OFL.txt "$APP/Contents/Resources/Fonts/"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.i3sam.Cloudy</string>
  <key>CFBundleName</key><string>Cloudy</string>
  <key>CFBundleDisplayName</key><string>Cloudy</string>
  <key>CFBundleExecutable</key><string>Cloudy</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>LSUIElement</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Cloudy listens for your commands. Speech is recognised on your Mac.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Cloudy turns what you say into actions, on your Mac.</string>
  <key>NSAppleEventsUsageDescription</key><string>Cloudy uses this to switch dark mode and control apps you ask it to.</string>
  <key>NSHumanReadableCopyright</key><string>Free and open source (MIT)</string>
</dict></plist>
PLIST
# Identifier-only requirement: macOS keeps permissions across rebuilds of an unsigned app.
codesign --force --deep -s - -r='designated => identifier "com.i3sam.Cloudy"' "$APP"
echo "Built $APP"
