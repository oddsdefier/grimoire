#!/bin/bash
# Builds the app and puts it in a disk image with a link to Applications.
set -euo pipefail
cd "$(dirname "$0")/.."
bash scripts/build-mac.sh
version="$(plutil -extract CFBundleShortVersionString raw packaging/Info.plist)"
image="$PWD/dist/Grimoire-$version.dmg"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
ditto dist/Grimoire.app "$work/Grimoire.app"
install -m 644 LICENSE "$work/LICENSE"
ln -s /Applications "$work/Applications"
hdiutil create -volname Grimoire -srcfolder "$work" -fs HFS+ -format UDZO -ov "$image" >/dev/null
hdiutil verify "$image" >/dev/null 2>&1
printf '%s\n' "$image"
