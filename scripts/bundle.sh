#!/usr/bin/env bash
# Builds a release binary and wraps it in build/NamePing.app (ad-hoc signed).
# A real bundle is required for notifications and the audio-capture permission prompt.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"
APP="build/NamePing.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN_DIR/NamePing" "$APP/Contents/MacOS/NamePing"
# whisper.cpp ships as a dynamic framework; embed it and let the binary find it there.
cp -R "$BIN_DIR/whisper.framework" "$APP/Contents/Frameworks/"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/NamePing"

# App icon: render Design/assets/app-icon-1024.svg with Quick Look, scale with sips, pack with iconutil.
ICON_TMP="$(mktemp -d)"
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

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>dev.nameping.app</string>
    <key>CFBundleName</key>
    <string>NamePing</string>
    <key>CFBundleDisplayName</key>
    <string>NamePing</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleExecutable</key>
    <string>NamePing</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.2</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSAudioCaptureUsageDescription</key>
    <string>NamePing listens to Zoom's audio, on this Mac only, to alert you when someone says your name. Audio is never saved or sent anywhere.</string>
</dict>
</plist>
PLIST

plutil -lint "$APP/Contents/Info.plist" >/dev/null
codesign --force --sign - "$APP/Contents/Frameworks/whisper.framework"
codesign --force --sign - "$APP"
echo "Built $APP"
