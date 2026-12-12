import Foundation

actor ModelStore {
    private let target: URL
    private let digest: String

    init(target: URL, digest: String) {
        self.target = target
        self.digest = digest
    }

    func install(download: @Sendable (URL) async throws -> Void,
                 hash: @Sendable (URL) async throws -> String = WhisperModel.sha256Hex) async throws -> URL {
        let directory = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stage = directory.appending(path: UUID().uuidString + ".download")
        defer { try? FileManager.default.removeItem(at: stage) }
        try Task.checkCancellation()
        try await download(stage)
        guard try await hash(stage) == digest else { throw WhisperModel.DownloadError.checksumMismatch }
        try Task.checkCancellation()
        // Publish atomically without replacing a winner, including one from another process.
        if link(stage.path, target.path) != 0 {
            let code = errno
            guard code == EEXIST, try WhisperModel.sha256Hex(of: target) == digest else {
                throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
        }
        return target
    }
}
