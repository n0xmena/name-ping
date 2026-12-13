#!/usr/bin/env bash
# macOS 26+, Command Line Tools, installed ggml-small and en-US Speech assets.
# Prints numeric observations and medians. --quick omits the hour-long memory series.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 || ( $# == 1 && $1 != --quick ) ]]; then
    echo "usage: scripts/bench.sh [--quick]" >&2
    exit 2
fi
unset SIGN_IDENTITY NOTARY_PROFILE
umask 077
tmp=$(mktemp -d /tmp/nameping-bench.XXXXXXXX)
trap 'rm -rf "$tmp"' EXIT
model="$HOME/Library/Application Support/NamePing/models/ggml-small.bin"
[[ -f "$model" ]] || { echo "Install ggml-small in NamePing first." >&2; exit 1; }
sw_vers
sysctl hw.model machdep.cpu.brand_string hw.ncpu hw.memsize
stat -f 'model bytes %z' "$model"
digest=$(shasum -a 256 "$model" | cut -d ' ' -f 1)
echo "model SHA-256 $digest"

compile() {
    local d=$1 b="$1/.build/$(uname -m)-apple-macosx/release"
    local extra=()
    if [[ -f "$d/Sources/NamePing/SpeechGate.swift" ]]; then
        extra=(-D GATED "$d/Sources/NamePing/SpeechGate.swift")
    fi
    swiftc -O -parse-as-library -target "$(uname -m)-apple-macosx26.0" \
        -I "$b/Modules" -F "$b" -framework whisper -Xlinker -rpath -Xlinker "$b" \
        "$b"/NamePing{Core,Speech}.build/*.o scripts/Bench.swift \
        ${extra[@]+"${extra[@]}"} -o "$d/probe"
}

for ref in main HEAD; do
    d="$tmp/$ref"
    mkdir "$d"
    if [[ $ref == main ]]; then revision=${NAMEPING_BASE:-main}; else revision=${NAMEPING_HEAD:-HEAD}; fi
    rev=$(git rev-parse --verify "$revision^{commit}")
    echo "$ref $rev"
    git archive "$rev" | tar -xf - -C "$d"
    grep -Fq "static let sha256 = \"$digest\"" "$d/Sources/NamePingSpeech/WhisperModel.swift" || {
        echo "Model checksum mismatch for $rev" >&2
        exit 1
    }
    (cd "$d" && scripts/make-dmg.sh)
    app="$d/build/NamePing.app"
    lipo -archs "$app/Contents/MacOS/NamePing"
    find "$app" -type f -exec stat -f %z {} + | awk '{s+=$1} END{print "app bytes",s}'
    stat -f 'dmg bytes %z' "$d"/dist/*.dmg
    # The app clears delivered notifications on startup. Isolate the launch copy too.
    plutil -replace CFBundleIdentifier -string "dev.nameping.bench.$$.${ref}" "$app/Contents/Info.plist"
    codesign --force --sign - "$app"
    compile "$d"
done

# Positives first. All targets start at the first spoken word.
clips=(
    "Martin, can you share the sales report with us today?"
    "Ann, please walk us through the next slide."
    "Martin, did you get the invitation?"
    "Ann, could you check the notes before lunch?"
    "Anna, please walk us through the next slide."
    "We will take part in the planning meeting."
    "The next train leaves in ten minutes."
    "Please share your screen when you are ready."
)
for i in "${!clips[@]}"; do
    say -v Samantha -r 165 -o "$tmp/$i.wav" --data-format=LEI16@16000 "${clips[i]}"
done
caffeinate -i /usr/bin/python3 -u scripts/bench.py "$tmp" "$@"
