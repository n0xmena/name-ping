import Foundation
import os

/// Initialization, inference and release share this queue. Closing admission before
/// draining the queue prevents a queued load from creating a context during shutdown.
final class WhisperRegistry<Context: AnyObject & Sendable>: @unchecked Sendable {
    let queue = DispatchQueue(label: "dev.nameping.whisper", qos: .userInitiated)
    private let closing = OSAllocatedUnfairLock(initialState: false)
    private var live: [ObjectIdentifier: Context] = [:]
    private let release: @Sendable (Context) -> Void
    var isClosing: Bool { closing.withLock { $0 } }

    init(release: @escaping @Sendable (Context) -> Void) { self.release = release }

    func load(_ create: @escaping @Sendable () -> Context?) async -> Context? {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                queue.async { [self] in
                    guard !isClosing, !cancelled.withLock({ $0 }), let value = create() else {
                        continuation.resume(returning: nil)
                        return
                    }
                    live[ObjectIdentifier(value)] = value
                    continuation.resume(returning: value)
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    func free(_ context: Context) {
        queue.sync {
            if let value = live.removeValue(forKey: ObjectIdentifier(context)) { release(value) }
        }
    }

    func shutdown() {
        closing.withLock { $0 = true }
        queue.sync {
            for context in live.values { release(context) }
            live.removeAll()
        }
    }
}
