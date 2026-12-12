#!/usr/bin/env bash
# Runs `swift test`. With only the Command Line Tools (no Xcode), SwiftPM 6.3 passes `-I` instead of
# `-F` for Testing.framework, so neither the tests nor SwiftPM's generated runner can import `Testing`.
# Add the framework/rpath flags in that case; with Xcode this is plain `swift test`.
set -euo pipefail
cd "$(dirname "$0")/.."

CLT=/Library/Developer/CommandLineTools
args=()
if [[ "$(xcode-select -p 2>/dev/null)" == "$CLT" && -d "$CLT/Library/Developer/Frameworks/Testing.framework" ]]; then
    fw="$CLT/Library/Developer/Frameworks"
    args=(-Xswiftc -F -Xswiftc "$fw"
          -Xlinker -rpath -Xlinker "$fw"
          -Xlinker -rpath -Xlinker "$CLT/Library/Developer/usr/lib")
fi
if [[ "${1:-}" == --build-tests ]]; then
    exec swift build ${args[@]+"${args[@]}"} "$@"
fi
exec swift test ${args[@]+"${args[@]}"} "$@"
