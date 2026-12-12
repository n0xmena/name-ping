#!/usr/bin/env bash
# Builds a release binary and wraps it in build/NamePing.app (ad-hoc signed).
# A real bundle is required for notifications and the audio-capture permission prompt.
set -euo pipefail
cd "$(dirname "$0")/.."

# Separate SwiftPM builds work with Command Line Tools alone.
bins=()
for cpu in arm64 x86_64; do
    args=(-c release --triple "$cpu-apple-macosx14.2")
    swift build "${args[@]}"
    bins+=("$(swift build "${args[@]}" --show-bin-path)")
done
APP="build/NamePing.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
lipo -create "${bins[0]}/NamePing" "${bins[1]}/NamePing" -output "$APP/Contents/MacOS/NamePing"
# whisper.cpp ships as a dynamic framework; embed it and let the binary find it there.
cp -R "${bins[0]}/whisper.framework" "$APP/Contents/Frameworks/"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/NamePing"

# App icon: render Design/assets/app-icon-1024.svg with Quick Look, scale with sips, pack with iconutil.
ICON_TMP="$(mktemp -d "$PWD/build/icons.XXXXXXXX")"
trap 'rm -rf "$ICON_TMP"' EXIT
qlmanage -t -s 1024 -o "$ICON_TMP" Design/assets/app-icon-1024.svg >/dev/null 2>&1
ICON_SRC="$ICON_TMP/app-icon-1024.svg.png"
[[ -f "$ICON_SRC" ]] || { echo "error: qlmanage could not render the app icon" >&2; exit 1; }
ICONSET="$ICON_TMP/AppIcon.iconset"
mkdir "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$ICON_SRC" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size * 2))" "$((size * 2))" "$ICON_SRC" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# Info.plist is checked in; its CFBundleShortVersionString is the single source of the app version.
cp Support/Info.plist "$APP/Contents/Info.plist"

bash scripts/test-bundle.sh --before-signing
plutil -lint "$APP/Contents/Info.plist" >/dev/null
codesign --force --sign - "$APP/Contents/Frameworks/whisper.framework"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP"
