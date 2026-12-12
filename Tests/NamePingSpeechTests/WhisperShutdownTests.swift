import Foundation
import Testing
@testable import NamePingSpeech

private final class TestContext: @unchecked Sendable {
    private let lock = NSLock()
    private var frees = 0
    func release() { lock.withLock { frees += 1 } }
    var count: Int { lock.withLock { frees } }
}

@Test(.timeLimit(.minutes(1))) func shutdownWaitsForLoadAndRejectsNewContexts() async {
    let registry = WhisperRegistry<TestContext> { $0.release() }
    let context = TestContext()
    let (entered, signal) = AsyncStream.makeStream(of: Void.self)
    let resume = DispatchSemaphore(value: 0)
    let first = Task {
        await registry.load {
            signal.yield(())
            resume.wait()
            return context
        }
    }
    for await _ in entered { break }
    let shutdown = Task.detached { registry.shutdown() }
    while !registry.isClosing { await Task.yield() }
    #expect(context.count == 0)
    let late = Task { await registry.load { Issue.record("Late initialization"); return TestContext() } }
    resume.signal()
    await shutdown.value
    #expect(context.count == 1)
    #expect(await late.value == nil)
    if let loaded = await first.value { registry.free(loaded) }
    registry.shutdown()
    #expect(context.count == 1)
}
