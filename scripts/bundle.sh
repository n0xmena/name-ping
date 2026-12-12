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
