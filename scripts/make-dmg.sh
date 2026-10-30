#!/bin/zsh
# Packs an app into a signed disk image with an Applications shortcut to drag it onto.
# Usage: scripts/make-dmg.sh <app> <output.dmg> [signing identity]
set -euo pipefail
app=$1
dmg=$2
identity=${3:-}
staging=$(mktemp -d)
trap 'rm -rf "$staging"' EXIT
ditto "$app" "$staging/$(basename "$app")"
ln -s /Applications "$staging/Applications"
rm -f "$dmg"
hdiutil create -quiet -volname Trame -srcfolder "$staging" -fs APFS -format ULFO "$dmg"
[[ -n $identity ]] && codesign --force --timestamp --sign "$identity" "$dmg"
exit 0
