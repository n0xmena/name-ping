@preconcurrency import AVFoundation
import Foundation
import NamePingCore
import Speech

/// On-device SpeechAnalyzer + SpeechTranscriber (macOS 26). One analyzer per locale, all fed the
/// same audio; overlapping results are deduped downstream by NameMatcher.
@available(macOS 26, *)
public final class AppleTranscriber: Transcriber, @unchecked Sendable {
    private let locales: [Locale]
    private let hints: [String]
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    /// `hints`: words to bias recognition toward (the user's name and variants).
    public init(locales: [Locale], hints: [String] = []) {
        self.locales = locales
        self.hints = hints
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

    public func start(audio: AsyncStream<AudioChunk>) -> AsyncStream<TranscriptSegment> {
        let (stream, continuation) = AsyncStream.makeStream(of: TranscriptSegment.self)
        let (locales, hints) = (locales, hints)
        let task = Task {
            var lanes: [(analyzer: SpeechAnalyzer, input: AsyncStream<AnalyzerInput>.Continuation, converter: ChunkConverter)] = []
            var resultTasks: [Task<Void, Never>] = []
            for locale in locales {
                let module = SpeechTranscriber(
                    locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: []
                )
                guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]),
                      let converter = ChunkConverter(to: format)
                else { continue }
                let analyzer = SpeechAnalyzer(modules: [module])
                if !hints.isEmpty {
                    let context = AnalysisContext()
                    context.contextualStrings[.general] = hints
                    try? await analyzer.setContext(context)
                }
                let (inputs, input) = AsyncStream.makeStream(of: AnalyzerInput.self)
                do { try await analyzer.start(inputSequence: inputs) } catch { continue }
                resultTasks.append(Task {
                    do {
                        for try await result in module.results {
                            continuation.yield(TranscriptSegment(
                                text: String(result.text.characters),
                                start: result.range.start.seconds,
                                end: result.range.end.seconds,
                                isFinal: result.isFinal
                            ))
                        }
                    } catch {}
                })
                lanes.append((analyzer, input, converter))
            }

            for await chunk in audio {
                for lane in lanes {
                    if let buffer = lane.converter.convert(chunk) { lane.input.yield(AnalyzerInput(buffer: buffer)) }
                }
            }
            for lane in lanes {
                lane.input.finish()
                if Task.isCancelled {
                    await lane.analyzer.cancelAndFinishNow()
                } else {
                    try? await lane.analyzer.finalizeAndFinishThroughEndOfInput()
                }
            }
            for resultTask in resultTasks { await resultTask.value }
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
