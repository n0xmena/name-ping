# NamePing

macOS menu-bar app that alerts you when someone says your name in a Zoom meeting (native client, `us.zoom.xos`).

## Stack
- Swift 6, SwiftPM only (no Xcode project; Command Line Tools are enough). macOS 14.2+.
- `Sources/NamePingCore`: pure Swift, no UI. Data types, `Transcriber` protocol + `FakeTranscriber`, `NameMatcher`, `MentionPipeline`.
- `Sources/NamePing`: SwiftUI `MenuBarExtra` app, Core Audio process tap (`ZoomAudioTap`), notifications.
- Tests use Swift Testing (`import Testing`); XCTest is not available without Xcode.
- No real speech-to-text engine yet: the app wires in a placeholder in `AppModel.makeTranscriber()`.

## Commands
- Build: `swift build`
- Test: `scripts/test.sh` (= `swift test`, plus the Swift Testing framework paths SwiftPM misses when only the Command Line Tools are installed; plain `swift test` then fails with "no such module Testing")
- App bundle (needed for notifications + audio-capture permission): `scripts/bundle.sh` → `build/NamePing.app`, then `open build/NamePing.app`

## Rules
- Privacy: audio and transcripts never leave the Mac or touch disk. Keep them in memory only; no logging of transcript text, no network calls.
- Keep `NamePingCore` free of AppKit/SwiftUI so it stays unit-testable.
