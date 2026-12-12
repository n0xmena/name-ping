import Foundation

/// Speech-to-text engine. Consumes 16 kHz mono audio, produces partial and final segments.
public protocol Transcriber: AnyObject, Sendable {
    func start(audio: AsyncStream<AudioChunk>) -> AsyncStream<TranscriptSegment>
    func stop()
}

/// Test double: emits the next scripted segment for each audio chunk it receives,
/// then any remaining segments once the audio stream ends.
/// With an empty script it just drains audio and emits nothing.
public final class FakeTranscriber: Transcriber, @unchecked Sendable {
    private let script: [TranscriptSegment]
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var _chunksReceived = 0

    public init(script: [TranscriptSegment] = []) {
        self.script = script
    }

    public var chunksReceived: Int {
        lock.withLock { _chunksReceived }
    }

    public func start(audio: AsyncStream<AudioChunk>) -> AsyncStream<TranscriptSegment> {
        let (stream, continuation) = AsyncStream.makeStream(of: TranscriptSegment.self)
        let script = self.script
        let task = Task { [self] in
            var remaining = script[...]
            for await _ in audio {
                lock.withLock { _chunksReceived += 1 }
                if let next = remaining.popFirst() { continuation.yield(next) }
            }
            if !Task.isCancelled {
                for segment in remaining { continuation.yield(segment) }
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        lock.withLock {
            self.task?.cancel()
            self.task = task
        }
        return stream
    }

    public func stop() {
        lock.withLock {
            task?.cancel()
            task = nil
        }
    }
}
