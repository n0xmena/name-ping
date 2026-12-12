import Foundation
import NamePingCore
import Testing
@testable import NamePingSpeech

private enum Fault: Error, CaseIterable { case format, start, results, earlyEnd }

private final class LaneProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var sends = 0
    private var closes = 0
    var counts: [Int] { lock.withLock { [sends, closes] } }

    func lane(_ fault: Fault?) -> AppleLane? {
        if fault == .format { return nil }
        let (events, feed) = AsyncStream.makeStream(of: Void.self)
        return AppleLane(start: {
            if fault == .start { throw Fault.start }
        }, send: { _ in
            self.lock.withLock { self.sends += 1 }
            feed.yield(())
        }, results: { output in
            for await _ in events {
                output.yield(.init(text: "Ananya", start: 0, end: 1, isFinal: true))
                if fault == .results { throw Fault.results }
                if fault == .earlyEnd { return }
            }
        }, finish: { _ in
            self.lock.withLock { self.closes += 1 }
            feed.finish()
        })
    }
}

@available(macOS 26, *)
@Test(arguments: Fault.allCases)
private func appleLaneFailureClosesInputsAndRecovers(_ fault: Fault) async throws {
    let english = Locale(identifier: "en_US")
    let hindi = Locale(identifier: "hi_IN")
    let sibling = LaneProbe(), failed = LaneProbe()
    let engine = AppleTranscriber(locales: [english, hindi]) { locale in
        locale == english ? sibling.lane(nil) : failed.lane(fault)
    }
    let (audio, input) = AsyncStream.makeStream(of: AudioChunk.self)
    let results = engine.start(audio: audio)
    input.yield(AudioChunk(samples: [1]))
    var received = 0
    do {
        for try await _ in results { received += 1 }
        Issue.record("Missing locale failure")
    } catch {
        #expect(error as? SpeechFailure == .appleLocale(hindi.identifier))
    }
    input.yield(AudioChunk(samples: [2]))
    input.finish()
    let streamed = fault == .results || fault == .earlyEnd
    #expect(failed.counts == [streamed ? 1 : 0, fault == .format ? 0 : 1])
    #expect(sibling.counts == [streamed ? 1 : 0, 1])
    if streamed { #expect(received >= 1) }

    let restored = LaneProbe()
    let retry = AppleTranscriber(locales: [hindi]) { _ in restored.lane(nil) }
    let fresh = AsyncStream<AudioChunk> { $0.yield(AudioChunk(samples: [1])); $0.finish() }
    var count = 0
    for try await _ in retry.start(audio: fresh) { count += 1 }
    #expect(count == 1 && restored.counts == [1, 1])
}
