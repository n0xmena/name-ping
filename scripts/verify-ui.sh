#!/usr/bin/env bash
# Renders onboarding screens 1-4 and the open menu into Design/verify/.
# The app captures its own windows (-NPSnapshot); no Screen Recording permission is needed.
# Uses a throwaway defaults suite (your real settings are untouched) and never presses "Done",
# so no login item is registered. Needs build/NamePing.app (scripts/bundle.sh).
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/NamePing.app"
OUT="$PWD/Design/verify"
SUITE="dev.nameping.verify.$$"

quit_app() {
    osascript -e 'tell application id "dev.nameping.app" to quit' >/dev/null 2>&1 || true
    for _ in $(seq 40); do pgrep -x NamePing >/dev/null || return 0; /bin/sleep 0.25; done
    pkill -x NamePing || true
}
cleanup() {
    quit_app # first, so the app can't write the suite back after it's deleted
    defaults delete "$SUITE" >/dev/null 2>&1 || true
    rm -f "$HOME/Library/Preferences/$SUITE.plist"
}
trap cleanup EXIT
mkdir -p "$OUT"

# snap <file> <launch args...>: launch, let the app render its window to <file>, wait for it to quit.
snap() {
    local file="$OUT/$1"; shift
    quit_app
    rm -f "$file"
    open -W "$APP" --args -NPDefaultsSuite "$SUITE" -NPSnapshot "$file" "$@"
    [[ -s "$file" ]] || { echo "error: no snapshot for $file" >&2; return 1; }
    echo "${file#"$PWD"/}"
}

profile_hex() { printf '%s' "$1" | xxd -p | tr -d '\n'; }

# Fresh first launch: each onboarding screen in its default state.
for page in 1 2 3 4; do
    snap "onboarding-$page.png" -NPOnboardingPage "$page"
done

# Filled-in states: chips in three scripts; Hindi + Bengali with Whisper selected.
defaults write "$SUITE" nameProfile -data "$(profile_hex '{"displayName":"Sayantan","variants":["Sayan","Shayantan","সায়ন্তন","सायंतन"],"engine":"whisper","languages":["en","hi","bn"]}')"
snap "onboarding-1-filled.png" -NPOnboardingPage 1
snap "onboarding-2-whisper-hi-bn.png" -NPOnboardingPage 2

# Menu panel (onboarding done) with sample mentions; demo mode never captures audio.
defaults write "$SUITE" onboardingDone -bool true
snap "menu-open.png" -NPOpenMenu YES -NPDemoMentions YES
