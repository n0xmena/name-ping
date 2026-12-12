import Foundation
import NamePingCore
import os

enum LaneInputError: Error { case overflow, terminated }

/// Allow the whole startup burst (30 s of 20 ms blocks). A falling free-slot count
/// on every send means the analyzer has consumed nothing since the previous send.
struct LaneInput<Element: Sendable>: Sendable {
    let stream: AsyncStream<Element>
    private let input: AsyncStream<Element>.Continuation

    private let now: @Sendable () -> TimeInterval
    private let progress = OSAllocatedUnfairLock(initialState: (remaining: 0, lastRead: 0.0))

    init(now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
        (stream, input) = AsyncStream.makeStream(of: Element.self, bufferingPolicy: .bufferingOldest(1500))
    }

    func send(_ value: Element) throws {
        switch input.yield(value) {
        case .enqueued(let remaining):
            let time = now()
            try progress.withLock { state in
                if remaining >= state.remaining { state.lastRead = time }
                state.remaining = remaining
                if time - state.lastRead >= 2 { throw LaneInputError.overflow }
            }
        case .dropped: throw LaneInputError.overflow
        case .terminated: throw LaneInputError.terminated
        @unknown default: throw LaneInputError.terminated
        }
    }

    func finish() { input.finish() }
}

/// Replace only the backed-up analyzer. The other locales keep receiving live audio while
/// this one restarts. The next captured timestamp preserves the gap in the new analyzer.
actor LaneSlot {
    private var lane: AppleLane
    private let onStall: @Sendable (Bool) async -> Void
    private let replacement: @Sendable () async -> AppleLane?
    private var restarting: Task<AppleLane, Error>?
    private var closing = false

    init(_ lane: AppleLane, onStall: @escaping @Sendable (Bool) async -> Void,
         replacement: @escaping @Sendable () async -> AppleLane?) {
        self.onStall = onStall
        self.lane = lane
        self.replacement = replacement
    }

    func send(_ chunk: AudioChunk) throws {
        guard !closing, restarting == nil else { return }
        do { try lane.send(chunk) }
        catch LaneInputError.overflow {
            restarting = Task { [lane, replacement, onStall] in
                await onStall(true)
                try await lane.finish(true)
                try Task.checkCancellation()
                guard let fresh = await replacement() else { throw SpeechFailure.ended }
                do {
                    try await fresh.start()
                    return fresh
                } catch {
                    try? await fresh.finish(true)
                    throw error
                }
            }
        }
    }

    func results(_ output: TranscriptStream.Continuation) async throws {
        while !Task.isCancelled {
            do { try await lane.results(output) }
            catch { if restarting == nil { throw error } }
            guard let task = restarting else { return }
            lane = try await task.value
            restarting = nil
            await onStall(false)
        }
    }

    func finish(_ cancel: Bool) async throws {
        closing = true
        if let task = restarting {
            if cancel { task.cancel() }
            let fresh = try await task.value
            try await fresh.finish(cancel)
        } else {
            try await lane.finish(cancel)
        }
    }
}
