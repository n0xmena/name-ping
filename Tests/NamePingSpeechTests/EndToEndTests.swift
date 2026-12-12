@preconcurrency import AVFoundation
import Foundation
import NamePingCore
import NamePingSpeech
import Testing

/// Offline end-to-end: `say` → 16 kHz mono Float32 → Transcriber → NameMatcher → MentionEvent.
/// Opt-in (downloads the 488 MB Whisper model on first run): `NAMEPING_E2E=1 scripts/test.sh --filter EndToEnd`
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["NAMEPING_E2E"] == "1"))
struct EndToEndTests {
    static let profile = NameProfile(displayName: "Sayantan", variants: ["Sayan", "सायन्तन", "সায়ন্তন"])

    struct Clip: Sendable, CustomTestStringConvertible {
        var language: Language
        var text: String
        var mentionsName: Bool
        var testDescription: String { "\(language.displayName) \(mentionsName ? "positive" : "negative")" }
    }

    static let allClips = [
        Clip(language: .english, text: "Hey Sayantan, can you share your screen?", mentionsName: true),
        Clip(language: .english, text: "Let's move on to the next item on the agenda.", mentionsName: false),
        Clip(language: .hindi, text: "सायन्तन, क्या आप अपनी स्क्रीन शेयर कर सकते हैं?", mentionsName: true),
        Clip(language: .hindi, text: "चलिए अगले विषय पर चलते हैं।", mentionsName: false),
        Clip(language: .bengali, text: "সায়ন্তন, তুমি কি তোমার স্ক্রিন শেয়ার করতে পারবে?", mentionsName: true),
        Clip(language: .bengali, text: "চলো পরের বিষয়ে যাই।", mentionsName: false),
    ]
    /// Languages without an installed TTS voice are left out (reported by `voicesAvailable`).
    static let clips = allClips.filter { Voices.voice(for: $0.language) != nil }

    @Test func voicesAvailable() {
        for language in Language.allCases {
            print("[e2e] TTS voice for \(language.displayName): \(Voices.voice(for: language) ?? "NONE (skipped)")")
        }
        #expect(Voices.voice(for: .english) != nil)
    }

    /// The shipped model, or `NAMEPING_E2E_MODEL` (a local ggml file) for comparing models.
    static func whisperModel() async throws -> URL {
        if let path = ProcessInfo.processInfo.environment["NAMEPING_E2E_MODEL"] { return URL(fileURLWithPath: path) }
        return try await WhisperModel.ensureInstalled()
    }

    @Test(arguments: clips)
    func whisperFixedLanguage(_ clip: Clip) async throws {
        let model = try await Self.whisperModel()
        let transcriber = WhisperTranscriber(modelURL: model, languages: [clip.language])
        try await Self.expectingBengaliLimit(clip) {
            try await check(clip, transcriber: transcriber, label: "whisper[\(clip.language.code)]")
        }
    }

    /// ggml-small can't transcribe the Bengali TTS clip (its output isn't even Bengali script), so
    /// the Bengali positive is a recorded known issue, not a pass. The negative still must pass.
    static func expectingBengaliLimit(_ clip: Clip, _ body: () async throws -> Void) async throws {
        if clip.language == .bengali, clip.mentionsName {
            await withKnownIssue("whisper ggml-small does not transcribe Bengali speech usably") { try await body() }
        } else {
            try await body()
        }
    }

    @Test(arguments: clips.filter(\.mentionsName))
    func whisperAutoDetectAmongSelectedLanguages(_ clip: Clip) async throws {
        let model = try await Self.whisperModel()
        let transcriber = WhisperTranscriber(modelURL: model, languages: Language.allCases)
        try await Self.expectingBengaliLimit(clip) {
            try await check(clip, transcriber: transcriber, label: "whisper[auto]")
        }
    }

    @Test(arguments: clips)
    func apple(_ clip: Clip) async throws {
        let resolved = await SpeechEngineResolver.resolve(.apple, languages: [clip.language])
        guard resolved.engine == .apple else {
            print("[e2e] apple[\(clip.language.code)] falls back: \(resolved.fallbackReason ?? "-")")
            #expect(resolved.fallbackReason != nil)
            return
        }
        guard #available(macOS 26, *) else { return }
        for locale in resolved.appleLocales { try await AppleTranscriber.installAssets(for: locale) }
        try await check(clip, transcriber: AppleTranscriber(locales: resolved.appleLocales, hints: Self.profile.allNames), label: "apple[\(clip.language.code)]")
    }

    // MARK: Helpers

    private func check(_ clip: Clip, transcriber: any Transcriber, label: String) async throws {
        let samples = try Voices.synthesize(clip.text, language: clip.language)
        let recorder = SegmentRecorder(transcriber)
        let events = Events()
        let pipeline = MentionPipeline(matcher: NameMatcher(profile: Self.profile))
        await pipeline.run(transcriber: recorder, audio: Self.stream(samples)) { await events.add($0) }

        let mentions = await events.all
        print("[e2e] \(label) \(clip.testDescription): heard \(recorder.finalTexts) → \(mentions.map(\.matchedVariant))")
        if clip.mentionsName {
            #expect(mentions.count == 1, "\(label) heard \(recorder.finalTexts)")
        } else {
            #expect(mentions.isEmpty, "\(label) heard \(recorder.finalTexts)")
        }
    }

    /// 0.5 s silence + clip + 1 s silence, in 100 ms chunks.
    private static func stream(_ samples: [Float]) -> AsyncStream<AudioChunk> {
        let rate = Int(AudioChunk.sampleRate)
        let padded = [Float](repeating: 0, count: rate / 2) + samples + [Float](repeating: 0, count: rate)
        let (stream, continuation) = AsyncStream.makeStream(of: AudioChunk.self)
        for start in stride(from: 0, to: padded.count, by: rate / 10) {
            continuation.yield(AudioChunk(samples: Array(padded[start..<min(start + rate / 10, padded.count)])))
        }
        continuation.finish()
        return stream
    }
}

private actor Events {
    var all: [MentionEvent] = []
    func add(_ e: MentionEvent) { all.append(e) }
}

/// Passes segments through and remembers them for the test log (`~` marks partial segments).
private final class SegmentRecorder: Transcriber, @unchecked Sendable {
    private let inner: any Transcriber
    private let lock = NSLock()
    private var texts: [String] = []

    init(_ inner: any Transcriber) { self.inner = inner }

    var finalTexts: [String] { lock.withLock { texts } }

    func start(audio: AsyncStream<AudioChunk>) -> AsyncStream<TranscriptSegment> {
        let segments = inner.start(audio: audio)
        let (stream, continuation) = AsyncStream.makeStream(of: TranscriptSegment.self)
        Task {
            for await segment in segments {
                let mark = segment.isFinal ? "" : "~"
                lock.withLock { texts.append("\(mark)[\(String(format: "%.1f-%.1f", segment.start, segment.end))] \(segment.text)") }
                continuation.yield(segment)
            }
            continuation.finish()
        }
        return stream
    }

    func stop() { inner.stop() }
}

enum Voices {
    private static let preferred: [Language: [String]] = [
        .english: ["Samantha", "Alex", "Daniel", "Karen", "Eddy (English (US))"],
        .hindi: ["Lekha"],
        .bengali: ["Piya"],
    ]

    /// Installed `say` voices as (name, locale).
    private static let installed: [(name: String, locale: String)] = {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = ["-v", "?"]
        let pipe = Pipe()
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return [] }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return output.split(separator: "\n").compactMap { line in
            guard let match = line.firstMatch(of: /^(.+?)\s{2,}([a-z]{2,3}_[A-Z]{2})\s/) else { return nil }
            return (String(match.1), String(match.2))
        }
    }()

    static func voice(for language: Language) -> String? {
        let names = installed.filter { $0.locale.hasPrefix(language.code + "_") }.map(\.name)
        return preferred[language]?.first(where: names.contains) ?? (language == .english ? nil : names.first)
    }

    /// Speaks `text` to a temporary 16 kHz mono Float32 WAV, reads it back, deletes it.
    static func synthesize(_ text: String, language: Language) throws -> [Float] {
        let voiceName = try #require(Self.voice(for: language))
        let url = FileManager.default.temporaryDirectory.appending(path: "nameping-e2e-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = ["-v", voiceName, "--file-format=WAVE", "--data-format=LEF32@16000", "-o", url.path, text]
        try process.run()
        process.waitUntilExit()
        try #require(process.terminationStatus == 0)

        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        try #require(format.sampleRate == AudioChunk.sampleRate && format.channelCount == 1)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let channel = try #require(buffer.floatChannelData?[0])
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }
}
