import Foundation
import Testing
@testable import NamePingCore

private let profile = NameProfile(displayName: "Sayantan", variants: ["Sayan", "Shayantan"])
private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

private func seg(_ text: String, _ start: TimeInterval, _ end: TimeInterval, final: Bool = true) -> TranscriptSegment {
    TranscriptSegment(text: text, start: start, end: end, isFinal: final)
}

@Suite struct NameMatcherMatchTests {
    let matcher = NameMatcher(profile: profile)

    @Test func exactMatch() throws {
        let m = try #require(matcher.match(in: "can sayantan share his screen"))
        #expect(m.variant == "Sayantan")
        #expect(!m.isFuzzy)
        #expect(m.wordRange == 1..<2)
    }

    @Test func caseAndDiacriticInsensitive() {
        #expect(matcher.match(in: "SAYANTAN, are you there?")?.variant == "Sayantan")
        #expect(matcher.match(in: "Thanks, Sayantán.")?.variant == "Sayantan")
        #expect(matcher.match(in: "that was sayantan's point")?.variant == "Sayantan")
    }

    @Test func variantMatch() {
        #expect(matcher.match(in: "hey sayan quick question")?.variant == "Sayan")
        #expect(matcher.match(in: "over to Shayantan")?.variant == "Shayantan")
    }

    @Test func multiWordVariant() {
        let m = NameMatcher(profile: NameProfile(displayName: "Mary Ann"))
        #expect(m.match(in: "mary ann, can you hear us")?.variant == "Mary Ann")
        #expect(m.match(in: "mary said ann is out") == nil)
    }

    @Test func fuzzyMishearing() throws {
        let m = try #require(matcher.match(in: "sayanton can you hear us"))
        #expect(m.variant == "Sayantan")
        #expect(m.isFuzzy)
        #expect(matcher.match(in: "I think saiyantan knows")?.variant == "Sayantan")
    }

    @Test func noFalseHitOnSubstringsOrLongerWords() {
        #expect(matcher.match(in: "Sayantani joined the call") == nil)
        #expect(matcher.match(in: "I wrote an essay about it") == nil)
        #expect(matcher.match(in: "let me say anything") == nil)
        let short = NameMatcher(profile: NameProfile(displayName: "Say"))
        #expect(short.match(in: "I wrote an essay") == nil)
        #expect(short.match(in: "what did you say") != nil)
    }

    @Test func nameSplitIntoTwoWords() throws {
        // Apple Speech heard "Sayantan" as "say Anton" in the end-to-end check.
        let m = try #require(matcher.match(in: "Hey, say Anton, can you share your screen?"))
        #expect(m.variant == "Sayantan")
        #expect(m.wordRange == 1..<3)
        #expect(matcher.match(in: "hey saya ntan") != nil)
        // Short names are never assembled from ordinary words.
        #expect(matcher.match(in: "I'd say an hour") == nil)
        #expect(matcher.match(in: "say and then") == nil)
    }

    @Test func shortNamesDoNotFuzzyMatch() {
        let m = NameMatcher(profile: NameProfile(displayName: "Ann"))
        #expect(m.match(in: "planning with Anna") == nil)
        #expect(m.match(in: "and then") == nil)
    }

    @Test func emptyProfileNeverMatches() {
        let m = NameMatcher(profile: NameProfile(displayName: "  ", variants: [""]))
        #expect(m.match(in: "anything at all") == nil)
    }
}

@Suite struct NameMatcherStatefulTests {
    @Test func partialToFinalFiresOnce() throws {
        let m = Harness(NameMatcher(profile: profile, cooldown: 0))
        #expect(m.process(seg("hey", 1.0, 1.4, final: false), now: t0) == nil)
        let event = try #require(m.process(seg("hey sayan", 1.0, 2.0, final: false), now: t0))
        #expect(event.matchedVariant == "Sayan")
        #expect(m.process(seg("hey sayantan can", 1.0, 2.6, final: false), now: t0 + 1) == nil)
        #expect(m.process(seg("hey sayantan can you share", 1.1, 3.0), now: t0 + 2) == nil)
        // Repeating the name inside the same utterance does not re-fire.
        #expect(m.process(seg("sayantan sayantan", 2.5, 3.5), now: t0 + 3) == nil)
        // A new utterance fires again (cooldown disabled).
        #expect(m.process(seg("thanks sayantan", 4.0, 5.0), now: t0 + 4) != nil)
    }

    @Test func cooldownSuppressesThenExpires() {
        let m = Harness(NameMatcher(profile: profile)) // default 20 s
        #expect(m.cooldown == 20)
        #expect(m.process(seg("sayantan?", 0, 1), now: t0) != nil)
        #expect(m.process(seg("sayantan, hello?", 10, 11), now: t0 + 10) == nil)
        #expect(m.process(seg("sayantan are you there", 25, 26), now: t0 + 25) != nil)
    }

    @Test func cooldownIsConfigurable() {
        let m = Harness(NameMatcher(profile: profile, cooldown: 5))
        #expect(m.process(seg("sayantan?", 0, 1), now: t0) != nil)
        #expect(m.process(seg("sayantan!", 10, 11), now: t0 + 10) != nil)
        m.cooldown = 60
        #expect(m.process(seg("sayantan!!", 20, 21), now: t0 + 20) == nil)
    }

    @Test func snippetHasContextAndEllipses() throws {
        let m = Harness(NameMatcher(profile: profile))
        let text = "one two three four five six, seven Sayantan can you share your screen please now"
        let event = try #require(m.process(seg(text, 0, 5), now: t0))
        #expect(event.snippet == "…two three four five six, seven Sayantan can you share your…")
        #expect(event.heard == "Sayantan")
        #expect(event.at == t0)
        let split = try #require(m.process(seg("Hey, say Anton, can you share your screen?", 30, 32), now: t0 + 30))
        #expect(split.heard == "say Anton")
        #expect(split.snippet == "…Hey, say Anton, can you share your…")
    }

    @Test func profileUpdateKeepsCooldown() {
        let m = Harness(NameMatcher(profile: profile))
        #expect(m.process(seg("sayantan", 0, 1), now: t0) != nil)
        m.update(profile: NameProfile(displayName: "Priya"))
        #expect(m.process(seg("priya", 5, 6), now: t0 + 5) == nil)
        #expect(m.process(seg("sayantan", 30, 31), now: t0 + 30) == nil)
        #expect(m.process(seg("priya", 30, 31), now: t0 + 31) != nil)
    }
}

@Suite struct NameProfileTests {
    @Test func allNamesTrimsAndDedupes() {
        let p = NameProfile(displayName: " Sayantan ", variants: ["sayantan", "", "Sayan", "SAYAN"])
        #expect(p.allNames == ["Sayantan", "Sayan"])
    }

    @Test func persistsAsJSONInUserDefaults() throws {
        let defaults = InMemoryDefaults()
        #expect(NameProfile.load(from: defaults) == nil)
        profile.save(to: defaults)
        #expect(defaults.data(forKey: NameProfile.defaultsKey) != nil)
        #expect(NameProfile.load(from: defaults) == profile)
    }
}

/// Reference wrapper so mutating `process` can be called inside `#expect` / `#require`.
private final class Harness {
    var matcher: NameMatcher
    init(_ matcher: NameMatcher) { self.matcher = matcher }
    var cooldown: TimeInterval {
        get { matcher.cooldown }
        set { matcher.cooldown = newValue }
    }
    func process(_ segment: TranscriptSegment, now: Date) -> MentionEvent? { matcher.process(segment, now: now) }
    func update(profile: NameProfile) { matcher.update(profile: profile) }
}

@Suite struct MultiScriptTests {
    let matcher = NameMatcher(profile: NameProfile(
        displayName: "Sayantan", variants: ["सायन्तन", "সায়ন্তন"], languages: [.english, .hindi, .bengali]
    ))

    @Test func devanagariVariant() throws {
        let m = try #require(matcher.match(in: "सायन्तन, क्या आप अपनी स्क्रीन शेयर कर सकते हैं?"))
        #expect(m.variant == "सायन्तन")
        #expect(!m.isFuzzy)
    }

    @Test func devanagariAnusvaraSpellingMatchesFuzzily() throws {
        // Same name written with an anusvara instead of the न्त conjunct.
        let m = try #require(matcher.match(in: "सायंतन क्या आप सुन रहे हैं"))
        #expect(m.variant == "सायन्तन")
    }

    @Test func bengaliVariantInEitherNuktaForm() {
        // Precomposed য় (U+09DF) vs য + nukta: NFKC makes them equal.
        #expect(matcher.match(in: "সায়ন্তন, তুমি কি শুনতে পাচ্ছ?")?.variant == "সায়ন্তন")
        #expect(matcher.match(in: "সা\u{09DF}ন্তন, তুমি কি শুনতে পাচ্ছ?")?.variant == "সায়ন্তন")
    }

    @Test func noFalseHitsInIndicText() {
        #expect(matcher.match(in: "चलिए अगले विषय पर चलते हैं।") == nil)
        #expect(matcher.match(in: "চলো পরের বিষয়ে যাই।") == nil)
        // A longer word that contains the name is a different word.
        #expect(matcher.match(in: "सायन्तनी आज नहीं आई") == nil)
    }

    @Test func compatibilityFormsNormalize() {
        let m = NameMatcher(profile: NameProfile(displayName: "Sayantan"))
        #expect(m.match(in: "ＳＡＹＡＮＴＡＮ there?")?.variant == "Sayantan") // fullwidth
    }
}

@Suite struct SpeechSettingsTests {
    @Test func defaults() {
        let p = NameProfile(displayName: "A")
        #expect(p.engine == .apple)
        #expect(p.languages == [.english])
    }

    @Test func decodesMilestoneOneProfile() throws {
        let json = #"{"displayName":"Sayantan","variants":["Sayan"]}"#
        let p = try JSONDecoder().decode(NameProfile.self, from: Data(json.utf8))
        #expect(p == NameProfile(displayName: "Sayantan", variants: ["Sayan"]))
    }

    @Test func roundTripsEngineAndLanguages() throws {
        let p = NameProfile(displayName: "S", engine: .whisper, languages: [.hindi, .bengali])
        let decoded = try JSONDecoder().decode(NameProfile.self, from: JSONEncoder().encode(p))
        #expect(decoded == p)
        #expect(decoded.orderedLanguages == [.hindi, .bengali])
    }
}

/// UserDefaults that never touches disk (a real suite leaves a plist in ~/Library/Preferences).
private final class InMemoryDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]

    init() { super.init(suiteName: nil)! }

    override func object(forKey key: String) -> Any? { values[key] }
    override func data(forKey key: String) -> Data? { values[key] as? Data }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
}
