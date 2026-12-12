import Foundation
import Testing
import NamePingCore
@testable import NamePingSpeech

private final class SlowDecoder: WhisperDecoding, @unchecked Sendable {
    private let lock = NSLock()
    private var windows: [[Float]] = []
    var decoded: [[Float]] { lock.withLock { windows } }
    func free() {}

    func transcribe(_ samples: [Float], languages: [Language]) async -> [WhisperContext.Segment]? {
        let first = lock.withLock {
            windows.append(samples)
            return windows.count == 1
        }
        if first { try? await Task.sleep(for: .milliseconds(500)) }
        guard let i = samples.firstIndex(of: 3999), samples.contains(4001) else { return [] }
        let time = Double(i) / AudioChunk.sampleRate
        return [.init(text: "Ananya", start: time, end: time + 0.01)]
    }
}

@Test func whisperDrainsDuringLoadAndInference() async throws {
    let decoder = SlowDecoder()
    var options = WhisperTranscriber.Options()
    options.step = 0.25
    options.window = 0.5
    let engine = WhisperTranscriber(options: options) {
        try? await Task.sleep(for: .milliseconds(500))
        return decoder
    }
    let (audio, feed) = AsyncStream.makeStream(of: AudioChunk.self, bufferingPolicy: .bufferingNewest(64))
    let results = engine.start(audio: audio)
    let clock = ContinuousClock()
    let start = clock.now
    for i in 0..<375 {
        try? await clock.sleep(until: start + .seconds(Double(i * 128) / 48_000))
        let range = (i * 128 / 3)..<((i + 1) * 128 / 3)
        if case .dropped = feed.yield(AudioChunk(samples: range.map(Float.init), startSample: Int64(range.lowerBound))) {
            Issue.record("Live audio evicted")
        }
    }
    feed.finish()
    var times: [Double] = []
    for try await segment in results { times.append(segment.start) }
    #expect(times == [3999.0 / 16000])
    let windows = decoder.decoded
    #expect(windows.count == 4)
    for (i, window) in windows.enumerated() {
        let range = max(0, i - 1) * 4000..<(i + 1) * 4000
        #expect(window == range.map(Float.init))
    }
}

@Test func whisperOverflowAndCaptureGapsKeepAbsoluteTime() async {
    let (audio, feed) = AsyncStream.makeStream(of: AudioChunk.self)
    let (drops, report) = AsyncStream.makeStream(of: Void.self)
    let queue = WhisperWindows(audio: audio, step: 4, overlap: 2, capacity: 8) { report.yield(()) }
    for i in [0, 4, 8, 24] {
        feed.yield(AudioChunk(samples: (i..<(i + 4)).map(Float.init), startSample: Int64(i)))
    }
    feed.finish()
    await queue.producer.value
    report.finish()
    var dropped = 0
    for await _ in drops { dropped += 1 }
    var retained: [WhisperWindows.Window] = []
    for await window in queue.stream { retained.append(window) }
    #expect(dropped == 2)
    #expect(retained.map(\.start) == [6, 24])
    #expect(retained.last?.samples == [24, 25, 26, 27])
}

@Test func whisperLoadFailureReachesPipeline() async {
    let engine = WhisperTranscriber(options: .init()) { nil }
    let pipeline = MentionPipeline(matcher: NameMatcher(profile: NameProfile(displayName: "Ananya")))
    await #expect(throws: SpeechFailure.whisperLoad) {
        try await pipeline.run(transcriber: engine, audio: AsyncStream { _ in }) { _ in }
    }
}

@Test func shortSpeechSurvivesSurroundingSilence() {
    var samples = [Float](repeating: 0, count: 40_000)
    #expect(!WhisperTranscriber.containsSpeech(samples, threshold: 0.003))
    samples.replaceSubrange(4800..<5120, with: repeatElement(0.004, count: 320))
    #expect(WhisperTranscriber.containsSpeech(samples, threshold: 0.003))
}

@Test func whisperOverflowReportsDegradedRecognitionDuringLoad() async {
    let engine = WhisperTranscriber(options: .init()) {
        try? await Task.sleep(for: .seconds(5))
        return nil
    }
    let (audio, feed) = AsyncStream.makeStream(of: AudioChunk.self)
    let results = engine.start(audio: audio)
    feed.yield(AudioChunk(samples: Array(repeating: 0.1, count: 33 * 16000)))
    await #expect(throws: SpeechFailure.degraded) {
        for try await _ in results {}
    }
    feed.finish()
    engine.stop()
}
