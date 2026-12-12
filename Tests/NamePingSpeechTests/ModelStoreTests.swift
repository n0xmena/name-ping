import CryptoKit
import Foundation
import Testing
@testable import NamePingSpeech

private let valid = Data("valid fixture".utf8)
private let digest = SHA256.hash(data: valid).map { String(format: "%02x", $0) }.joined()

private func fixtureDirectory() throws -> URL {
    let url = URL.currentDirectory().appending(path: ".build/model-test-" + UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Test(.timeLimit(.minutes(1))) func concurrentInstallersOwnTheirStagingFiles() async throws {
    let directory = try fixtureDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let target = directory.appending(path: "model")
    let store = ModelStore(target: target, digest: digest, size: Int64(valid.count))
    let (opened, signal) = AsyncStream.makeStream(of: URL.self)
    let (release, resume) = AsyncStream.makeStream(of: Void.self)
    let first = Task {
        try await store.install(download: { try valid.write(to: $0) }, hash: { path in
            let file = try FileHandle(forReadingFrom: path)
            defer { try? file.close() }
            signal.yield(path)
            for await _ in release { break }
            let bytes = try file.readToEnd() ?? Data()
            return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        })
    }
    var iterator = opened.makeAsyncIterator()
    let stage = try #require(await iterator.next())
    await #expect(throws: WhisperModel.DownloadError.checksumMismatch) {
        _ = try await store.install { path in
            #expect(path != stage)
            try Data("wrong fixture".utf8).write(to: path)
        }
    }
    #expect(FileManager.default.fileExists(atPath: stage.path))
    #expect(!FileManager.default.fileExists(atPath: target.path))
    resume.yield(())
    _ = try await first.value
    #expect(try Data(contentsOf: target) == valid)
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["model"])
}

@Test func installedModelVerificationAndRepair() async throws {
    let directory = try fixtureDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let target = directory.appending(path: "model")
    let store = ModelStore(target: target, digest: digest, size: Int64(valid.count))
    #expect(await store.status() == .missing)
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
    #expect(await store.status() == .invalid)
    _ = try await store.install(repair: true) { try valid.write(to: $0) }
    #expect(await store.status() == .ready)
    try Data("short".utf8).write(to: target)
    #expect(await store.status() == .invalid)
    try Data("wrong fixture".utf8).write(to: target)
    #expect(await store.status() == .invalid)
    await #expect(throws: WhisperModel.DownloadError.invalidInstalled) {
        _ = try await store.install { _ in Issue.record("Automatic repair") }
    }
    _ = try await store.install(repair: true) { try valid.write(to: $0) }
    #expect(try Data(contentsOf: target) == valid)
    let launch = ModelStore(target: target, digest: digest, size: Int64(valid.count))
    for _ in 0..<3 {
        #expect(await launch.status() == .ready)
        _ = try await launch.install { _ in Issue.record("Repeated transfer") }
    }
    #expect(await launch.verificationCount == 1)
    try Data("wrong fixture".utf8).write(to: target, options: .atomic)
    #expect(await launch.status() == .invalid)
}
