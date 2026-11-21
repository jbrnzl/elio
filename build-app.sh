#!/bin/zsh
# Builds « Elio Bêta » (build/Elio Bêta.app) for local work, signed with the personal team (8U28828DZ7) only.
# ELIO_RELEASE=1 builds the distributed « Elio » instead: Developer ID, secure timestamp, Sparkle updates.
set -euo pipefail
cd "$(dirname "$0")"
TEAM=8U28828DZ7
RELEASE=${ELIO_RELEASE:-0}
if [[ $RELEASE == 1 ]]; then
    NAME="Elio"
    BUNDLE_ID=fr.johann.elio
    ICON=AppIcon
    EXTRA_KEYS="<key>SUFeedURL</key><string>https://github.com/jbrnzl/elio-releases/releases/latest/download/appcast.xml</string>
    <key>SUPublicEDKey</key><string>rBreQn5BYi3JvFFw7o04jnx8rYEgT7o2BFYcVF9fGwM=</string>
    <key>SUEnableAutomaticChecks</key><true/>
    <key>SUAutomaticallyUpdate</key><true/>
    <key>SUScheduledCheckInterval</key><integer>3600</integer>"
else
    NAME="Elio Bêta"
    BUNDLE_ID=fr.johann.elio.beta
    ICON=AppIcon-Beta
    EXTRA_KEYS="<key>ElioDataFolder</key><string>Elio Bêta</string>"
fi

swift build -c release
APP="build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp .build/release/Elio "$APP/Contents/MacOS/Elio"
ditto .build/release/Sparkle.framework "$APP/Contents/Frameworks/Sparkle.framework"
xcrun actool "Resources/$ICON.icon" --compile "$APP/Contents/Resources" --platform macosx --minimum-deployment-target 26.0 \
    --app-icon "$ICON" --output-partial-info-plist .build/icon-partial.plist >/dev/null
rm -rf "$APP/Contents/Resources/Icons" && cp -R Resources/Icons "$APP/Contents/Resources/Icons"
swiftc -O -parse-as-library Sources/Elio/FilterConverter.swift scripts/convert-filters.swift -o .build/convert-filters
.build/convert-filters "$APP/Contents/Resources/Filters" $([[ $RELEASE == 1 ]] && echo --require)
cp Resources/Filters/LICENSES "$APP/Contents/Resources/Filters/LICENSES"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Elio</string>
    <key>CFBundleDevelopmentRegion</key><string>fr</string>
    <key>CFBundleLocalizations</key><array><string>fr</string></array>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundleDisplayName</key><string>$NAME</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>$ICON</string>
    <key>CFBundleIconName</key><string>$ICON</string>
    <key>CFBundleShortVersionString</key><string>$(cat VERSION)</string>
    <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M%S)</string>
    <key>LSMinimumSystemVersion</key><string>26.0</string>
    <key>NSHighResolutionCapable</key><true/>
    $EXTRA_KEYS
    <key>NSAppTransportSecurity</key>
    <dict><key>NSAllowsArbitraryLoadsInWebContent</key><true/></dict>
    <key>NSCameraUsageDescription</key><string>Les sites que tu ouvres dans Elio (visio, appels) peuvent demander la caméra. Tu choisis à chaque fois.</string>
    <key>NSMicrophoneUsageDescription</key><string>Les sites que tu ouvres dans Elio (visio, appels) peuvent demander le micro. Tu choisis à chaque fois.</string>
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
codesign $flags --entitlements Elio.entitlements "$APP"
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
