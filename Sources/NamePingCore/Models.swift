import Foundation

/// The user's name and the variants (nicknames, spellings) to listen for.
public struct NameProfile: Codable, Equatable, Sendable {
    public var displayName: String
    public var variants: [String]

    public init(displayName: String, variants: [String] = []) {
        self.displayName = displayName
        self.variants = variants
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

    public init(text: String, start: TimeInterval, end: TimeInterval, isFinal: Bool) {
        self.text = text
        self.start = start
        self.end = end
        self.isFinal = isFinal
    }
}

/// One alert-worthy mention of the user's name.
public struct MentionEvent: Equatable, Sendable {
    public var matchedVariant: String
    public var snippet: String
    public var at: Date

    public init(matchedVariant: String, snippet: String, at: Date) {
        self.matchedVariant = matchedVariant
        self.snippet = snippet
        self.at = at
    }
}

/// 16 kHz mono Float32 samples.
public struct AudioChunk: Sendable {
    public static let sampleRate: Double = 16_000
    public var samples: [Float]

    public init(samples: [Float]) {
        self.samples = samples
    }
}
