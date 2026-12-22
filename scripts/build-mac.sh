#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [ "$(uname -s)" != Darwin ]; then
    printf '%s\n' 'Build the app on macOS with Swift 6 / Xcode 16 or newer.' >&2
    exit 1
fi

# Swift Build can record the deployment target as the SDK and select legacy popover styling.
minimum="$(plutil -extract LSMinimumSystemVersion raw packaging/Info.plist)"
sdk="$(xcrun --sdk macosx --show-sdk-version)"
swift build -c release --product Grimoire \
    -Xlinker -platform_version -Xlinker macos -Xlinker "$minimum" -Xlinker "$sdk"
bin="$(swift build -c release --show-bin-path)"
bundle="$PWD/dist/Grimoire.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
icons="$work/Grimoire.iconset"
mkdir "$icons"
for size in 16 32 128 256 512; do
    sips -s format png -z "$size" "$size" packaging/Grimoire.svg --out "$icons/icon_${size}x${size}.png" >/dev/null
    sips -s format png -z "$((size * 2))" "$((size * 2))" packaging/Grimoire.svg --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$bundle/Contents/Resources/Grimoire.icns"
install -m 755 "$bin/Grimoire" "$bundle/Contents/MacOS/Grimoire"
install -m 644 packaging/Info.plist "$bundle/Contents/Info.plist"
install -m 644 LICENSE "$bundle/Contents/Resources/LICENSE"
codesign --force --sign "${GRIMOIRE_SIGN_IDENTITY:--}" "$bundle"
codesign --verify --strict "$bundle"
printf '%s\n' "$bundle"
