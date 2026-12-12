import Foundation

/// Finds the user's name in transcript text and decides when a mention should alert.
///
/// - `match(in:)` is pure: Unicode-normalized (NFKC, case/diacritic fold), whole-word match of any
///   variant in any script (Latin, Devanagari, Bengali, …), then a light fuzzy match (normalized
///   edit distance over Unicode scalars) for mishearings.
/// - `process(_:now:)` adds dedupe (one alert per utterance, including partial → final
///   updates, identified by overlapping time ranges) and a cooldown window.
public struct NameMatcher: Sendable {
    public struct Match: Equatable, Sendable {
        public var variant: String
        /// Range of word indices in the text that matched.
        public var wordRange: Range<Int>
        public var isFuzzy: Bool
    }

    public private(set) var profile: NameProfile
    public var cooldown: TimeInterval
    /// Maximum edit distance divided by the longer string's length.
    public var fuzzyThreshold: Double
    /// Variants shorter than this (in Unicode scalars) only match exactly.
    public var minFuzzyLength: Int

    private var variants: [(name: String, words: [String])] = []
    private var lastFiredAt: [String: Date] = [:]
    private var tails: [String: (text: String, end: TimeInterval)] = [:]
    private var handledRanges: [ClosedRange<TimeInterval>] = []

    public init(
        profile: NameProfile,
        cooldown: TimeInterval = 20,
        fuzzyThreshold: Double = 0.2,
        minFuzzyLength: Int = 6
    ) {
        self.profile = profile
        self.cooldown = cooldown
        self.fuzzyThreshold = fuzzyThreshold
        self.minFuzzyLength = minFuzzyLength
        self.variants = Self.prepare(profile)
    }

    /// Change the name profile while keeping dedupe and cooldown state.
    public mutating func update(profile: NameProfile) {
        self.profile = profile
        self.variants = Self.prepare(profile)
    }

    // A new transcriber starts at sample zero. The wall-clock cooldown remains valid.
    mutating func beginSession() {
        handledRanges.removeAll()
        tails.removeAll()
    }

    /// Preserve any settings changes that arrived while the event was in flight.
    mutating func commitRecognition(from candidate: Self) {
        lastFiredAt = candidate.lastFiredAt
        handledRanges = candidate.handledRanges
        tails = candidate.tails
    }

    // MARK: Stateful

    public mutating func process(_ segment: TranscriptSegment, now: Date) -> MentionEvent? {
        guard case let .alert(event) = occurrence(segment, now: now) else { return nil }
        return event
    }

    enum Occurrence { case alert(MentionEvent), suppressed }

    mutating func occurrence(_ segment: TranscriptSegment, now: Date) -> Occurrence? {
        var text = segment.text
        var candidate = match(in: text)
        if segment.isFinal {
            let prior = tails[segment.lane]
            let words = Self.words(in: text)
            let limit = min(6, variants.map { $0.words.count }.max() ?? 1)
            if let first = words.suffix(limit).first {
                tails[segment.lane] = (String(text[first.startIndex...]), segment.end)
            } else {
                tails[segment.lane] = nil
            }
            if candidate == nil, let prior, (0...0.5).contains(segment.start - prior.end) {
                let joined = prior.text + " " + text
                let boundary = Self.words(in: prior.text).count
                if let cross = match(in: joined), cross.wordRange.lowerBound < boundary,
                   cross.wordRange.upperBound > boundary {
                    text = joined
                    candidate = cross
                }
            }
        }
        guard let match = candidate else { return nil }

        let words = Self.words(in: text)
        guard segment.isFinal || match.wordRange.upperBound < words.count else { return nil }
        let range: ClosedRange<TimeInterval>
        if segment.wordTimes.count == words.count {
            let times = segment.wordTimes[match.wordRange]
            range = times.map(\.lowerBound).min()!...times.map(\.upperBound).max()!
        } else {
            // Whisper supplies segment times. Anchor long windows at the matching word,
            // and cap the revision span so overlapping windows cannot chain indefinitely.
            let duration = max(0, segment.end - segment.start)
            let offset = duration > 2 ? duration * Double(match.wordRange.lowerBound) / Double(words.count) : 0
            let start = segment.start + offset
            range = start...(start + min(2, duration - offset))
        }
        if let index = handledRanges.firstIndex(where: { Self.overlaps($0, range) }) {
            let anchor = handledRanges[index].lowerBound
            if abs(range.lowerBound - anchor) <= 0.15 {
                let end = min(anchor + 2, max(handledRanges[index].upperBound, range.upperBound))
                handledRanges[index] = anchor...end
            }
            return nil
        }
        handledRanges.append(range)
        if handledRanges.count > 32 { handledRanges.removeFirst() }

        let key = Self.normalize(match.variant)
        if let last = lastFiredAt[key], now.timeIntervalSince(last) < cooldown { return .suppressed }
        lastFiredAt[key] = now

        let heard = text[words[match.wordRange.lowerBound].startIndex..<words[match.wordRange.upperBound - 1].endIndex]
        return .alert(MentionEvent(
            matchedVariant: match.variant,
            snippet: Self.snippet(text, words: words, around: match.wordRange),
            at: now,
            heard: String(heard)
        ))
    }

    // MARK: Pure

    public func match(in text: String) -> Match? {
        let words = Self.words(in: text).map { Self.normalize(String($0)) }
        guard !words.isEmpty else { return nil }

        for variant in variants {
            let n = variant.words.count
            guard n <= words.count else { continue }
            for i in 0...(words.count - n) where Array(words[i..<i + n]) == variant.words {
                return Match(variant: variant.name, wordRange: i..<i + n, isFuzzy: false)
            }
        }

        for variant in variants {
            let target = Array(variant.words.joined(separator: " ").unicodeScalars)
            let n = variant.words.count
            guard target.count >= minFuzzyLength, n <= words.count else { continue }
            for i in 0...(words.count - n) {
                let candidate = Array(words[i..<i + n].joined(separator: " ").unicodeScalars)
                if isMishearing(candidate, of: target) {
                    return Match(variant: variant.name, wordRange: i..<i + n, isFuzzy: true)
                }
            }
        }

        // Engines often split an unfamiliar name into common words ("an Anya" for "Ananya"):
        // compare one extra adjacent word, joined without spaces. Only for longer names, so short
        // ones can't be assembled from ordinary words ("a nu" → "Anu").
        for variant in variants {
            let target = Array(variant.words.joined().unicodeScalars)
            let n = variant.words.count + 1
            guard target.count >= minFuzzyLength, n <= words.count else { continue }
            for i in 0...(words.count - n) {
                let candidate = Array(words[i..<i + n].joined().unicodeScalars)
                if candidate == target {
                    return Match(variant: variant.name, wordRange: i..<i + n, isFuzzy: true)
                }
            }
        }
        return nil
    }

    private func isMishearing(_ candidate: [Unicode.Scalar], of target: [Unicode.Scalar]) -> Bool {
        // A different word that contains the name ("Ananyaa") is not a mishearing of it.
        if Self.contains(candidate, target) || Self.contains(target, candidate) { return false }
        let longest = max(candidate.count, target.count)
        guard abs(candidate.count - target.count) <= Int(Double(longest) * fuzzyThreshold) else { return false }
        let distance = Self.editDistance(candidate, target)
        return Double(distance) / Double(longest) <= fuzzyThreshold
    }

    // MARK: Helpers

    /// Canonicalize Indic conjuncts before folding away viramas and diacritics.
    public static func normalize(_ s: String) -> String {
        let source = s.precomposedStringWithCompatibilityMapping.unicodeScalars
        var letters: [Unicode.Scalar] = []
        for scalar in source {
            if scalar == "\u{200C}" || scalar == "\u{200D}",
               let previous = letters.last, viramas.contains(previous) { continue }
            letters.append(scalar)
        }
        var result = String.UnicodeScalarView()
        for (i, scalar) in letters.enumerated() where !viramas.contains(scalar) {
            if i + 2 < letters.count, let group = nasals[scalar],
               letters[i + 1] == group.virama, group.stops.unicodeScalars.contains(letters[i + 2]) {
                result.append(group.anusvara)
            } else {
                result.append(scalar)
            }
        }
        return String(result).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
    }

    private static let nasals: [Unicode.Scalar: (virama: Unicode.Scalar, stops: String, anusvara: Unicode.Scalar)] = [
        "ङ": ("\u{094D}", "कखगघ", "ं"), "ञ": ("\u{094D}", "चछजझ", "ं"), "ण": ("\u{094D}", "टठडढ", "ं"),
        "न": ("\u{094D}", "तथदध", "ं"), "म": ("\u{094D}", "पफबभ", "ं"),
        "ঙ": ("\u{09CD}", "কখগঘ", "ং"), "ঞ": ("\u{09CD}", "চছজঝ", "ং"), "ণ": ("\u{09CD}", "টঠডঢ", "ং"),
        "ন": ("\u{09CD}", "তথদধ", "ং"), "ম": ("\u{09CD}", "পফবভ", "ং"),
    ]

    private static let viramas: Set<Unicode.Scalar> = ["\u{094D}", "\u{09CD}"] // Devanagari, Bengali

    /// Words as runs of letters/digits; punctuation and apostrophes split words.
    static func words(in text: String) -> [Substring] {
        text.split { !($0.isLetter || $0.isNumber) }
    }

    static func contains<T: Equatable>(_ haystack: [T], _ needle: [T]) -> Bool {
        guard !needle.isEmpty, needle.count <= haystack.count else { return needle.isEmpty }
        return (0...(haystack.count - needle.count)).contains { haystack[$0..<$0 + needle.count].elementsEqual(needle) }
    }

    static func editDistance<T: Equatable>(_ a: [T], _ b: [T]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = previous
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// About 6 words before and 4 after the match, cut from the original text (punctuation kept),
    /// always wrapped in "…".
    static func snippet(_ text: String, words: [Substring], around range: Range<Int>, before: Int = 6, after: Int = 4) -> String {
        let lower = max(0, range.lowerBound - before)
        let upper = min(words.count, range.upperBound + after)
        return "…" + text[words[lower].startIndex..<words[upper - 1].endIndex] + "…"
    }

    private static func overlaps(_ a: ClosedRange<TimeInterval>, _ b: ClosedRange<TimeInterval>) -> Bool {
        a.lowerBound == b.lowerBound || (a.lowerBound < b.upperBound && b.lowerBound < a.upperBound)
    }

    private static func prepare(_ profile: NameProfile) -> [(name: String, words: [String])] {
        profile.allNames.compactMap { name in
            let words = words(in: name).map { normalize(String($0)) }
            return words.isEmpty ? nil : (name, words)
        }
    }
}
