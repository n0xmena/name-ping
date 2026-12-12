import Foundation
import NamePingCore
import Observation

@MainActor @Observable
final class EngineRecovery {
    enum Failure: Equatable {
        case capture, format, assets, download, speech(SpeechFailure)

        var title: String {
            switch self {
            case .capture: "Can't hear Zoom"
            case .format: "Unsupported audio format"
            case .assets: "Can't start Apple Speech"
            case .download: "Can't start Whisper"
            case let .speech(error): error.localizedDescription
            }
        }
    }

    private(set) var current: UUID?
    private(set) var failure: Failure?
    private var failures = 0
    private var healthySince: TimeInterval?
    private var pending: Task<Void, Never>?
    private let sleep: @MainActor (Duration) async -> Void
    var problem: String? { failure?.title }
    var exhausted: Bool { failure == .download || failure == .format }
    var canStart: Bool { pending == nil && !exhausted }

    init(sleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.sleep = sleep
    }

    func begin() -> UUID {
        let id = UUID()
        current = id
        healthySince = nil
        failure = nil
        return id
    }

    func captureHealthy(_ id: UUID, now: TimeInterval) {
        guard current == id else { return }
        if let healthySince {
            if now - healthySince >= 60 { failures = 0 }
        } else {
            healthySince = now
        }
    }

    func accepts(_ id: UUID) -> Bool { current == id && !Task.isCancelled }

    func invalidate() { current = nil }

    func reset() {
        invalidate()
        pending?.cancel()
        pending = nil
        failures = 0
        failure = nil
    }

    func finish(_ id: UUID, failure: Failure, teardown: () -> Void) -> Bool {
        guard current == id else { return false }
        invalidate()
        teardown()
        failures = min(6, failures + 1)
        self.failure = failure
        return !exhausted
    }

    func schedule(_ retry: @escaping @MainActor () -> Void) {
        guard canStart else { return }
        let delay = Duration.seconds(min(60, 1 << failures))
        pending = Task { [weak self, sleep] in
            await sleep(delay)
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            retry()
        }
    }
}
