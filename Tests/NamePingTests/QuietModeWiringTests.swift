import CoreAudio
import Foundation
import NamePingCore
import Testing
import os
@testable import NamePing

@Test func quietTapDescriptionPreservesZoomCapture() {
    let id = UUID()
    for mode in [QuietMode.off, .armed] {
        let tap = ZoomAudioTap.description(processes: [42], uuid: id, mode: mode)
        #expect(tap.muteBehavior == (mode == .armed ? .mutedWhenTapped : .unmuted))
        #expect(tap.uuid == id && tap.processes == [42])
        #expect(tap.isPrivate && tap.isMono && !tap.isExclusive)
    }
}

@MainActor
private final class TestTap: ZoomCapture {
    let gate = SpeechGate()
    var changes: [QuietMode] = []
    var stopped = false
    var rejectUpdates = false

    func start(processes: [AudioObjectID]) throws -> AsyncStream<SpeechBurst> { gate.bursts }
    func checkHealth() -> (restart: Bool, active: Bool) { (false, true) }
    func setQuietMode(_ mode: QuietMode) throws {
        if rejectUpdates { throw ZoomAudioTap.TapError.unsupportedFormat }
        changes.append(mode)
    }
    func stop() { stopped = true; gate.finish() }
    func speak() { gate.feed(AudioChunk(samples: Array(repeating: 0.1, count: 320))) }
}

@MainActor @Test(.timeLimit(.minutes(1))) func quietModeUnmutesOnMentionAndPause() async {
    let model = AppModel(profile: NameProfile(displayName: "Ananya"), launchOptions: LaunchOptions())
    let tap = TestTap()
    let engine = FakeTranscriber(script: [
        .init(text: "hello", start: 0, end: 1, isFinal: true),
        .init(text: "Ananya", start: 2, end: 3, isFinal: true)
    ])
    model.setQuietMode(true)
    #expect(model.quietMode == .off && model.quietDisabledReason != nil)
    model.startListening(tap: tap, transcriber: engine)
    tap.speak()
    while engine.chunksReceived < 1 { await Task.yield() }
    model.setQuietMode(true)
    #expect(model.quietMode == .armed && tap.changes == [.armed])
    #expect(model.statusLine.title == "Quiet - listening for your name")
    tap.speak()
    while model.recentMentions.isEmpty { await Task.yield() }
    #expect(model.quietMode == .off && tap.changes == [.armed, .off])
    #expect(!tap.stopped && model.isMentionHighlighted)
    model.setQuietMode(true)
    model.setListening(false)
    #expect(model.isPaused && model.quietMode == .off && tap.stopped)
    #expect(tap.changes == [.armed, .off, .armed, .off])
    model.setQuietMode(true)
    #expect(model.quietMode == .off)
}

@MainActor @Test(.timeLimit(.minutes(1))) func failedUnmuteTearsDownQuietTap() async {
    let model = AppModel(profile: NameProfile(displayName: "Ananya"), launchOptions: LaunchOptions())
    let tap = TestTap()
    let engine = FakeTranscriber()
    model.startListening(tap: tap, transcriber: engine)
    tap.speak()
    while engine.chunksReceived < 1 { await Task.yield() }
    model.setQuietMode(true)
    tap.rejectUpdates = true
    model.setQuietMode(false)
    #expect(model.quietMode == .off && tap.stopped && model.captureError != nil)
    model.setListening(false)
}

@MainActor @Test(.timeLimit(.minutes(1))) func unexpectedCaptureEndDisarmsQuietMode() async {
    let model = AppModel(profile: NameProfile(displayName: "Ananya"), launchOptions: LaunchOptions())
    let tap = TestTap()
    let engine = FakeTranscriber()
    model.startListening(tap: tap, transcriber: engine)
    tap.speak()
    while engine.chunksReceived < 1 { await Task.yield() }
    model.setQuietMode(true)
    tap.gate.finish()
    while !tap.stopped { await Task.yield() }
    #expect(model.quietMode == .off && tap.changes == [.armed, .off])
    #expect(model.captureError != nil && model.quietDisabledReason != nil)
    model.setListening(false)
}

@MainActor @Test(.timeLimit(.minutes(1))) func cooldownSuppressesAlertButRestoresZoomSound() async {
    let now = OSAllocatedUnfairLock(initialState: Date())
    let model = AppModel(profile: NameProfile(displayName: "Ananya"), launchOptions: LaunchOptions(),
                         clock: { now.withLock { $0 } })
    let tap = TestTap()
    let engine = FakeTranscriber(script: [
        .init(text: "Ananya", start: 0, end: 1, isFinal: true),
        .init(text: "Ananya", start: 10, end: 11, isFinal: true)
    ])
    model.startListening(tap: tap, transcriber: engine)
    tap.speak()
    while model.recentMentions.isEmpty { await Task.yield() }
    model.setQuietMode(true)
    now.withLock { $0.addTimeInterval(8) }
    tap.speak()
    while model.quietMode == .armed { await Task.yield() }
    #expect(tap.changes == [.armed, .off] && model.quietMode == .off)
    #expect(model.recentMentions.count == 1)
    model.setListening(false)
}
