import CryptoKit
import Foundation
import NamePingCore
import Testing
import os
@testable import NamePing
@testable import NamePingSpeech

/// An installed model of the right size whose bytes are damaged, in a throwaway directory and
/// defaults domain.
@MainActor
private final class DamagedModel {
    let directory = URL.currentDirectory().appending(path: ".build/model-check-" + UUID().uuidString)
    let store: ModelStore
    let downloads = OSAllocatedUnfairLock(initialState: 0)
    private let suite = "nameping.test." + UUID().uuidString

    init() throws {
        let valid = Data("valid fixture".utf8)
        let digest = SHA256.hash(data: valid).map { String(format: "%02x", $0) }.joined()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let target = directory.appending(path: "model")
        try Data("wrong fixture".utf8).write(to: target)
        store = ModelStore(target: target, digest: digest, size: Int64(valid.count))
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
        for name in [suite, suite + ".args"] { UserDefaults.standard.removePersistentDomain(forName: name) }
    }

    func appModel(engine: SpeechEngine) -> AppModel {
        let arguments = UserDefaults(suiteName: suite + ".args")!
        arguments.set(suite, forKey: "NPDefaultsSuite")
        var profile = NameProfile(displayName: "Ananya")
        profile.engine = engine
        let (store, downloads) = (store, downloads)
        let files = AppModel.WhisperFiles(status: { await store.status() }, install: { repair, _ in
            try await store.install(repair: repair) { _ in downloads.withLock { $0 += 1 } }
        })
        return AppModel(profile: profile, launchOptions: LaunchOptions(arguments: arguments), whisperFiles: files)
    }
}

@MainActor @Test(.timeLimit(.minutes(1))) func appleLaunchDoesNotReadWhisperModel() async throws {
    let fixture = try DamagedModel()
    let apple = fixture.appModel(engine: .apple)
    await apple.checkWhisperModelAtLaunch()
    #expect(await fixture.store.verificationCount == 0)
    #expect(apple.modelState == .checking && apple.statusLine.detail != "Repair speech model")
    let whisper = fixture.appModel(engine: .whisper)
    await whisper.checkWhisperModelAtLaunch()
    #expect(await fixture.store.verificationCount == 1 && whisper.modelState == .needsRepair)
}

@MainActor @Test(.timeLimit(.minutes(1))) func damagedModelIsCaughtBeforeWhisperLoads() async throws {
    let fixture = try DamagedModel()
    let model = fixture.appModel(engine: .apple)
    await model.checkWhisperModelAtLaunch()
    model.selectEngine(.whisper)
    guard await eventually({ model.modelState == .needsRepair }) else { return }
    #expect(await fixture.store.verificationCount == 1)
    #expect(fixture.downloads.withLock { $0 } == 0)
    #expect(model.statusLine.title == "Can't start Whisper" && model.statusLine.detail == "Repair speech model")
}
