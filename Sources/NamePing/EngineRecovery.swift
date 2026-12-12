import Foundation
import NamePingCore
import Observation

@MainActor @Observable
final class EngineRecovery {
    private(set) var current: UUID?
    private(set) var problem: String?
    private var failures = 0
    var exhausted: Bool { failures > 3 }

    func begin() -> UUID {
        let id = UUID()
        current = id
        problem = nil
        return id
    }

    func invalidate() { current = nil }

    func reset() {
        invalidate()
        failures = 0
        problem = nil
    }

    func finish(_ id: UUID, failure: SpeechFailure, teardown: () -> Void) -> Bool {
        guard current == id else { return false }
        invalidate()
        teardown()
        failures += 1
        problem = failure.localizedDescription
        return !exhausted
    }
}
