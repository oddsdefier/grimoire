#!/bin/bash
# Prints the changelog section for a tag. Fails if the tag, app version, and changelog disagree.
set -euo pipefail
cd "$(dirname "$0")/.."
tag="${1:?Usage: release-notes.sh v<version>}"
version="$(plutil -extract CFBundleShortVersionString raw packaging/Info.plist)"
if [ "$tag" != "v$version" ]; then
    printf 'Tag %s does not match app version %s.\n' "$tag" "$version" >&2
    exit 1
fi
notes="$(awk -v heading="## $version" '/^## / { found = ($0 == heading); next } found' CHANGELOG.md)"
if [ -z "$notes" ]; then
    printf 'CHANGELOG.md has no notes for %s.\n' "$version" >&2
    exit 1
fi
printf '%s\n' "$notes"
