import Foundation
import Testing
import NamePingCore
@testable import NamePing

@Test func silentMinutesKeepOnlyPreRollThenReleaseSpeech() async throws {
    let gate = SpeechGate()
    let quiet = AudioChunk(samples: Array(repeating: 0, count: 320))
    for _ in 0..<9000 { gate.feed(quiet) }
    #expect(gate.started == 0 && gate.retainedSamples <= 4800)
    gate.feed(AudioChunk(samples: Array(repeating: 0.0005, count: 320)))
    gate.feed(AudioChunk(samples: Array(repeating: 0.004, count: 320)))
    for _ in 0..<9000 { gate.feed(quiet) }
    #expect(gate.started == 1 && !gate.active && gate.retainedSamples <= 4800)
    gate.finish()
    var submissions = 0
    var sessions = 0
    for await burst in gate.bursts {
        sessions += 1
        let (audio, feed) = AsyncStream.makeStream(of: AudioChunk.self)
        var samples: [Float] = []
        for await chunk in burst.audio {
            feed.yield(chunk)
            samples += chunk.samples
            submissions += 1
        }
        feed.finish()
        #expect(burst.ended)
        #expect(samples[4480] == 0.0005 && samples[4800] == 0.004)
        let script = samples[4480] > 0 && samples[4800] > 0
            ? [TranscriptSegment(text: "Ananya", start: 0, end: 1, isFinal: true)] : []
        let pipeline = MentionPipeline(matcher: NameMatcher(profile: NameProfile(displayName: "Ananya")))
        let (events, output) = AsyncStream.makeStream(of: MentionEvent.self)
        let engine = FakeTranscriber(script: script)
        try await pipeline.run(transcriber: engine, audio: audio) {
            output.yield($0)
        }
        #expect(engine.chunksReceived == submissions)
        output.finish()
        var count = 0
        for await _ in events { count += 1 }
        #expect(count == 1)
    }
    #expect(sessions == 1 && submissions == 116)
}
