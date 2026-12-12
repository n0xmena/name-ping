import Testing
import NamePingCore
@testable import NamePing

@Test func cancelledFallbackWaitsForExplicitRetry() {
    var state = AppModel.ModelState.notDownloaded
    var transfers = 0
    func workspaceEvent(appleAvailable: Bool) {
        let effective: SpeechEngine = appleAvailable ? .apple : .whisper
        if state.allowsPreparation(for: effective), effective == .whisper, state != .downloading(0) {
            transfers += 1
            state = .downloading(0)
        }
    }
    workspaceEvent(appleAvailable: false)
    state = .cancelled
    for _ in 0..<10 { workspaceEvent(appleAvailable: false) }
    #expect(transfers == 1 && state.allowsPreparation(for: .apple))
    state.retry()
    for _ in 0..<10 { workspaceEvent(appleAvailable: false) }
    #expect(transfers == 2)
}
