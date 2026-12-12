import CryptoKit
import Foundation

/// The multilingual whisper.cpp "small" model. Downloaded on first use to
/// ~/Library/Application Support/NamePing/models, verified by SHA-256, never bundled.
/// This download is NamePing's only network access.
public enum WhisperModel {
    public static let fileName = "ggml-small.bin"
    public static let remoteURL = URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.bin")!
    public static let sha256 = "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b"
    public static let byteCount: Int64 = 487_601_967
    /// Size as shown to people (decimal MB, like Finder).
    public static let displayMegabytes = Int((Double(byteCount) / 1_000_000).rounded())

    public enum DownloadError: LocalizedError {
        case httpStatus(Int)
        case checksumMismatch

        public var errorDescription: String? {
            switch self {
            case let .httpStatus(code): "Model download failed (HTTP \(code))"
            case .checksumMismatch: "Downloaded model failed its SHA-256 check"
            }
        }
    }

    public static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "NamePing/models", directoryHint: .isDirectory)
    }

    public static var localURL: URL { directory.appending(path: fileName) }

    /// The file only appears at `localURL` after its checksum matched.
    public static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: localURL.path)
    }

    /// Returns the local model, downloading and verifying it first if needed.
    /// `progress` reports 0...1 for the download.
    public static func ensureInstalled(progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        if isInstalled { return localURL }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let partial = directory.appending(path: fileName + ".download")
        try? FileManager.default.removeItem(at: partial)
        defer { try? FileManager.default.removeItem(at: partial) }

        try await download(to: partial, progress: progress)
        guard try sha256Hex(of: partial) == sha256 else { throw DownloadError.checksumMismatch }
        try? FileManager.default.removeItem(at: localURL)
        try FileManager.default.moveItem(at: partial, to: localURL)
        return localURL
    }

    static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let data = try handle.read(upToCount: 4 << 20), !data.isEmpty {
            hasher.update(data: data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func download(to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let delegate = DownloadDelegate(destination: destination, progress: progress)
        let session = URLSession(configuration: .ephemeral, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: remoteURL)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                delegate.continuation = continuation
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let destination: URL
        let progress: @Sendable (Double) -> Void
        var continuation: CheckedContinuation<Void, Error>?
        private var moveError: Error?

        init(destination: URL, progress: @escaping @Sendable (Double) -> Void) {
            self.destination = destination
            self.progress = progress
        }

        func urlSession(
            _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
            totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
        ) {
            let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : WhisperModel.byteCount
            progress(min(1, Double(totalBytesWritten) / Double(total)))
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                moveError = DownloadError.httpStatus(http.statusCode)
                return
            }
            do { try FileManager.default.moveItem(at: location, to: destination) } catch { moveError = error }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error = error ?? moveError {
                continuation?.resume(throwing: error)
            } else {
                continuation?.resume()
            }
            continuation = nil
        }
    }
}
