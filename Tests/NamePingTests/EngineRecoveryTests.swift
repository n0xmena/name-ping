import Foundation
import NamePingCore
import Testing
@testable import NamePing

@MainActor @Test func immediateFinishTearsDownAndStaleRunCannotStopReplacement() async throws {
    let recovery = EngineRecovery()
    let pipeline = MentionPipeline(matcher: NameMatcher(profile: NameProfile(displayName: "Ananya")))
    var stops = 0
    let first = recovery.begin()
    try await pipeline.run(transcriber: FakeTranscriber(), audio: AsyncStream { $0.finish() }) { _ in }
    let retry = recovery.finish(first, failure: .speech(.ended)) { stops += 1 }
    #expect(retry && stops == 1 && recovery.problem != nil)
    let next = recovery.begin()
    let stale = recovery.finish(first, failure: .speech(.ended)) { stops += 1 }
    #expect(!stale && stops == 1 && recovery.problem == nil)
    let engine = FakeTranscriber(script: [.init(text: "Ananya", start: 0, end: 1, isFinal: true)])
    let (events, output) = AsyncStream.makeStream(of: MentionEvent.self)
    try await pipeline.run(transcriber: engine, audio: AsyncStream { $0.finish() }) { event in
        output.yield(event)
    }
    output.finish()
    var iterator = events.makeAsyncIterator()
    #expect(await iterator.next() != nil)
    #expect(recovery.current == next)
}

@MainActor @Test func transientRetriesContinueAndResetAfterHealthyCapture() async {
    var delays: [Duration] = []
    let recovery = EngineRecovery { delays.append($0) }
    func fail(_ id: UUID) async {
        let retry = recovery.finish(id, failure: .speech(.ended)) {}
        #expect(retry)
        recovery.schedule {}
        while !recovery.canStart { await Task.yield() }
    }
    for _ in 0..<6 { await fail(recovery.begin()) }
    #expect(delays == [2, 4, 8, 16, 32, 60].map { Duration.seconds($0) })
    for _ in 0..<6 {
        let id = recovery.begin()
        recovery.captureHealthy(id, now: 10)
        recovery.captureHealthy(id, now: 70)
        await fail(id)
        #expect(delays.last == .seconds(2))
    }
}

@MainActor @Test func retryPolicyGatesEventsAndCancelsOnPause() async {
    var wake: CheckedContinuation<Void, Never>?
    var delays: [Duration] = []
    let recovery = EngineRecovery { delay in
        delays.append(delay)
        await withCheckedContinuation { wake = $0 }
    }
    var starts = 0
    func reconcile() { if recovery.canStart { starts += 1 } }
    func fail(_ reason: EngineRecovery.Failure) {
        if recovery.finish(recovery.begin(), failure: reason, teardown: {}) {
            recovery.schedule { reconcile() }
        }
    }
    fail(.assets)
    for _ in 0..<20 { reconcile() }
    #expect(starts == 0 && recovery.problem != nil)
    while wake == nil { await Task.yield() }
    wake?.resume()
    wake = nil
    while starts == 0 { await Task.yield() }
    #expect(starts == 1)
    fail(.capture)
    while wake == nil { await Task.yield() }
    recovery.reset()
    wake?.resume()
    await Task.yield()
    #expect(starts == 1 && delays == [.seconds(2), .seconds(4)])
    for failure in [EngineRecovery.Failure.download, .format] {
        recovery.reset()
        fail(failure)
        reconcile()
        #expect(starts == 1 && recovery.exhausted)
    }
}

@MainActor @Test(.timeLimit(.minutes(1))) func pausedDeliveryCannotPublishOrConsumeCooldown() async throws {
    let recovery = EngineRecovery()
    let pipeline = MentionPipeline(matcher: NameMatcher(profile: NameProfile(displayName: "Ananya")))
    let script = [TranscriptSegment(text: "Ananya", start: 0, end: 1, isFinal: true)]
    let old = recovery.begin()
    let (waiting, signal) = AsyncStream.makeStream(of: CheckedContinuation<Void, Never>.self)
    let (events, notifications) = AsyncStream.makeStream(of: UUID.self)
    let stale = Task {
        try await pipeline.run(transcriber: FakeTranscriber(script: script), audio: AsyncStream { $0.finish() }) { _ in
            await withCheckedContinuation { signal.yield($0) }
            if await recovery.accepts(old) { notifications.yield(old) }
        }
    }
    var iterator = waiting.makeAsyncIterator()
    let resume = try #require(await iterator.next())
    recovery.invalidate()
    stale.cancel()
    let next = recovery.begin()
    #expect(!recovery.accepts(old) && recovery.accepts(next))
    resume.resume()
    try await stale.value
    try await pipeline.run(transcriber: FakeTranscriber(script: script), audio: AsyncStream { $0.finish() }) { _ in
        if await recovery.accepts(next) { notifications.yield(next) }
    }
    notifications.finish()
    var delivered: [UUID] = []
    for await id in events { delivered.append(id) }
    #expect(delivered == [next])
}
