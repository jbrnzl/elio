#!/bin/zsh
# Builds a release binary and wraps it in build/Trame.app (ad-hoc signed).
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
APP=build/Trame.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Trame "$APP/Contents/MacOS/Trame"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Trame</string>
    <key>CFBundleIdentifier</key><string>fr.johann.trame</string>
    <key>CFBundleName</key><string>Trame</string>
    <key>CFBundleDisplayName</key><string>Trame</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSAppTransportSecurity</key>
    <dict><key>NSAllowsArbitraryLoadsInWebContent</key><true/></dict>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
echo "OK → $APP"
