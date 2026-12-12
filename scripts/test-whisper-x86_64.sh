#!/usr/bin/env bash
# Exercise the Intel decoder on an Intel Mac or under Rosetta.
set -euo pipefail
cd "$(dirname "$0")/.."
arch -x86_64 /usr/bin/true
bash scripts/test.sh --build-tests --triple x86_64-apple-macosx14.2
# The default SwiftPM helper otherwise tries to load the Intel bundle as arm64.
bundle="$PWD/.build/x86_64-apple-macosx/debug/NamePingPackageTests.xctest/Contents/MacOS/NamePingPackageTests"
helper="$(xcode-select -p)/usr/libexec/swift/pm/swiftpm-testing-helper"
NAMEPING_E2E=1 arch -x86_64 "$helper" --test-bundle-path "$bundle" --filter 'EndToEndTests/(whisper|voicesAvailable)' --testing-library swift-testing
