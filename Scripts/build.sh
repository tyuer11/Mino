#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
output="${MINO_OUTPUT_DIR:-$PWD}/Mino.app"
mkdir -p "$(dirname "$output")"
swift build -c release
bin="$(swift build -c release --show-bin-path)"
work="$(mktemp -d .build/Package.XXXXXX)"
trap 'rm -rf "$work"' EXIT
app="$work/Mino.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks" "$work/Mino.iconset"
swift Scripts/Icon.swift "$work/Mino.iconset"
iconutil -c icns "$work/Mino.iconset" -o "$app/Contents/Resources/Mino.icns"
cp "${MINO_INFO_PLIST:-Resources/Info.plist}" "$app/Contents/Info.plist"
ditto "$bin/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
cp .build/artifacts/sparkle/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE.txt"
cp LICENSE "$app/Contents/Resources/Mino-LICENSE.txt"
install -m 755 "$bin/Mino" "$app/Contents/MacOS/Mino"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict "$app"
if [[ -e "$output" ]]; then
    [[ "$(plutil -extract CFBundleIdentifier raw "$output/Contents/Info.plist")" = app.mino.stickynotes ]] || exit 1
    mv "$output" "$work/previous.app"
fi
mv "$app" "$output"
echo "Built $output"
