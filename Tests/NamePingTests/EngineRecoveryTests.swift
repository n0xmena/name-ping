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
    let retry = recovery.finish(first, failure: .ended) { stops += 1 }
    #expect(retry && stops == 1 && recovery.problem != nil)
    let next = recovery.begin()
    let stale = recovery.finish(first, failure: .ended) { stops += 1 }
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

@MainActor @Test func retriesAreBoundedUntilExplicitReset() {
    let recovery = EngineRecovery()
    var attempts: [Bool] = []
    for _ in 0..<4 {
        attempts.append(recovery.finish(recovery.begin(), failure: .ended) {})
    }
    #expect(attempts == [true, true, true, false])
    #expect(recovery.exhausted)
    recovery.reset()
    #expect(!recovery.exhausted && recovery.problem == nil)
}
