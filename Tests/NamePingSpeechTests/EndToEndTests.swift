@preconcurrency import AVFoundation
import Foundation
import NamePingCore
import NamePingSpeech
import Testing

/// Offline end-to-end: AVSpeechSynthesizer → 16 kHz mono Float32 → Transcriber → NameMatcher → MentionEvent.
/// Opt-in (downloads the 488 MB Whisper model on first run): `NAMEPING_E2E=1 scripts/test.sh --filter EndToEnd`
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["NAMEPING_E2E"] == "1"))
struct EndToEndTests {
    static let profile = NameProfile(displayName: "Ananya", variants: ["Anu", "अनन्या", "অনন্যা"])

    struct Clip: Sendable, CustomTestStringConvertible {
        var language: Language
        var text: String
        var mentionsName: Bool
        var testDescription: String { "\(language.displayName) \(mentionsName ? "positive" : "negative")" }
    }

    static let allClips = [
        Clip(language: .english, text: "Hey Ananya, can you share your screen?", mentionsName: true),
        Clip(language: .english, text: "Let's move on to the next item on the agenda.", mentionsName: false),
        Clip(language: .hindi, text: "अनन्या, क्या आप अपनी स्क्रीन शेयर कर सकते हैं?", mentionsName: true),
        Clip(language: .hindi, text: "चलिए अगले विषय पर चलते हैं।", mentionsName: false),
        Clip(language: .bengali, text: "অনন্যা, তুমি কি তোমার স্ক্রিন শেয়ার করতে পারবে?", mentionsName: true),
        Clip(language: .bengali, text: "চলো পরের বিষয়ে যাই।", mentionsName: false),
    ]
    /// Languages without an installed TTS voice are left out (reported by `voicesAvailable`).
    static let clips = allClips.filter { Voices.voice(for: $0.language) != nil }

    @Test func voicesAvailable() {
        for language in Language.allCases {
            print("[e2e] TTS voice for \(language.displayName): \(Voices.voice(for: language)?.language ?? "NONE (skipped)")")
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
        let samples = try await Voices.synthesize(clip.text, language: clip.language)
        let events = Events()
        let pipeline = MentionPipeline(matcher: NameMatcher(profile: Self.profile))
        let start = ProcessInfo.processInfo.systemUptime
        try await pipeline.run(transcriber: transcriber, audio: Self.stream(samples)) { await events.add($0) }

        let elapsed = ProcessInfo.processInfo.systemUptime - start
        let duration = Double(samples.count) / AudioChunk.sampleRate + 1.5
        #if arch(x86_64)
        let cpu = "x86_64"
        #else
        let cpu = "arm64"
        #endif
        print("[e2e] \(cpu) \(label) \(clip.testDescription) RTF including load and padding \(String(format: "%.3f", elapsed / duration))")
        let mentions = await events.all
        if clip.mentionsName {
            #expect(mentions.count == 1, "\(label)")
        } else {
            #expect(mentions.count == 0, "\(label)")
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

enum Voices {
    private static let installed = AVSpeechSynthesisVoice.speechVoices()
    static func voice(for language: Language) -> AVSpeechSynthesisVoice? {
        let voices = installed.filter { $0.language.hasPrefix(language.code + "-") }
        let preferred: [Language: String] = [.english: "en-US", .hindi: "hi-IN", .bengali: "bn-IN"]
        return voices.first { $0.language == preferred[language] && $0.quality == .default } ?? voices.first
    }

    /// Copy synthesized PCM in the callback while its buffer is valid. No audio files.
    static func synthesize(_ text: String, language: Language) async throws -> [Float] {
        let speech = AVSpeechSynthesizer()
        let utterance = AVSpeechUtterance(string: text)
        let selected = try #require(voice(for: language))
        utterance.voice = selected
        let (blocks, output) = AsyncStream.makeStream(of: ([Float], Double).self)
        speech.write(utterance) { buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                output.finish()
                return
            }
            let count = Int(pcm.frameLength)
            if let data = pcm.floatChannelData?[0] {
                output.yield((Array(UnsafeBufferPointer(start: data, count: count)), pcm.format.sampleRate))
            } else if let data = pcm.int16ChannelData?[0] {
                output.yield(((0..<count).map { Float(data[$0]) / 32768 }, pcm.format.sampleRate))
            }
        }
        defer { withExtendedLifetime(speech) {} }
        var samples: [Float] = []
        var rate = 0.0
        for await (block, sampleRate) in blocks {
            samples += block
            rate = sampleRate
        }
        try #require(rate > 0 && !samples.isEmpty)
        let scale = rate / AudioChunk.sampleRate
        return (0..<Int(Double(samples.count) / scale)).map { samples[Int(Double($0) * scale)] }
    }
}
