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

    private let modelURL: URL
    private let languages: [Language]
    private let options: Options
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    public init(modelURL: URL, languages: [Language], options: Options = .init()) {
        self.modelURL = modelURL
        self.languages = languages.isEmpty ? [.english] : languages
        self.options = options
    }

    public func start(audio: AsyncStream<AudioChunk>) -> AsyncStream<TranscriptSegment> {
        let (stream, continuation) = AsyncStream.makeStream(of: TranscriptSegment.self)
        let (modelURL, languages, options) = (modelURL, languages, options)
        let task = Task.detached(priority: .userInitiated) {
            guard let context = await WhisperContext.load(modelURL) else {
                continuation.finish()
                return
            }
            let rate = AudioChunk.sampleRate
            let stepSamples = Int(options.step * rate)
            let overlapSamples = Int(max(0, options.window - options.step) * rate)
            let maxSamples = Int(30 * rate) // whisper's context; drop older audio if we fall behind

            var buffer: [Float] = []
            var bufferStart: TimeInterval = 0
            var newSamples = 0

            func transcribeBuffer(isLast: Bool) async {
                if buffer.count > maxSamples {
                    let drop = buffer.count - maxSamples
                    buffer.removeFirst(drop)
                    bufferStart += Double(drop) / rate
                }
                let keepFrom = isLast ? buffer.count : max(0, buffer.count - overlapSamples)
                let finalBefore = bufferStart + Double(keepFrom) / rate
                if Self.rms(buffer) >= options.silenceRMS {
                    let samples = buffer
                    for s in await context.transcribe(samples, languages: languages) {
                        let text = s.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else { continue }
                        let start = bufferStart + s.start, end = bufferStart + s.end
                        continuation.yield(TranscriptSegment(text: text, start: start, end: end, isFinal: isLast || end <= finalBefore))
                    }
                }
                buffer.removeFirst(keepFrom)
                bufferStart = finalBefore
                newSamples = 0
            }

            for await chunk in audio {
                buffer += chunk.samples
                newSamples += chunk.samples.count
                if newSamples >= stepSamples { await transcribeBuffer(isLast: false) }
            }
            if !Task.isCancelled, newSamples > 0 { await transcribeBuffer(isLast: true) }
            context.free() // before finishing, so nothing outlives the consumer
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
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

    public static func rms(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        return (samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)).squareRoot()
    }
}

/// Owns a whisper_context. All calls run on one serial queue, off the Swift concurrency pool.
final class WhisperContext: NSObject, @unchecked Sendable {
    struct Segment {
        var text: String
        var start: TimeInterval
        var end: TimeInterval
    }

    private static let queue = DispatchQueue(label: "dev.nameping.whisper", qos: .userInitiated)
    private static let liveLock = NSLock()
    nonisolated(unsafe) private static let live = NSHashTable<WhisperContext>.weakObjects() // guarded by liveLock

    /// Only touched on `queue` (or in deinit, when nothing else can).
    private var context: OpaquePointer?
    private let threads = Int32(max(1, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)))

    private init(_ context: OpaquePointer) {
        self.context = context
        super.init()
        Self.liveLock.withLock { Self.live.add(self) }
    }

    deinit {
        if let context { whisper_free(context) }
    }

    /// Idempotent. Must not be called from `queue`.
    func free() {
        Self.queue.sync {
            if let context { whisper_free(context) }
            context = nil
        }
    }

    static func freeAll() {
        for context in liveLock.withLock({ live.allObjects }) { context.free() }
    }

    static func load(_ modelURL: URL) async -> WhisperContext? {
        await withCheckedContinuation { continuation in
            queue.async {
                whisper_log_set({ _, _, _ in }, nil) // keep whisper.cpp quiet; never log transcripts
                var params = whisper_context_default_params()
                params.use_gpu = true
                let context = whisper_init_from_file_with_params(modelURL.path, params)
                continuation.resume(returning: context.map(WhisperContext.init))
            }
        }
    }

    func transcribe(_ samples: [Float], languages: [Language]) async -> [Segment] {
        await withCheckedContinuation { continuation in
            Self.queue.async {
                continuation.resume(returning: self.transcribeNow(samples, languages: languages))
            }
        }
    }

    private func transcribeNow(_ samples: [Float], languages: [Language]) -> [Segment] {
        guard let context else { return [] }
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
            guard status == 0 else { return [] }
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
