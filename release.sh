#!/bin/zsh
# Builds, notarizes and publishes an Elio update on jbrnzl/elio; installed copies pick it up through Sparkle.
# Copies up to 0.49 look for updates on jbrnzl/elio-releases: it gets the same files until it is archived.
# Usage: ./release.sh [short version, e.g. 0.3]
set -euo pipefail
cd "$(dirname "$0")"
REPO=jbrnzl/elio
OLD_REPO=jbrnzl/elio-releases
TEAM=8U28828DZ7
NOTARY_PROFILE=elio
SPARKLE_BIN=.build/artifacts/sparkle/Sparkle/bin

if [[ -n $(git status --porcelain) ]]; then
    echo "Commit your changes first: a release must match a commit." >&2
    exit 1
fi
if [[ $(git branch --show-current) != main ]]; then
    echo "Switch to main first: the release tag points at a commit of main on $REPO." >&2
    exit 1
fi
git fetch -q origin main
if ! git merge-base --is-ancestor origin/main HEAD; then
    echo "main is behind origin/main: pull first." >&2
    exit 1
fi
OLD_REPO_ARCHIVED=$(gh api "repos/$OLD_REPO" --jq .archived)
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

# GitHub takes a few seconds to point "latest" at a new release.
wait_for_latest() {
    for try in {1..12}; do
        if curl -fsSL "https://github.com/$1/releases/latest/download/appcast.xml" | grep -q "<sparkle:version>$BUILD<"; then
            return 0
        fi
        sleep 5
    done
    echo "$TAG is created on $1, but its latest appcast still does not serve build $BUILD." >&2
    return 1
}

# The tag needs its commit on GitHub.
git push origin main
gh release create "$TAG" "$DMG" build/appcast.xml --repo "$REPO" --target "$(git rev-parse HEAD)" \
    --title "Elio $VERSION" --notes "Build $BUILD"
wait_for_latest "$REPO"
# Last, once the new address works: this is what moves the copies up to 0.49 over to it.
if [[ $OLD_REPO_ARCHIVED == false ]]; then
    gh release create "$TAG" "$DMG" build/appcast.xml --repo "$OLD_REPO" --title "Elio $VERSION" --notes "Build $BUILD"
    wait_for_latest "$OLD_REPO"
fi
echo "Published $TAG: installed copies will update within the hour."
