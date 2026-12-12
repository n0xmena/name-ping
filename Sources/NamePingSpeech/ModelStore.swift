import Foundation

actor ModelStore {
    private let target: URL
    private let digest: String
    private let size: Int64
    private var verified: Identity?
    private(set) var verificationCount = 0

    init(target: URL, digest: String, size: Int64) {
        self.target = target
        self.digest = digest
        self.size = size
    }

    private struct Identity: Equatable {
        let device: dev_t
        let inode: ino_t
        let seconds: Int
        let nanos: Int
    }

    private func identity(_ url: URL) -> Identity? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size == size else { return nil }
        return Identity(device: info.st_dev, inode: info.st_ino,
                        seconds: info.st_ctimespec.tv_sec, nanos: info.st_ctimespec.tv_nsec)
    }

    func status() -> WhisperModel.Status {
        guard let stamp = identity(target) else {
            verified = nil
            var info = stat()
            return lstat(target.path, &info) == -1 && errno == ENOENT ? .missing : .invalid
        }
        if verified == stamp { return .ready }
        verificationCount += 1
        guard (try? WhisperModel.sha256Hex(of: target)) == digest, identity(target) == stamp else { return .invalid }
        verified = stamp
        return .ready
    }

    func install(repair: Bool = false, download: @Sendable (URL) async throws -> Void,
                 hash: @Sendable (URL) async throws -> String = WhisperModel.sha256Hex) async throws -> URL {
        switch status() {
        case .ready: return target
        case .invalid where !repair: throw WhisperModel.DownloadError.invalidInstalled
        default: break
        }
        let directory = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stage = directory.appending(path: UUID().uuidString + ".download")
        defer { try? FileManager.default.removeItem(at: stage) }
        try Task.checkCancellation()
        try await download(stage)
        guard let stamp = identity(stage), try await hash(stage) == digest, identity(stage) == stamp else {
            throw WhisperModel.DownloadError.checksumMismatch
        }
        try Task.checkCancellation()
        // Serialize publication across app instances, including repairs. Keep a valid winner.
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw POSIXError(.EIO) }
        try Task.checkCancellation()
        switch status() {
        case .ready: return target
        case .invalid:
            guard repair else { throw WhisperModel.DownloadError.invalidInstalled }
            var info = stat()
            if lstat(target.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR {
                // Preserve unexpected directory contents instead of recursively deleting them.
                try FileManager.default.moveItem(at: target, to: directory.appending(path: UUID().uuidString + ".invalid"))
            }
        case .missing: break
        }
        guard rename(stage.path, target.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        verified = identity(target)
        return target
    }
}
