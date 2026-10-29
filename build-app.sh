#!/bin/zsh
# Builds a release binary and wraps it in build/Trame.app (ad-hoc signed).
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
APP=build/Trame.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/Trame "$APP/Contents/MacOS/Trame"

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
