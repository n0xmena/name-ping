import Foundation
import NamePingCore
import Speech

public struct ResolvedEngine: Sendable, Equatable {
    public var engine: SpeechEngine
    public var appleLocales: [Locale]
    public var fallbackReason: String?
    public var unsupported: [Language]
}

public enum SpeechEngineResolver {
    public typealias LocaleProvider = @Sendable () async -> [Locale]?

    public static func availableLocales() async -> [Locale]? {
        guard #available(macOS 26, *), SpeechTranscriber.isAvailable else { return nil }
        return await SpeechTranscriber.supportedLocales
    }

    /// Resolve the engine and Settings warning from one snapshot of supported locales.
    public static func resolve(_ requested: SpeechEngine, languages: [Language],
                               provider: LocaleProvider = availableLocales) async -> ResolvedEngine {
        let available = await provider()
        let supported = available ?? []
        var locales: [Locale] = []
        var unsupported: [Language] = []
        for language in languages {
            let wanted = Locale(identifier: language.localeIdentifier)
            let match = supported.first { $0.identifier(.bcp47) == wanted.identifier(.bcp47) }
                ?? supported.first { $0.language.languageCode == wanted.language.languageCode }
            if let match { locales.append(match) }
            else { unsupported.append(language) }
        }
        if requested == .apple, unsupported.isEmpty, !locales.isEmpty {
            return ResolvedEngine(engine: .apple, appleLocales: locales, fallbackReason: nil, unsupported: [])
        }
        var reason: String?
        if requested == .apple {
            if available == nil {
                if #available(macOS 26, *) {
                    reason = "Apple Speech isn't available on this Mac. Using Whisper."
                } else {
                    reason = "Apple Speech needs macOS 26. Using Whisper."
                }
            } else {
                let names = unsupported.map(\.displayName).joined(separator: ", ")
                reason = "Apple Speech doesn't support \(names) on this Mac. Using Whisper."
            }
        }
        return ResolvedEngine(engine: .whisper, appleLocales: [], fallbackReason: reason, unsupported: unsupported)
    }
}
