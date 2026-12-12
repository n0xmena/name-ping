import Foundation
import NamePingCore
#if canImport(Speech)
import Speech
#endif

/// The engine that will actually run, after checking what this Mac supports.
public struct ResolvedEngine: Sendable, Equatable {
    public var engine: SpeechEngine
    /// SpeechTranscriber locales, when `engine == .apple`.
    public var appleLocales: [Locale]
    /// Why the requested engine isn't used, if it isn't.
    public var fallbackReason: String?
}

public enum SpeechEngineResolver {
    /// Selected languages Apple Speech can't transcribe on this Mac (all of them before macOS 26).
    public static func appleUnsupportedLanguages(_ languages: [Language]) async -> [Language] {
        guard #available(macOS 26, *), SpeechTranscriber.isAvailable else { return languages }
        var unsupported: [Language] = []
        for language in languages {
            if await AppleTranscriber.supportedLocale(for: language) == nil { unsupported.append(language) }
        }
        return unsupported
    }

    /// Apple Speech is used only on macOS 26+ and only if every selected language is supported;
    /// otherwise Whisper.
    public static func resolve(_ requested: SpeechEngine, languages: [Language]) async -> ResolvedEngine {
        let whisper = ResolvedEngine(engine: .whisper, appleLocales: [], fallbackReason: nil)
        guard requested == .apple else { return whisper }
        guard #available(macOS 26, *) else {
            return ResolvedEngine(engine: .whisper, appleLocales: [], fallbackReason: "Apple Speech needs macOS 26; using Whisper.")
        }
        guard SpeechTranscriber.isAvailable else {
            return ResolvedEngine(engine: .whisper, appleLocales: [], fallbackReason: "Apple Speech isn't available on this Mac; using Whisper.")
        }
        var locales: [Locale] = []
        var unsupported: [Language] = []
        for language in languages {
            if let locale = await AppleTranscriber.supportedLocale(for: language) {
                locales.append(locale)
            } else {
                unsupported.append(language)
            }
        }
        guard unsupported.isEmpty else {
            let names = unsupported.map(\.displayName).joined(separator: ", ")
            return ResolvedEngine(engine: .whisper, appleLocales: [], fallbackReason: "Apple Speech doesn't support \(names) on this Mac; using Whisper.")
        }
        return ResolvedEngine(engine: .apple, appleLocales: locales, fallbackReason: nil)
    }
}
