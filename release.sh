#!/bin/zsh
# Builds, notarizes and publishes an Elio update on jbrnzl/elio-releases; installed copies pick it up through Sparkle.
# Usage: ./release.sh [short version, e.g. 0.3]
set -euo pipefail
cd "$(dirname "$0")"
REPO=jbrnzl/elio-releases
TEAM=8U28828DZ7
NOTARY_PROFILE=elio
SPARKLE_BIN=.build/artifacts/sparkle/Sparkle/bin

if [[ -n $(git status --porcelain) ]]; then
    echo "Commit your changes first: a release must match a commit." >&2
    exit 1
fi
if [[ $# -ge 1 && $1 != $(cat VERSION) ]]; then
    echo "$1" > VERSION
    git commit -q -m "Release $1" VERSION
fi
scripts/signing-identity.sh "Developer ID Application" > /dev/null || {
    echo "No Developer ID Application certificate for team $TEAM." >&2
    exit 1
}

ELIO_RELEASE=1 ./build-app.sh
APP=build/Elio.app
if ! ls "$APP/Contents/Resources/Filters"/net-*.json(N) | grep -q .; then
    echo "The app has no filter lists: check the network or .build/filters." >&2
    exit 1
fi
VERSION=$(cat VERSION)
BUILD=$(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$APP/Contents/Info.plist")
TAG="v$VERSION-$BUILD"
DMG=build/Elio.dmg

scripts/make-dmg.sh "$APP" "$DMG" "$(scripts/signing-identity.sh "Developer ID Application")"
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
xcrun stapler staple "$DMG"
spctl --assess --type open --context context:primary-signature --verbose "$DMG"

SIGNATURE=$("$SPARKLE_BIN/sign_update" --account fr.johann.elio "$DMG")
cat > build/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Elio</title>
    <item>
      <title>Elio $VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/$REPO/releases/download/$TAG/Elio.dmg" type="application/octet-stream" $SIGNATURE />
    </item>
  </channel>
</rss>
XML

gh release create "$TAG" "$DMG" build/appcast.xml --repo "$REPO" --title "Elio $VERSION" --notes "Build $BUILD"
# GitHub takes a few seconds to point "latest" at a new release.
for try in {1..12}; do
    if curl -fsSL "https://github.com/$REPO/releases/latest/download/appcast.xml" | grep -q "<sparkle:version>$BUILD<"; then
        echo "Published $TAG: installed copies will update within the hour."
        exit 0
    fi
    sleep 5
done
echo "$TAG is created, but the latest appcast still does not serve build $BUILD." >&2
exit 1
