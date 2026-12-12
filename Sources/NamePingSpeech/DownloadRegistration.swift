import Foundation
import os

/// A suspended download can complete during cancellation before the waiter is installed.
/// Store that result until registration, and resume outside the lock in either order.
final class DownloadRegistration: Sendable {
    private enum State: Sendable {
        case idle
        case waiting(CheckedContinuation<Void, Error>)
        case finished(Result<Void, Error>)
    }
    private let state = OSAllocatedUnfairLock(initialState: State.idle)

    func wait(start: @Sendable () -> Void, cancel: @Sendable () -> Void) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let early = state.withLock { state -> Result<Void, Error>? in
                    if case .finished(let result) = state { return result }
                    state = .waiting(continuation)
                    return nil
                }
                if let early { continuation.resume(with: early) }
                else { start() }
            }
        } onCancel: { cancel() }
    }

    func complete(_ result: Result<Void, Error>) {
        let waiter = state.withLock { state -> CheckedContinuation<Void, Error>? in
            if case .finished = state { return nil }
            defer { state = .finished(result) }
            if case .waiting(let continuation) = state { return continuation }
            return nil
        }
        waiter?.resume(with: result)
    }
}
