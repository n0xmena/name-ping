#!/usr/bin/env bash
# Builds dist/NamePing-<version>.dmg (drag-to-install: NamePing.app + an /Applications link).
# Uses only built-in tools (hdiutil, codesign, xcrun notarytool/stapler).
#
# Version: CFBundleShortVersionString in Support/Info.plist (the only place it is set).
#
# Optional signing (credentials never live in this repo; they come from your keychain):
#   SIGN_IDENTITY="Developer ID Application: Name (TEAMID)"   sign app (hardened runtime) + DMG
#   NOTARY_PROFILE=<profile>   also notarize and staple; create the profile once with
#                              xcrun notarytool store-credentials <profile> --apple-id … --team-id …
# Without SIGN_IDENTITY the app stays ad-hoc signed and Gatekeeper will block the first launch.
set -euo pipefail
cd "$(dirname "$0")/.."

SIGN_IDENTITY="${SIGN_IDENTITY:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
if [[ -n "$NOTARY_PROFILE" && -z "$SIGN_IDENTITY" ]]; then
    echo "error: NOTARY_PROFILE needs SIGN_IDENTITY (notarization requires a Developer ID signature)" >&2
    exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Support/Info.plist)"
APP="build/NamePing.app"
DMG="dist/NamePing-$VERSION.dmg"

scripts/bundle.sh

if [[ -n "$SIGN_IDENTITY" ]]; then
    echo "Signing with: $SIGN_IDENTITY"
    # Inside out: the embedded framework first, then the app with hardened runtime + entitlements.
    codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY" \
        "$APP/Contents/Frameworks/whisper.framework"
    codesign --force --timestamp --options runtime --sign "$SIGN_IDENTITY" \
        --entitlements Support/NamePing.entitlements "$APP"
else
    echo "warning: SIGN_IDENTITY not set; NamePing.app is ad-hoc signed, so users must allow it via System Settings → Privacy & Security → Open Anyway." >&2
fi
codesign --verify --deep --strict "$APP"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

mkdir -p dist
rm -f "$DMG"
hdiutil create -quiet -volname "NamePing" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"

if [[ -n "$SIGN_IDENTITY" ]]; then
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
    codesign --verify --strict "$DMG"
fi

if [[ -n "$NOTARY_PROFILE" ]]; then
    echo "Notarizing (this can take a few minutes)…"
    RESULT="$(xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json)"
    STATUS="$(printf '%s' "$RESULT" | plutil -extract status raw -o - -)"
    if [[ "$STATUS" != "Accepted" ]]; then
        ID="$(printf '%s' "$RESULT" | plutil -extract id raw -o - - 2>/dev/null || true)"
        echo "error: notarization status '$STATUS'. Details: xcrun notarytool log $ID --keychain-profile \"$NOTARY_PROFILE\"" >&2
        exit 1
    fi
    xcrun stapler staple "$DMG"
    xcrun stapler validate "$DMG"
fi

echo "Built $DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"
