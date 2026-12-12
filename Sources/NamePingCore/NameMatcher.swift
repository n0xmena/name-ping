import Foundation

/// Finds the user's name in transcript text and decides when a mention should alert.
///
/// - `match(in:)` is pure: case/diacritic-insensitive whole-word match of any variant,
///   then a light fuzzy match (normalized edit distance) for mishearings.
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
    /// Variants shorter than this (in characters) only match exactly.
    public var minFuzzyLength: Int

    private var variants: [(name: String, words: [String])] = []
    private var lastFiredAt: Date?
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

    // MARK: Stateful

    public mutating func process(_ segment: TranscriptSegment, now: Date) -> MentionEvent? {
        guard let match = match(in: segment.text) else { return nil }

        let range = segment.start...max(segment.start, segment.end)
        let alreadyHandled = handledRanges.contains { Self.overlaps($0, range) }
        handledRanges.append(range)
        if handledRanges.count > 32 { handledRanges.removeFirst(handledRanges.count - 32) }
        if alreadyHandled { return nil }

        if let last = lastFiredAt, now.timeIntervalSince(last) < cooldown { return nil }
        lastFiredAt = now

        let words = Self.words(in: segment.text)
        return MentionEvent(
            matchedVariant: match.variant,
            snippet: Self.snippet(words: words, around: match.wordRange),
            at: now
        )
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
            let target = variant.words.joined(separator: " ")
            let n = variant.words.count
            guard target.count >= minFuzzyLength, n <= words.count else { continue }
            for i in 0...(words.count - n) {
                let candidate = words[i..<i + n].joined(separator: " ")
                if isMishearing(candidate, of: target) {
                    return Match(variant: variant.name, wordRange: i..<i + n, isFuzzy: true)
                }
            }
        }
        return nil
    }

    private func isMishearing(_ candidate: String, of target: String) -> Bool {
        // A different word that contains the name ("Sayantani") is not a mishearing of it.
        if candidate.contains(target) || target.contains(candidate) { return false }
        let longest = max(candidate.count, target.count)
        guard abs(candidate.count - target.count) <= Int(Double(longest) * fuzzyThreshold) else { return false }
        let distance = Self.editDistance(Array(candidate), Array(target))
        return Double(distance) / Double(longest) <= fuzzyThreshold
    }

    // MARK: Helpers

    public static func normalize(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
    }

    /// Words as runs of letters/digits; punctuation and apostrophes split words.
    static func words(in text: String) -> [Substring] {
        text.split { !($0.isLetter || $0.isNumber) }
    }

    static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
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

    static func snippet(words: [Substring], around range: Range<Int>, context: Int = 5) -> String {
        let lower = max(0, range.lowerBound - context)
        let upper = min(words.count, range.upperBound + context)
        var text = words[lower..<upper].joined(separator: " ")
        if lower > 0 { text = "…" + text }
        if upper < words.count { text += "…" }
        return text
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
