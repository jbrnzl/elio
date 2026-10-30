#!/bin/zsh
# Builds « Trame Bêta » (build/Trame Bêta.app) for local work, signed with the personal team (8U28828DZ7) only.
# TRAME_RELEASE=1 builds the distributed « Trame » instead: Developer ID, secure timestamp, Sparkle updates.
set -euo pipefail
cd "$(dirname "$0")"
TEAM=8U28828DZ7
RELEASE=${TRAME_RELEASE:-0}
if [[ $RELEASE == 1 ]]; then
    NAME="Trame"
    BUNDLE_ID=fr.johann.trame
    ICON=AppIcon
    EXTRA_KEYS="<key>SUFeedURL</key><string>https://github.com/jbrnzl/trame-releases/releases/latest/download/appcast.xml</string>
    <key>SUPublicEDKey</key><string>crgOqCQi7fQJdN0JaUwSjA/18oRsM+5cKCN22O3S+eo=</string>
    <key>SUEnableAutomaticChecks</key><true/>
    <key>SUAutomaticallyUpdate</key><true/>
    <key>SUScheduledCheckInterval</key><integer>21600</integer>"
else
    NAME="Trame Bêta"
    BUNDLE_ID=fr.johann.trame.beta
    ICON=AppIcon-Beta
    EXTRA_KEYS="<key>TrameDataFolder</key><string>Trame Bêta</string>"
fi

swift build -c release
APP="build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp .build/release/Trame "$APP/Contents/MacOS/Trame"
ditto .build/release/Sparkle.framework "$APP/Contents/Frameworks/Sparkle.framework"
cp "Resources/$ICON.icns" "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$APP/Contents/Resources/Icons" && cp -R Resources/Icons "$APP/Contents/Resources/Icons"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Trame</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundleDisplayName</key><string>$NAME</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleShortVersionString</key><string>$(cat VERSION)</string>
    <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M%S)</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSHighResolutionCapable</key><true/>
    $EXTRA_KEYS
    <key>NSAppTransportSecurity</key>
    <dict><key>NSAllowsArbitraryLoadsInWebContent</key><true/></dict>
    <key>NSCameraUsageDescription</key><string>Les sites que tu ouvres dans Trame (visio, appels) peuvent demander la caméra. Tu choisis à chaque fois.</string>
    <key>NSMicrophoneUsageDescription</key><string>Les sites que tu ouvres dans Trame (visio, appels) peuvent demander le micro. Tu choisis à chaque fois.</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key><string>Web site URL</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>CFBundleURLSchemes</key><array><string>http</string><string>https</string></array>
        </dict>
    </array>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeName</key><string>HTML document</string>
            <key>CFBundleTypeRole</key><string>Viewer</string>
            <key>LSItemContentTypes</key><array><string>public.html</string><string>public.xhtml</string></array>
        </dict>
    </array>
</dict>
</plist>
PLIST

if IDENTITY=$(scripts/signing-identity.sh "Developer ID Application"); then
    :
elif [[ $RELEASE == 1 ]]; then
    echo "No Developer ID Application certificate for team $TEAM in the keychain." >&2
    exit 1
else
    IDENTITY=$(scripts/signing-identity.sh "Apple Development" || echo -)
fi
flags=(--force --options runtime --sign "$IDENTITY")
[[ $RELEASE == 1 ]] && flags+=(--timestamp)
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
codesign $flags "$SPARKLE/XPCServices/Installer.xpc"
codesign $flags --preserve-metadata=entitlements "$SPARKLE/XPCServices/Downloader.xpc"
codesign $flags "$SPARKLE/Autoupdate"
codesign $flags "$SPARKLE/Updater.app"
codesign $flags "$APP/Contents/Frameworks/Sparkle.framework"
codesign $flags --entitlements Trame.entitlements "$APP"
codesign --verify --deep --strict "$APP"
if [[ $IDENTITY != - ]]; then
    signed_team=$(codesign -dv "$APP" 2>&1 | sed -n 's/^TeamIdentifier=//p')
    if [[ $signed_team != $TEAM ]]; then
        echo "Signed with team '$signed_team', expected $TEAM." >&2
        exit 1
    fi
fi
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"
echo "OK → $APP"
