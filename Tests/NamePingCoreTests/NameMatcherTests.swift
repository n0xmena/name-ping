import Foundation
import Testing
@testable import NamePingCore

private let profile = NameProfile(displayName: "Ananya", variants: ["Anu", "Anannya"])
private let t0 = Date(timeIntervalSinceReferenceDate: 1_000_000)

private func seg(_ text: String, _ start: TimeInterval, _ end: TimeInterval, final: Bool = true) -> TranscriptSegment {
    TranscriptSegment(text: text, start: start, end: end, isFinal: final)
}

@Suite struct NameMatcherMatchTests {
    let matcher = NameMatcher(profile: profile)

    @Test func exactMatch() throws {
        let m = try #require(matcher.match(in: "can ananya share her screen"))
        #expect(m.variant == "Ananya")
        #expect(!m.isFuzzy)
        #expect(m.wordRange == 1..<2)
    }

    @Test func caseAndDiacriticInsensitive() {
        #expect(matcher.match(in: "ANANYA, are you there?")?.variant == "Ananya")
        #expect(matcher.match(in: "Thanks, Ananyá.")?.variant == "Ananya")
        #expect(matcher.match(in: "that was ananya's point")?.variant == "Ananya")
    }

    @Test func variantMatch() {
        #expect(matcher.match(in: "hey anu quick question")?.variant == "Anu")
        #expect(matcher.match(in: "over to Anannya")?.variant == "Anannya")
    }

    @Test func multiWordVariant() {
        let m = NameMatcher(profile: NameProfile(displayName: "Mary Ann"))
        #expect(m.match(in: "mary ann, can you hear us")?.variant == "Mary Ann")
        #expect(m.match(in: "mary said ann is out") == nil)
    }

    @Test func fuzzyMishearing() throws {
        let m = try #require(matcher.match(in: "ananyo can you hear us"))
        #expect(m.variant == "Ananya")
        #expect(m.isFuzzy)
        #expect(matcher.match(in: "I think anaanya knows")?.variant == "Ananya")
    }

    @Test func noFalseHitOnSubstringsOrLongerWords() {
        // A longer name that contains the name is a different person.
        #expect(matcher.match(in: "Ananyaa joined the call") == nil)
        #expect(matcher.match(in: "I wrote the manual in January") == nil)
        #expect(matcher.match(in: "a nanny arrived") == nil)
        let short = NameMatcher(profile: NameProfile(displayName: "Anu"))
        #expect(short.match(in: "I wrote the manual") == nil)
        #expect(short.match(in: "what do you think, anu") != nil)
    }

    @Test func nameSplitIntoTwoWords() throws {
        // Engines split unfamiliar names into common words, e.g. "an Anya" for "Ananya".
        let m = try #require(matcher.match(in: "Hey, an Anya, can you share your screen?"))
        #expect(m.variant == "Ananya")
        #expect(m.wordRange == 1..<3)
        #expect(matcher.match(in: "hey anan ya") != nil)
        // Short names are never assembled from ordinary words ("a nu" → "Anu").
        #expect(matcher.match(in: "is that a nu or a mu") == nil)
        #expect(matcher.match(in: "an annual plan") == nil)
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
        let event = try #require(m.process(seg("hey anu please", 1.0, 2.0, final: false), now: t0))
        #expect(event.matchedVariant == "Anu")
        #expect(m.process(seg("hey ananya can", 1.0, 2.6, final: false), now: t0 + 1) == nil)
        #expect(m.process(seg("hey ananya can you share", 1.1, 3.0), now: t0 + 2) == nil)
        // Repeating the name inside the same utterance does not re-fire.
        #expect(m.process(seg("ananya ananya", 2.5, 3.5), now: t0 + 3) == nil)
        // A new utterance fires again (cooldown disabled).
        #expect(m.process(seg("thanks ananya", 4.0, 5.0), now: t0 + 4) != nil)
    }

    @Test func cooldownSuppressesThenExpires() {
        let m = Harness(NameMatcher(profile: profile)) // default 20 s
        #expect(m.cooldown == 20)
        #expect(m.process(seg("ananya?", 0, 1), now: t0) != nil)
        #expect(m.process(seg("ananya, hello?", 10, 11), now: t0 + 10) == nil)
        #expect(m.process(seg("ananya are you there", 25, 26), now: t0 + 25) != nil)
    }

    @Test func cooldownIsConfigurable() {
        let m = Harness(NameMatcher(profile: profile, cooldown: 5))
        #expect(m.process(seg("ananya?", 0, 1), now: t0) != nil)
        #expect(m.process(seg("ananya!", 10, 11), now: t0 + 10) != nil)
        m.cooldown = 60
        #expect(m.process(seg("ananya!!", 20, 21), now: t0 + 20) == nil)
    }

    @Test func snippetHasContextAndEllipses() throws {
        let m = Harness(NameMatcher(profile: profile))
        let text = "one two three four five six, seven Ananya can you share your screen please now"
        let event = try #require(m.process(seg(text, 0, 5), now: t0))
        #expect(event.snippet == "…two three four five six, seven Ananya can you share your…")
        #expect(event.heard == "Ananya")
        #expect(event.at == t0)
        let split = try #require(m.process(seg("Hey, an Anya, can you share your screen?", 30, 32), now: t0 + 30))
        #expect(split.heard == "an Anya")
        #expect(split.snippet == "…Hey, an Anya, can you share your…")
    }

    @Test func profileUpdateKeepsOnlyMatchingVariantCooldown() {
        let m = Harness(NameMatcher(profile: profile))
        #expect(m.process(seg("ananya", 0, 1), now: t0) != nil)
        m.update(profile: NameProfile(displayName: "Priya"))
        #expect(m.process(seg("priya", 5, 6), now: t0 + 5) != nil)
        m.update(profile: NameProfile(displayName: "PRIYA"))
        #expect(m.process(seg("Priya", 9, 10), now: t0 + 9) == nil)
        #expect(m.process(seg("ananya", 30, 31), now: t0 + 30) == nil)
        #expect(m.process(seg("priya", 30, 31), now: t0 + 31) != nil)
    }
}

@Suite struct NameProfileTests {
    @Test func allNamesTrimsAndDedupes() {
        let p = NameProfile(displayName: " Ananya ", variants: ["ananya", "", "Anu", "ANU"])
        #expect(p.allNames == ["Ananya", "Anu"])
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
        displayName: "Ananya", variants: ["अनन्या", "অনন্যা"], languages: [.english, .hindi, .bengali]
    ))
    /// अनन्या / অনন্যা are only 5 scalars (below `minFuzzyLength`) and have no য়, so the spelling
    /// edge cases below use a second example name that has both.
    let priyanka = NameMatcher(profile: NameProfile(
        displayName: "Priyanka", variants: ["प्रियङ्का", "প্রি\u{09AF}\u{09BC}াঙ্কা"], languages: [.hindi, .bengali]
    ))

    @Test func devanagariVariant() throws {
        let m = try #require(matcher.match(in: "अनन्या, क्या आप अपनी स्क्रीन शेयर कर सकते हैं?"))
        #expect(m.variant == "अनन्या")
        #expect(!m.isFuzzy)
    }

    @Test func bengaliVariant() {
        #expect(matcher.match(in: "অনন্যা, তুমি কি শুনতে পাচ্ছ?")?.variant == "অনন্যা")
    }

    @Test func devanagariAnusvaraSpellingMatchesExactly() throws {
        // Same name written with an anusvara instead of the ङ्क conjunct.
        let m = try #require(priyanka.match(in: "प्रियंका क्या आप सुन रहे हैं"))
        #expect(m.variant == "प्रियङ्का")
        #expect(!m.isFuzzy)
    }

    @Test func bengaliVariantInEitherNuktaForm() {
        // Precomposed য় (U+09DF) vs য + nukta: NFKC makes them equal.
        let variant = "প্রি\u{09AF}\u{09BC}াঙ্কা"
        #expect(priyanka.match(in: "প্রি\u{09AF}\u{09BC}াঙ্কা, তুমি কি শুনতে পাচ্ছ?")?.variant == variant)
        #expect(priyanka.match(in: "প্রি\u{09DF}াঙ্কা, তুমি কি শুনতে পাচ্ছ?")?.variant == variant)
    }

    @Test func noFalseHitsInIndicText() {
        #expect(matcher.match(in: "चलिए अगले विषय पर चलते हैं।") == nil)
        #expect(matcher.match(in: "চলো পরের বিষয়ে যাই।") == nil)
        // A longer name that contains the name is a different person.
        #expect(matcher.match(in: "अनन्याश्री आज नहीं आई") == nil)
    }

    @Test func compatibilityFormsNormalize() {
        let m = NameMatcher(profile: NameProfile(displayName: "Ananya"))
        #expect(m.match(in: "ＡＮＡＮＹＡ there?")?.variant == "Ananya") // fullwidth
    }
}

@Suite struct SpeechSettingsTests {
    @Test func defaults() {
        let p = NameProfile(displayName: "A")
        #expect(p.engine == .apple)
        #expect(p.languages == [.english])
    }

    @Test func decodesMilestoneOneProfile() throws {
        let json = #"{"displayName":"Ananya","variants":["Anu"]}"#
        let p = try JSONDecoder().decode(NameProfile.self, from: Data(json.utf8))
        #expect(p == NameProfile(displayName: "Ananya", variants: ["Anu"]))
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

@Test func splitNamesRequireContiguousFinalsInOneLane() {
    for (name, left, right, heard) in [("Mary Ann", "please ask Mary", "Ann to join", "Mary Ann"),
                                       ("Ananya", "please ask an", "Anya to join", "an Anya")] {
        for (start, lane, expected) in [(1.0, "en", true), (4.0, "en", false), (0.5, "en", false), (1.0, "hi", false)] {
            let m = Harness(NameMatcher(profile: NameProfile(displayName: name), cooldown: 0))
            var first = seg(left, 0, 1)
            first.lane = "en"
            var second = seg(right, start, start + 1)
            second.lane = lane
            #expect(m.process(first, now: t0) == nil)
            #expect(m.process(second, now: t0 + 1)?.heard == (expected ? heard : nil))
            #expect(m.process(second, now: t0 + 2) == nil)
            m.matcher.beginSession()
            #expect(m.process(second, now: t0 + 3) == nil)
        }
    }
}

@Test func overlappingWindowsKeepIndependentOccurrences() {
    for cooldown in [0.0, 20.0] {
        let m = Harness(NameMatcher(profile: profile, cooldown: cooldown))
        var fired: [Double] = []
        for time in [1.0, 4.0, 24.0] {
            for final in [false, true] {
                let start = max(0, time - (final ? 2 : 3))
                var segment = seg("Ananya here", start, start + 5, final: final)
                segment.wordTimes = [time...(time + 0.4), (time + 0.5)...(time + 1)]
                if m.process(segment, now: t0 + time) != nil { fired.append(time) }
            }
        }
        #expect(fired == (cooldown == 0 ? [1, 4, 24] : [1, 24]))
    }
    let m = Harness(NameMatcher(profile: profile))
    let fired = stride(from: 0.0, through: 30, by: 2.5).filter {
        m.process(seg("Ananya", $0, $0 + 5), now: t0 + $0) != nil
    }
    #expect(fired == [0, 20])
}

@Test func cooldownFollowsVariantButRevisionsShareOccurrence() {
    let m = Harness(NameMatcher(profile: profile))
    #expect(m.process(seg("Ananya", 0, 1), now: t0) != nil)
    #expect(m.process(seg("Anu here", 10, 11, final: false), now: t0 + 10) != nil)
    #expect(m.process(seg("ANU", 14, 15), now: t0 + 14) == nil)
    #expect(m.process(seg("Ananya here", 10, 11.5), now: t0 + 21) == nil)
}

@Test func volatileTrailingNameWaitsForBoundaryOrFinal() {
    let m = Harness(NameMatcher(profile: NameProfile(displayName: "Ann")))
    #expect(m.process(seg("can Ann", 0, 1, final: false), now: t0) == nil)
    #expect(m.process(seg("can Anna", 0, 1), now: t0) == nil)
    #expect(m.process(seg("can Ann", 2, 3, final: false), now: t0 + 2) == nil)
    #expect(m.process(seg("can Ann speak", 2, 4, final: false), now: t0 + 3) != nil)
    #expect(m.process(seg("can Ann speak", 2, 4), now: t0 + 4) == nil)
    #expect(m.process(seg("Ann", 30, 31, final: false), now: t0 + 30) == nil)
    #expect(m.process(seg("Ann", 30, 31), now: t0 + 31) != nil)
}

@Test func automaticJoinRequiresExactSpelling() {
    let martin = NameMatcher(profile: NameProfile(displayName: "Martin"))
    #expect(martin.match(in: "Can you take part in this discussion") == nil)
    let matcher = NameMatcher(profile: profile)
    #expect(matcher.match(in: "an Anya")?.variant == "Ananya")
    #expect(matcher.match(in: "ananyo")?.isFuzzy == true)
}

@Test func indicJoinControlsAndHomorganicNasals() {
    for (name, spelling) in [("अनन्या", "अनन्\u{200D}या"), ("অনন্যা", "অনন্\u{200C}যা"),
                             ("अंकित", "अङ्कित"), ("অঙ্কিত", "অংকিত")] {
        let matcher = NameMatcher(profile: NameProfile(displayName: name))
        #expect(matcher.match(in: spelling)?.isFuzzy == false)
    }
    for (name, other) in [("अंकित", "अंकुट"), ("अंकित", "अन्कित"), ("অঙ্কিত", "অংকুত"), ("অঙ্কিত", "অন্কিত")] {
        #expect(NameMatcher(profile: NameProfile(displayName: name)).match(in: other) == nil)
    }
}
