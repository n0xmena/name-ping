import Foundation
import NamePingCore
import whisper

/// whisper.cpp transcriber. Streams by re-transcribing a rolling window (default 5 s) every `step`
/// seconds; the window overlap is re-heard, so segments that end inside it are partial and the rest
/// final. One selected language is fixed; several are auto-detected per window, restricted to the
/// selected set.
public final class WhisperTranscriber: Transcriber, @unchecked Sendable {
    public struct Options: Sendable {
        public var window: TimeInterval = 5
        public var step: TimeInterval = 2.5
        /// Windows quieter than this RMS are skipped (avoids hallucinated text on silence).
        public var silenceRMS: Float = 0.003
        public init() {}
    }

    private let load: @Sendable () async -> (any WhisperDecoding)?
    private let verify: @Sendable () async -> Bool
    private let languages: [Language]
    private let options: Options
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    /// `verify` runs before every model load (each new speech stretch). The default only stats the
    /// file while it is unchanged and hashes it again if it changed.
    public init(modelURL: URL, languages: [Language], options: Options = .init(),
                verify: @escaping @Sendable () async -> Bool = { await WhisperModel.status() == .ready }) {
        self.load = { await WhisperContext.load(modelURL) }
        self.verify = verify
        self.languages = languages.isEmpty ? [.english] : languages
        self.options = options
    }

    init(options: Options, verify: @escaping @Sendable () async -> Bool = { true },
         load: @escaping @Sendable () async -> (any WhisperDecoding)?) {
        self.load = load
        self.verify = verify
        self.languages = [.english]
        self.options = options
    }

    public func start(audio: AsyncStream<AudioChunk>) -> TranscriptStream {
        let (stream, continuation) = TranscriptStream.makeStream()
        let (load, verify, languages, options) = (load, verify, languages, options)
        let rate = AudioChunk.sampleRate
        let step = max(1, Int(min(options.step, 30) * rate))
        let overlap = max(0, Int(min(options.window, 30) * rate) - step)
        let windows = WhisperWindows(audio: audio, step: step, overlap: overlap) {
            continuation.finish(throwing: SpeechFailure.degraded)
        }
        let task = Task.detached(priority: .userInitiated) {
            defer {
                windows.producer.cancel()
                continuation.finish()
            }
            guard await verify() else {
                continuation.finish(throwing: SpeechFailure.modelInvalid)
                return
            }
            guard let context = await load() else {
                continuation.finish(throwing: SpeechFailure.whisperLoad)
                return
            }
            defer { context.free() }
            for await window in windows.stream {
                guard !Task.isCancelled else { break }
                guard Self.containsSpeech(window.samples, threshold: options.silenceRMS) else { continue }
                let offset = Double(window.start) / rate
                let finalBefore = Double(window.finalCount) / rate
                guard let segments = await context.transcribe(window.samples, languages: languages) else {
                    continuation.finish(throwing: SpeechFailure.whisperDecode)
                    return
                }
                for segment in segments {
                    let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    continuation.yield(TranscriptSegment(
                        text: text, start: offset + segment.start, end: offset + segment.end,
                        isFinal: window.last || segment.end <= finalBefore
                    ))
                }
            }
        }
        continuation.onTermination = { _ in
            windows.producer.cancel()
            task.cancel()
        }
        lock.withLock {
            self.task?.cancel()
            self.task = task
        }
        return stream
    }

    public func stop() {
        lock.withLock {
            task?.cancel()
            task = nil
        }
    }

    /// Frees every live whisper context, waiting for any in-flight inference. Call before the
    /// process exits: ggml's Metal backend aborts at exit if a context is still alive.
    public static func releaseAll() {
        WhisperContext.freeAll()
    }

    /// Check the same 20 ms blocks as capture so a short word survives a long quiet tail.
    static func containsSpeech(_ samples: [Float], threshold: Float) -> Bool {
        for start in stride(from: 0, to: samples.count, by: 320) {
            let block = samples[start..<min(samples.count, start + 320)]
            if block.reduce(0, { $0 + $1 * $1 }) >= threshold * threshold * Float(block.count) { return true }
        }
        return false
    }

    public static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
    }
}

protocol WhisperDecoding: Sendable {
    func transcribe(_ samples: [Float], languages: [Language]) async -> [WhisperContext.Segment]?
    func free()
}

/// Owns a whisper_context. All calls run on one serial queue, off the Swift concurrency pool.
final class WhisperContext: NSObject, WhisperDecoding, @unchecked Sendable {
    struct Segment {
        var text: String
        var start: TimeInterval
        var end: TimeInterval
    }

    private static let registry = WhisperRegistry<WhisperContext> { value in
        if let pointer = value.context { whisper_free(pointer) }
        value.context = nil
    }

    /// Only touched on the registry queue.
    private var context: OpaquePointer?
    private let threads = Int32(max(1, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)))

    private init(_ context: OpaquePointer) {
        self.context = context
        super.init()
    }

    func free() { Self.registry.free(self) }

    static func freeAll() { registry.shutdown() }

    static func load(_ modelURL: URL) async -> WhisperContext? {
        await registry.load {
            whisper_log_set({ _, _, _ in }, nil)
            var params = whisper_context_default_params()
            params.use_gpu = true
            return whisper_init_from_file_with_params(modelURL.path, params).map(WhisperContext.init)
        }
    }

    func transcribe(_ samples: [Float], languages: [Language]) async -> [Segment]? {
        await withCheckedContinuation { continuation in
            Self.registry.queue.async {
                continuation.resume(returning: self.transcribeNow(samples, languages: languages))
            }
        }
    }

    private func transcribeNow(_ samples: [Float], languages: [Language]) -> [Segment]? {
        guard let context else { return nil }
        let language = languages.count == 1 ? languages[0] : detectLanguage(context, samples, among: languages)
        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.n_threads = threads
        params.translate = false
        params.no_context = true
        params.single_segment = false
        params.print_progress = false
        params.print_realtime = false
        params.print_special = false
        params.print_timestamps = false
        params.suppress_blank = true
        params.detect_language = false

        return language.code.withCString { code in
            params.language = code
            let status = samples.withUnsafeBufferPointer {
                whisper_full(context, params, $0.baseAddress, Int32($0.count))
            }
            guard status == 0 else { return nil }
            return (0..<whisper_full_n_segments(context)).map { i in
                Segment(
                    text: String(cString: whisper_full_get_segment_text(context, i)),
                    start: Double(whisper_full_get_segment_t0(context, i)) / 100,
                    end: Double(whisper_full_get_segment_t1(context, i)) / 100
                )
            }
        }
    }

    /// Most probable language among `candidates`, using whisper's language-ID head.
    private func detectLanguage(_ context: OpaquePointer, _ samples: [Float], among candidates: [Language]) -> Language {
        let fallback = candidates[0]
        let melStatus = samples.withUnsafeBufferPointer {
            whisper_pcm_to_mel(context, $0.baseAddress, Int32($0.count), threads)
        }
        guard melStatus == 0 else { return fallback }
        var probabilities = [Float](repeating: 0, count: Int(whisper_lang_max_id()) + 1)
        guard whisper_lang_auto_detect(context, 0, threads, &probabilities) >= 0 else { return fallback }
        return candidates.max { a, b in
            probabilities[Int(whisper_lang_id(a.code))] < probabilities[Int(whisper_lang_id(b.code))]
        } ?? fallback
    }
}
