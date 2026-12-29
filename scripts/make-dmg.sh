#!/bin/bash
# Builds build/Cloudy-<version>.dmg with the sky installer window. Needs: pip install dmgbuild
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${VERSION:-$(cat VERSION)}"
DMGBUILD="${DMGBUILD:-dmgbuild}"
./scripts/build-app.sh
./build/Cloudy.app/Contents/MacOS/Cloudy --render-assets "$PWD/build/assets" >/dev/null
iconutil -c icns build/assets/AppIcon.iconset -o Resources/AppIcon.icns
cp Resources/AppIcon.icns build/Cloudy.app/Contents/Resources/AppIcon.icns
codesign --force --deep -s - -r='designated => identifier "com.i3sam.Cloudy"' build/Cloudy.app
tiffutil -cathidpicheck build/assets/dmg-background.png build/assets/dmg-background@2x.png -out build/assets/dmg-background.tiff >/dev/null
cat > build/dmg-settings.py <<PY
import os
app = os.path.abspath('build/Cloudy.app')
files = [app, os.path.abspath('Resources/Installer/Allow Cloudy.inetloc')]
hide_extensions = ['Allow Cloudy.inetloc']
symlinks = {'Applications': '/Applications'}
badge_icon = None
icon = os.path.abspath('Resources/AppIcon.icns')
background = os.path.abspath('build/assets/dmg-background.tiff')
window_rect = ((200, 140), (660, 488))
icon_size = 96
text_size = 13
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
default_view = 'icon-view'
icon_locations = {'Cloudy.app': (170, 180), 'Applications': (490, 180), 'Allow Cloudy.inetloc': (548, 366)}
format = 'UDRO'
PY
rm -f "build/Cloudy-$VERSION.dmg" build/rw.dmg
"$DMGBUILD" -s build/dmg-settings.py "Cloudy" build/rw.dmg
# Give the "Allow Cloudy" shortcut the System Settings icon, then compress.
hdiutil convert build/rw.dmg -format UDRW -o build/rw2.dmg -quiet && mv build/rw2.dmg build/rw.dmg
MNT=$(hdiutil attach -nobrowse -noverify build/rw.dmg | awk -F'\t' '/Volumes/ {print $NF}')
swift scripts/set-icon.swift "$MNT/Allow Cloudy.inetloc" "/System/Applications/System Settings.app"
SetFile -a E "$MNT/Allow Cloudy.inetloc" 2>/dev/null || true
hdiutil detach "$MNT" -quiet
hdiutil convert build/rw.dmg -format UDZO -imagekey zlib-level=9 -o "build/Cloudy-$VERSION.dmg" -quiet
rm -f build/rw.dmg
echo "Built build/Cloudy-$VERSION.dmg"
