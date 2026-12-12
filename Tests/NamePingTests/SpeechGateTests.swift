import Foundation
import Testing
import NamePingCore
@testable import NamePing
@testable import NamePingSpeech
import os

@Test func silentMinutesKeepOnlyPreRollThenReleaseSpeech() async throws {
    let gate = SpeechGate()
    let quiet = AudioChunk(samples: Array(repeating: 0, count: 320))
    for _ in 0..<9000 { gate.feed(quiet) }
    #expect(gate.started == 0 && gate.retainedSamples <= 4800)
    gate.feed(AudioChunk(samples: Array(repeating: 0.0005, count: 320)))
    gate.feed(AudioChunk(samples: Array(repeating: 0.004, count: 320)))
    for _ in 0..<15000 { gate.feed(quiet) }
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

private final class CountingDecoder: WhisperDecoding {
    let loads = OSAllocatedUnfairLock(initialState: 0)
    let frees = OSAllocatedUnfairLock(initialState: 0)
    let windows = OSAllocatedUnfairLock(initialState: 0)
    func free() { frees.withLock { $0 += 1 } }
    func transcribe(_ samples: [Float], languages: [Language]) async -> [WhisperContext.Segment]? {
        windows.withLock { $0 += 1 }
        return []
    }
}

@Test func conversationPausesKeepOneWhisperContextUntilFiveQuietMinutes() async throws {
    let decoder = CountingDecoder()
    let engine = WhisperTranscriber(options: .init()) {
        decoder.loads.withLock { $0 += 1 }
        return decoder
    }
    let gate = SpeechGate()
    let silence = AudioChunk(samples: Array(repeating: 0, count: 320))
    for _ in 0..<10 {
        gate.feed(AudioChunk(samples: Array(repeating: 0.1, count: 320)))
        for _ in 0..<150 { gate.feed(silence) }
        #expect(gate.active)
    }
    #expect(gate.started == 1)
    for _ in 150..<15000 { gate.feed(silence) }
    #expect(!gate.active)
    gate.finish()
    let pipeline = MentionPipeline(matcher: NameMatcher(profile: NameProfile(displayName: "Ananya")))
    for await burst in gate.bursts {
        try await pipeline.run(transcriber: engine, audio: burst.audio) { _ in }
    }
    engine.stop()
    #expect(decoder.loads.withLock { $0 } == 1)
    #expect(decoder.windows.withLock { $0 } == 10)
    #expect(decoder.frees.withLock { $0 } == 1)
}
