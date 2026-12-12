import Foundation

/// Which speech-to-text engine to run.
public enum SpeechEngine: String, Codable, CaseIterable, Sendable {
    case apple
    case whisper

    public var displayName: String {
        switch self {
        case .apple: "Apple Speech"
        case .whisper: "Whisper"
        }
    }
}

/// Languages spoken in meetings.
public enum Language: String, Codable, CaseIterable, Sendable {
    case english = "en"
    case hindi = "hi"
    case bengali = "bn"

    public var displayName: String {
        switch self {
        case .english: "English"
        case .hindi: "Hindi"
        case .bengali: "Bengali"
        }
    }

    /// ISO 639-1 code, as whisper.cpp expects.
    public var code: String { rawValue }

    public var localeIdentifier: String {
        switch self {
        case .english: "en_US"
        case .hindi: "hi_IN"
        case .bengali: "bn_IN"
        }
    }
}

/// The user's name, the variants (nicknames, spellings, other scripts) to listen for,
/// and the speech settings that go with them.
public struct NameProfile: Codable, Equatable, Sendable {
    public var displayName: String
    public var variants: [String]
    public var engine: SpeechEngine
    public var languages: Set<Language>

    public init(
        displayName: String,
        variants: [String] = [],
        engine: SpeechEngine = .apple,
        languages: Set<Language> = [.english]
    ) {
        self.displayName = displayName
        self.variants = variants
        self.engine = engine
        self.languages = languages
    }

    /// Accepts profiles saved before engine/languages existed.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        displayName = try c.decode(String.self, forKey: .displayName)
        variants = try c.decodeIfPresent([String].self, forKey: .variants) ?? []
        engine = try c.decodeIfPresent(SpeechEngine.self, forKey: .engine) ?? .apple
        let languages = try c.decodeIfPresent(Set<Language>.self, forKey: .languages) ?? []
        self.languages = languages.isEmpty ? [.english] : languages
    }

    /// Selected languages in a stable order.
    public var orderedLanguages: [Language] {
        Language.allCases.filter(languages.contains)
    }

    /// Display name followed by variants, trimmed, empties and duplicates removed.
    public var allNames: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for name in [displayName] + variants {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = NameMatcher.normalize(trimmed)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    public static let defaultsKey = "nameProfile"

    public static func load(from defaults: UserDefaults) -> NameProfile? {
        guard let data = defaults.data(forKey: defaultsKey) else { return nil }
        return try? JSONDecoder().decode(NameProfile.self, from: data)
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.defaultsKey)
        }
    }
}

/// A piece of transcribed speech. Partial updates of one utterance share an overlapping time range.
public struct TranscriptSegment: Equatable, Sendable {
    public var text: String
    public var start: TimeInterval
    public var end: TimeInterval
    public var isFinal: Bool
    public var lane: String
    /// Aligned with the words in text when the recognizer supplies timing.
    public var wordTimes: [ClosedRange<TimeInterval>] = []

    public init(text: String, start: TimeInterval, end: TimeInterval, isFinal: Bool, lane: String = "default") {
        self.text = text
        self.start = start
        self.end = end
        self.isFinal = isFinal
        self.lane = lane
    }
}

/// One alert-worthy mention of the user's name.
public struct MentionEvent: Equatable, Sendable {
    /// The entry from the user's list that matched.
    public var matchedVariant: String
    /// Transcript excerpt around the match, exactly as transcribed, with leading/trailing "…".
    public var snippet: String
    public var at: Date
    /// The words actually heard for the match (e.g. "say Anton"); a substring of `snippet`.
    public var heard: String

    public init(matchedVariant: String, snippet: String, at: Date, heard: String = "") {
        self.matchedVariant = matchedVariant
        self.snippet = snippet
        self.at = at
        self.heard = heard
    }
}

/// 16 kHz mono Float32 samples.
public struct AudioChunk: Sendable {
    public static let sampleRate: Double = 16_000
    public var samples: [Float]

    /// Capture position in the 16 kHz session timeline. Nil means contiguous synthetic input.
    public var startSample: Int64?
    /// Finalize pending words before the gate suspends input during a quiet interval.
    public var endsUtterance = false

    public init(samples: [Float], startSample: Int64? = nil) {
        self.startSample = startSample
        self.samples = samples
    }
}
