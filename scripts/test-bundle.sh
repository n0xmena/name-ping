#!/usr/bin/env bash
# Check both slices before signing and when testing a finished app.
set -euo pipefail
cd "$(dirname "$0")/.."
app=build/NamePing.app
plist="$app/Contents/Info.plist"
expected=${EXPECTED_VERSION:-0.2.0}
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")
build=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")
if [[ "$version" != "$expected" || ! "$build" =~ ^[0-9]+$ ]] || (( build <= 1 )); then
    echo "Expected NamePing $expected with build > 1, found $version ($build)" >&2
    exit 1
fi
for binary in "$app/Contents/MacOS/NamePing" "$app/Contents/Frameworks/whisper.framework/whisper"; do
    echo "$binary: $(lipo -archs "$binary")"
    lipo "$binary" -verify_arch arm64 x86_64
done
if [[ "${1:-}" != --before-signing ]]; then
    codesign --verify --deep --strict "$app"
fi
if [[ "${1:-}" == --smoke ]]; then
    for cpu in arm64 x86_64; do
        if arch "-$cpu" /usr/bin/true 2>/dev/null; then
            snapshot="$PWD/build/smoke-$cpu-$$.png"
            arch "-$cpu" "$app/Contents/MacOS/NamePing" \
                -NPDefaultsSuite "dev.nameping.smoke.$cpu.$$" -NPDemoMentions YES \
                -NPOnboardingPage 1 -NPSnapshot "$snapshot"
            test -s "$snapshot"
            sips -g pixelWidth -g pixelHeight "$snapshot"
            rm "$snapshot"
        else
            echo "Cannot run $cpu on this Mac, skipping launch check"
        fi
    done
fi
