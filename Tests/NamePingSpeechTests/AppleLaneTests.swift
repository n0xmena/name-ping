import Foundation
import os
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

@Test(.timeLimit(.minutes(1))) func stalledLaneRestartsWithoutBlockingHealthyLane() async throws {
    let stalled = LaneProbe(), replacement = LaneProbe()
    let time = OSAllocatedUnfairLock(initialState: 0)
    let pending = LaneInput<Int>(now: { time.withLock { Double($0) / 50 } })
    var slow = try #require(stalled.lane(nil))
    slow.send = { chunk in try pending.send(Int(chunk.startSample!)) }
    let (changes, report) = AsyncStream.makeStream(of: Bool.self)
    let slot = LaneSlot(slow, onStall: { report.yield($0) }) { replacement.lane(nil) }
    let fast = LaneInput<Int64>()
    var consumer = fast.stream.makeAsyncIterator()
    let (results, output) = TranscriptStream.makeStream()
    let reader = Task { try await slot.results(output) }
    let chunk = AudioChunk(samples: Array(repeating: 0, count: 320))
    for i in 0..<9000 {
        var next = chunk
        next.startSample = Int64(i * 320)
        try fast.send(next.startSample!)
        #expect(await consumer.next() == next.startSample)
        time.withLock { $0 = i }
        try await slot.send(next)
        if i == 110 {
            while replacement.counts[0] == 0 {
                try await slot.send(next)
                await Task.yield()
            }
        }
    }
    try await slot.finish(false)
    try await reader.value
    output.finish()
    var recovered = 0
    for try await _ in results { recovered += 1 }
    report.finish()
    var stalledStates = [Bool]()
    for await state in changes { stalledStates.append(state) }
    #expect(stalledStates == [true, false])
    #expect(stalled.counts[1] == 1)
    #expect(recovered >= 8889)
    pending.finish()
    var positions: [Int] = []
    for await position in pending.stream { positions.append(position) }
    #expect(positions.count == 101 && positions.last == 100 * 320)
    #expect(throws: LaneInputError.terminated) { try pending.send(1) }
}

@Test func appleLaneDrainsFiveSecondStartupBacklogWithoutRestart() async throws {
    let queue = LaneInput<Int>()
    var lane = try #require(LaneProbe().lane(nil))
    lane.send = { try queue.send(Int($0.startSample!)) }
    let slot = LaneSlot(lane, onStall: { _ in Issue.record("Unexpected stall") }) {
        Issue.record("Unexpected restart")
        return nil
    }
    for i in 0..<250 {
        try await slot.send(AudioChunk(samples: [], startSample: Int64(i * 320)))
    }
    queue.finish()
    var received: [Int] = []
    for await position in queue.stream {
        try await Task.sleep(for: .milliseconds(4))
        received.append(position)
    }
    try await slot.finish(false)
    #expect(received == (0..<250).map { $0 * 320 })
}
