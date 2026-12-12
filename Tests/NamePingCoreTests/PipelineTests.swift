import Foundation
import Testing
@testable import NamePingCore

private actor Recorder {
    var events: [MentionEvent] = []
    func record(_ e: MentionEvent) { events.append(e) }
}

@Suite struct PipelineTests {
    @Test func fakeTranscriberToMatcherRecordsMentions() async throws {
        let script = [
            TranscriptSegment(text: "okay so", start: 0, end: 0.5, isFinal: false),
            TranscriptSegment(text: "okay so anu", start: 0, end: 1.0, isFinal: false),
            TranscriptSegment(text: "okay so Ananya can you", start: 0, end: 1.6, isFinal: false),
            TranscriptSegment(text: "Okay so Ananya, can you share?", start: 0, end: 2.0, isFinal: true),
            TranscriptSegment(text: "I sent the manual to Ananyaa", start: 3, end: 5, isFinal: true),
            TranscriptSegment(text: "ananyo are you there", start: 30, end: 31, isFinal: true),
        ]
        let transcriber = FakeTranscriber(script: script)

        let (audio, feed) = AsyncStream.makeStream(of: AudioChunk.self)
        for _ in 0..<3 { feed.yield(AudioChunk(samples: Array(repeating: 0, count: 1_600))) }
        feed.finish()

        // Clock: the three matching segments of utterance one see t0; later ones t0 + 60 s so the last utterance is past the cooldown.
        let calls = Counter()
        let t0 = Date(timeIntervalSinceReferenceDate: 0)
        let pipeline = MentionPipeline(
            matcher: NameMatcher(profile: NameProfile(displayName: "Ananya", variants: ["Anu"])),
            clock: { calls.next() < 3 ? t0 : t0 + 60 }
        )
        let recorder = Recorder()
        try await pipeline.run(transcriber: transcriber, audio: audio) { await recorder.record($0) }

        let events = await recorder.events
        #expect(events.map(\.matchedVariant) == ["Ananya", "Ananya"])
        #expect(events.map(\.snippet) == ["…okay so Ananya can you…", "…ananyo are you there…"])
        #expect(events.map(\.heard) == ["Ananya", "ananyo"])
        #expect(events.map(\.at) == [t0, t0 + 60])
        #expect(transcriber.chunksReceived == 3)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { defer { value += 1 }; return value } }
}

@Test func repeatedSessionResetsAudioRanges() async throws {
    let calls = Counter()
    let origin = Date(timeIntervalSinceReferenceDate: 0)
    let pipeline = MentionPipeline(
        matcher: NameMatcher(profile: NameProfile(displayName: "Ananya")),
        clock: { calls.next() < 2 ? origin : origin + 60 }
    )
    let recorder = Recorder()
    for _ in 0..<2 {
        let script = [false, true].map {
            TranscriptSegment(text: "Ananya here", start: 0, end: 1, isFinal: $0)
        }
        try await pipeline.run(transcriber: FakeTranscriber(script: script), audio: AsyncStream { $0.finish() }) {
            await recorder.record($0)
        }
    }
    #expect(await recorder.events.map(\.at) == [origin, origin + 60])
}
