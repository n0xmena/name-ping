# NamePing

macOS menu-bar app that alerts you when someone says your name in a Zoom meeting (native client, `us.zoom.xos`).

## Stack
- Swift 6, SwiftPM only (no Xcode project; Command Line Tools are enough). macOS 14.2+.
- `Sources/NamePingCore`: pure Swift, no UI. Data types, `Transcriber` protocol + `FakeTranscriber`, `NameMatcher`, `MentionPipeline`.
- `Sources/NamePingSpeech`: speech engines. `AppleTranscriber` (SpeechAnalyzer, macOS 26, on-device), `WhisperTranscriber` (whisper.cpp prebuilt XCFramework via SwiftPM `binaryTarget`, multilingual `ggml-small`), `WhisperModel` (download + SHA-256), `SpeechEngineResolver` (falls back to Whisper when Apple can't handle a selected language).
- `Sources/NamePing`: SwiftUI `MenuBarExtra` app, Core Audio process tap (`ZoomAudioTap`), notifications, onboarding (`OnboardingView`), menu panel (`MenuView`), design tokens and menu-bar glyphs (`Design.swift`).
- `Design/`: the Designer's UI spec (`spec.md`, mockups, SVG assets). It is the source of truth for copy, layout, spacing and colours; `Design/verify/` holds the latest rendered screenshots.
- Tests use Swift Testing (`import Testing`); XCTest is not available without Xcode.

## Commands
- Build: `swift build`
- Test: `scripts/test.sh` (= `swift test`, plus the Swift Testing framework paths SwiftPM misses when only the Command Line Tools are installed; plain `swift test` then fails with "no such module Testing")
- End-to-end speech check (offline after the one-time model download; synthesizes clips with `say`): `NAMEPING_E2E=1 scripts/test.sh --filter EndToEnd`
- App bundle (needed for notifications + audio-capture permission; embeds whisper.framework): `scripts/bundle.sh` → `build/NamePing.app`, then `open build/NamePing.app`
- DMG (drag-to-install, hdiutil only; version = `CFBundleShortVersionString` in `Support/Info.plist`): `scripts/make-dmg.sh` → `dist/NamePing-<version>.dmg`. Optional `SIGN_IDENTITY` (Developer ID, hardened runtime + `Support/NamePing.entitlements`) and `NOTARY_PROFILE` (notarytool keychain profile); without them it stays ad-hoc signed. Never commit credentials.
- UI screenshots (onboarding 1-4 + open menu, fresh throwaway defaults domain, never registers a login item): `scripts/verify-ui.sh` → `Design/verify/*.png`

## Models
- In T3 Code only Claude models build (Opus 5.5 or Fable 5.2), for the main agent and any subagents. Never delegate building to Codex/GPT models.
- GPT-6.3 Astra is used only for read-only code review, started separately by Dev.

## Rules
- Privacy: audio and transcripts never leave the Mac or touch disk. Keep them in memory only; no logging of transcript text. The only network access is the one-time Whisper model download (and Apple's own on-device speech asset install).
- Never commit model files; the Whisper model lives in `~/Library/Application Support/NamePing/models`.
- Keep `NamePingCore` free of AppKit/SwiftUI so it stays unit-testable.
