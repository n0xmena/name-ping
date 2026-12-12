import Foundation
import NamePingCore

/// One reader keeps draining capture during load and inference. Each queued step owns its
/// overlap and absolute start, so dropping a whole window cannot splice unrelated audio.
struct WhisperWindows: Sendable {
    struct Window: Sendable {
        let samples: [Float]
        let start: Int64
        let finalCount: Int
        let last: Bool
    }

    let stream: AsyncStream<Window>
    let producer: Task<Int, Never>

    init(audio: AsyncStream<AudioChunk>, step: Int, overlap: Int, capacity: Int = 30 * 16_000) {
        let (stream, output) = AsyncStream.makeStream(of: Window.self, bufferingPolicy: .bufferingNewest(max(1, capacity / step)))
        self.stream = stream
        producer = Task.detached(priority: .userInitiated) {
            defer { output.finish() }
            var buffer: [Float] = []
            var start: Int64 = 0
            var fresh = 0
            var dropped = 0

            func emit(last: Bool) {
                guard fresh > 0 else { return }
                let count = last ? buffer.count : max(0, buffer.count - overlap)
                let window = Window(samples: buffer, start: start, finalCount: count, last: last)
                if case .dropped = output.yield(window) { dropped += 1 }
                buffer.removeFirst(count)
                start += Int64(count)
                fresh = 0
            }

            for await chunk in audio {
                if let position = chunk.startSample, position != start + Int64(buffer.count) {
                    emit(last: true)
                    buffer.removeAll()
                    start = position
                }
                var remaining = chunk.samples[...]
                while !remaining.isEmpty {
                    let n = min(step - fresh, remaining.count)
                    buffer.append(contentsOf: remaining.prefix(n))
                    remaining = remaining.dropFirst(n)
                    fresh += n
                    if fresh == step { emit(last: chunk.endsUtterance && remaining.isEmpty) }
                }
                if chunk.endsUtterance { emit(last: true) }
            }
            if !Task.isCancelled { emit(last: true) }
            return dropped
        }
    }
}
