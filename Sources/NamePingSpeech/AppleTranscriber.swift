@preconcurrency import AVFoundation
import Foundation
import NamePingCore
import Speech

/// On-device SpeechAnalyzer + SpeechTranscriber (macOS 26). One analyzer per locale, all fed the
/// same audio; overlapping results are deduped downstream by NameMatcher.
@available(macOS 26, *)
public final class AppleTranscriber: Transcriber, @unchecked Sendable {
    private let locales: [Locale]
    private let makeLane: @Sendable (Locale) async -> AppleLane?
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    /// `hints`: words to bias recognition toward (the user's name and variants).
    public init(locales: [Locale], hints: [String] = []) {
        self.locales = locales
        self.makeLane = { await AppleLane.live(locale: $0, hints: hints) }
    }

    init(locales: [Locale], makeLane: @escaping @Sendable (Locale) async -> AppleLane?) {
        self.locales = locales
        self.makeLane = makeLane
    }

    /// The SpeechTranscriber locale for `language`, or nil if this Mac doesn't support it.
    public static func supportedLocale(for language: Language) async -> Locale? {
        let wanted = Locale(identifier: language.localeIdentifier)
        let supported = await SpeechTranscriber.supportedLocales
        return supported.first { $0.identifier(.bcp47) == wanted.identifier(.bcp47) }
            ?? supported.first { $0.language.languageCode == wanted.language.languageCode }
    }

    /// Downloads the on-device model assets for `locale` if they aren't installed yet.
    public static func installAssets(for locale: Locale) async throws {
        let module = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await request.downloadAndInstall()
        }
    }

    public func start(audio: AsyncStream<AudioChunk>) -> TranscriptStream {
        let (stream, continuation) = TranscriptStream.makeStream()
        let (locales, makeLane) = (locales, makeLane)
        let task = Task {
            var lanes: [(String, LaneSlot)] = []
            do {
                guard !locales.isEmpty else { throw SpeechFailure.ended }
                for locale in locales {
                    try Task.checkCancellation()
                    guard let lane = await makeLane(locale) else { throw SpeechFailure.appleLocale(locale.identifier) }
                    lanes.append((locale.identifier, LaneSlot(lane) { await makeLane(locale) }))
                    do { try await lane.start() }
                    catch { throw SpeechFailure.appleLocale(locale.identifier) }
                }
            } catch {
                for (_, lane) in lanes { try? await lane.finish(true) }
                continuation.finish(throwing: error)
                return
            }
            let failure = await Self.recognize(lanes: lanes, audio: audio, output: continuation)
            continuation.finish(throwing: failure)
        }
        continuation.onTermination = { _ in task.cancel() }
        lock.withLock {
            self.task?.cancel()
            self.task = task
        }
        return stream
    }

    private enum Completion: Sendable {
        case inputEnded, resultsEnded(String), failed(String)
    }

    private static func recognize(lanes: [(String, LaneSlot)], audio: AsyncStream<AudioChunk>,
                                  output: TranscriptStream.Continuation) async -> SpeechFailure? {
        await withTaskGroup(of: Completion.self) { group in
            for (id, lane) in lanes {
                group.addTask {
                    do { try await lane.results(output); return .resultsEnded(id) }
                    catch { return .failed(id) }
                }
            }
            group.addTask {
                for await chunk in audio {
                    guard !Task.isCancelled else { break }
                    for (id, lane) in lanes {
                        do { try await lane.send(chunk) }
                        catch { return .failed(id) }
                    }
                }
                return .inputEnded
            }

            var draining = false
            var failure: SpeechFailure?
            while let event = await group.next() {
                if Task.isCancelled { break }
                switch event {
                case .inputEnded:
                    draining = true
                    for (id, lane) in lanes {
                        do { try await lane.finish(false) }
                        catch { failure = .appleLocale(id) }
                    }
                case .resultsEnded where draining: continue
                case .resultsEnded(let id), .failed(let id): failure = .appleLocale(id)
                }
                if failure != nil { break }
            }
            group.cancelAll()
            if !draining {
                for (_, lane) in lanes { try? await lane.finish(true) }
            }
            return failure
        }
    }

    public func stop() {
        lock.withLock {
            task?.cancel()
            task = nil
        }
    }
}

struct AppleLane: Sendable {
    var start: @Sendable () async throws -> Void
    var send: @Sendable (AudioChunk) throws -> Void
    var results: @Sendable (TranscriptStream.Continuation) async throws -> Void
    var finish: @Sendable (_ cancel: Bool) async throws -> Void

    @available(macOS 26, *)
    static func live(locale: Locale, hints: [String]) async -> Self? {
        let module = SpeechTranscriber(
            locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [.audioTimeRange]
        )
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]),
              let converter = ChunkConverter(to: format) else { return nil }
        let analyzer = SpeechAnalyzer(modules: [module])
        if !hints.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = hints
            try? await analyzer.setContext(context)
        }
        let input = LaneInput<AnalyzerInput>()
        return Self(start: {
            try await analyzer.start(inputSequence: input.stream)
        }, send: { chunk in
            if let buffer = converter.convert(chunk) {
                let time = chunk.startSample.map { CMTime(value: $0, timescale: 16_000) }
                try input.send(AnalyzerInput(buffer: buffer, bufferStartTime: time))
            }
        }, results: { output in
            for try await result in module.results {
                var segment = TranscriptSegment(text: String(result.text.characters),
                    start: result.range.start.seconds, end: result.range.end.seconds, isFinal: result.isFinal, lane: locale.identifier)
                for run in result.text.runs {
                    guard let time = run.audioTimeRange, time.start.seconds.isFinite, time.end.seconds.isFinite,
                          time.end.seconds >= time.start.seconds else { continue }
                    let words = result.text[run.range].characters.split { !$0.isLetter && !$0.isNumber }
                    segment.wordTimes += Array(repeating: time.start.seconds...time.end.seconds, count: words.count)
                }
                output.yield(segment)
            }
        }, finish: { cancel in
            input.finish()
            if cancel { await analyzer.cancelAndFinishNow() }
            else { try await analyzer.finalizeAndFinishThroughEndOfInput() }
        })
    }
}

/// Converts 16 kHz mono Float32 chunks to the analyzer's preferred format.
final class ChunkConverter: @unchecked Sendable {
    private let source = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: AudioChunk.sampleRate, channels: 1, interleaved: false
    )!
    private let target: AVAudioFormat
    private let converter: AVAudioConverter?

    init?(to target: AVAudioFormat) {
        self.target = target
        if target == source {
            converter = nil
        } else {
            guard let converter = AVAudioConverter(from: source, to: target) else { return nil }
            self.converter = converter
        }
    }

    func convert(_ chunk: AudioChunk) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(chunk.samples.count)
        guard frames > 0, let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: frames) else { return nil }
        input.frameLength = frames
        chunk.samples.withUnsafeBufferPointer { input.floatChannelData![0].update(from: $0.baseAddress!, count: Int(frames)) }
        guard let converter else { return input }

        let capacity = AVAudioFrameCount(Double(frames) * target.sampleRate / source.sampleRate) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
        let fed = FedFlag()
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if fed.value {
                status.pointee = .noDataNow
                return nil
            }
            fed.value = true
            status.pointee = .haveData
            return input
        }
        return error == nil && output.frameLength > 0 ? output : nil
    }

    private final class FedFlag: @unchecked Sendable { var value = false }
}
