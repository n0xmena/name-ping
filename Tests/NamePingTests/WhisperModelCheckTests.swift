import CryptoKit
import Foundation
import NamePingCore
import Testing
import os
@testable import NamePing
@testable import NamePingSpeech

/// An installed model of the right size, in a throwaway directory and defaults domain.
@MainActor
private final class ModelFixture {
    let directory = URL.currentDirectory().appending(path: ".build/model-check-" + UUID().uuidString)
    let target: URL
    let store: ModelStore
    let downloads = OSAllocatedUnfairLock(initialState: 0)
    private let suite = "nameping.test." + UUID().uuidString

    init(damaged: Bool) throws {
        let valid = Data("valid fixture".utf8)
        let digest = SHA256.hash(data: valid).map { String(format: "%02x", $0) }.joined()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        target = directory.appending(path: "model")
        try (damaged ? Data("wrong fixture".utf8) : valid).write(to: target)
        store = ModelStore(target: target, digest: digest, size: Int64(valid.count))
    }

    /// Replaces the file in place with damaged bytes of the same size.
    func damage() throws { try Data("wrong fixture".utf8).write(to: target, options: .atomic) }

    deinit {
        try? FileManager.default.removeItem(at: directory)
        // As scripts/verify-ui.sh does: have cfprefsd drop the domain, then delete its file.
        // Removing it in-process leaves cfprefsd to write an empty plist later.
        let delete = Process()
        delete.executableURL = URL(filePath: "/usr/bin/defaults")
        delete.arguments = ["delete", suite]
        delete.standardError = FileHandle.nullDevice
        if (try? delete.run()) != nil { delete.waitUntilExit() }
        let preferences = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Preferences")
        try? FileManager.default.removeItem(at: preferences.appending(path: suite + ".plist"))
    }

    func appModel(engine: SpeechEngine, languages: Set<Language> = [.english]) -> AppModel {
        // Registered values stay in memory, so the arguments domain never reaches disk.
        let arguments = UserDefaults(suiteName: suite + ".args")!
        arguments.register(defaults: ["NPDefaultsSuite": suite])
        var profile = NameProfile(displayName: "Ananya")
        profile.engine = engine
        profile.languages = languages
        let (store, downloads) = (store, downloads)
        let files = AppModel.WhisperFiles(status: { await store.status() }, install: { repair, _ in
            try await store.install(repair: repair) { _ in downloads.withLock { $0 += 1 } }
        })
        // Apple Speech on this "Mac" handles English only.
        return AppModel(profile: profile, launchOptions: LaunchOptions(arguments: arguments), whisperFiles: files,
                        appleLocales: { [Locale(identifier: "en-US")] })
    }
}

@MainActor @Test(.timeLimit(.minutes(1))) func appleLaunchDoesNotReadWhisperModel() async throws {
    let fixture = try ModelFixture(damaged: true)
    let apple = fixture.appModel(engine: .apple)
    await apple.checkWhisperModelAtLaunch()
    #expect(await fixture.store.verificationCount == 0)
    #expect(apple.modelState == .checking && apple.statusLine.detail != "Repair speech model")
    let whisper = fixture.appModel(engine: .whisper)
    await whisper.checkWhisperModelAtLaunch()
    #expect(await fixture.store.verificationCount == 1 && whisper.modelState == .needsRepair)
}

@MainActor @Test(.timeLimit(.minutes(1))) func whisperFallbackChecksModelAtLaunch() async throws {
    let fixture = try ModelFixture(damaged: true)
    let model = fixture.appModel(engine: .apple, languages: [.bengali])
    await model.checkWhisperModelAtLaunch()
    #expect(model.resolvedEngine?.engine == .whisper)
    #expect(model.modelState == .needsRepair && model.statusLine.detail == "Repair speech model")
    #expect(await fixture.store.verificationCount == 1)
    #expect(fixture.downloads.withLock { $0 } == 0)
}

@MainActor @Test(.timeLimit(.minutes(1))) func damagedModelIsCaughtBeforeWhisperLoads() async throws {
    let fixture = try ModelFixture(damaged: true)
    let model = fixture.appModel(engine: .apple)
    await model.checkWhisperModelAtLaunch()
    model.selectEngine(.whisper)
    guard await eventually({ model.modelState == .needsRepair }) else { return }
    #expect(await fixture.store.verificationCount == 1)
    #expect(fixture.downloads.withLock { $0 } == 0)
    #expect(model.statusLine.title == "Can't start Whisper" && model.statusLine.detail == "Repair speech model")
}

private final class LoadCounter: WhisperDecoding {
    let loads = OSAllocatedUnfairLock(initialState: 0)
    func free() {}
    func transcribe(_ samples: [Float], languages: [Language]) async -> [WhisperContext.Segment]? { [] }
}

@MainActor @Test(.timeLimit(.minutes(1))) func modelChangedMidSessionIsNotLoaded() async throws {
    let fixture = try ModelFixture(damaged: false)
    let model = fixture.appModel(engine: .whisper)
    let decoder = LoadCounter()
    let store = fixture.store
    let engine = WhisperTranscriber(options: .init(), verify: { await store.status() == .ready }) {
        decoder.loads.withLock { $0 += 1 }
        return decoder
    }
    let tap = TestTap()
    defer { model.setListening(false) }
    model.startListening(tap: tap, transcriber: engine)
    tap.speak()
    guard await eventually({ decoder.loads.withLock { $0 } == 1 }) else { return }
    try fixture.damage()
    // A capture gap ends this speech stretch; the next one needs the model again.
    tap.gate.feed(AudioChunk(samples: Array(repeating: 0.1, count: 320), startSample: 320 + 171))
    guard await eventually({ model.modelState == .needsRepair }) else { return }
    #expect(decoder.loads.withLock { $0 } == 1)
    #expect(tap.stopped && fixture.downloads.withLock { $0 } == 0)
    #expect(model.statusLine.title == "Can't start Whisper" && model.statusLine.detail == "Repair speech model")
}
