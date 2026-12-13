// Link against the same release objects as the app. Only timings and counts leave this process.
import AVFoundation
import AppKit
import NamePingCore
import NamePingSpeech
import Speech
import whisper

private let locale = Locale(identifier: "en_US")
private func now() -> Double { ProcessInfo.processInfo.systemUptime }

@main
struct Bench {
    static func main() async throws {
        let args = CommandLine.arguments
        let mode = args[1]
        if mode == "menu" {
            let app = Process()
            app.executableURL = URL(fileURLWithPath: args[2])
            app.arguments = ["-NPDefaultsSuite", args[3], "-NPDemoMentions", "YES"]
            app.standardOutput = FileHandle.nullDevice
            let start = now()
            try app.run()
            defer { app.terminate() }
            while now() - start < 5 {
                if NSRunningApplication(processIdentifier: app.processIdentifier)?.isFinishedLaunching == true {
                    print(app.processIdentifier, (now() - start) * 1000)
                    fflush(stdout)
                    _ = readLine() // keep the measured PID alive for idle sampling
                    return
                }
                try await Task.sleep(for: .milliseconds(5))
            }
            app.terminate()
            exit(5)
        }

        let apple = args[2] == "apple"
        if mode == "load" {
            if apple {
                let start = now()
                #if GATED
                let attributes: Set<SpeechTranscriber.ResultAttributeOption> = [.audioTimeRange]
                #else
                let attributes: Set<SpeechTranscriber.ResultAttributeOption> = []
                #endif
                let module = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                    reportingOptions: [.volatileResults], attributeOptions: attributes)
                let analyzer = SpeechAnalyzer(modules: [module])
                let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module])
                try await analyzer.prepareToAnalyze(in: format)
                print((now() - start) * 1000)
                await analyzer.cancelAndFinishNow()
            } else {
                whisper_log_set({ _, _, _ in }, nil)
                var params = whisper_context_default_params()
                params.use_gpu = true
                let path = WhisperModel.localURL.path
                let start = now()
                guard let context = whisper_init_from_file_with_params(path, params) else { exit(2) }
                print((now() - start) * 1000)
                whisper_free(context)
            }
            return
        }

        let file = try AVAudioFile(forReading: URL(fileURLWithPath: args[3]))
        let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: pcm)
        precondition(pcm.format.sampleRate == 16000 && pcm.format.channelCount == 1)
        let data = pcm.floatChannelData![0]
        let count = Int(pcm.frameLength)
        guard let onset = (0..<count).first(where: { abs(data[$0]) > 0.01 }) else { exit(3) }
        var samples = [Float](repeating: 0, count: 4800)
        if mode == "silence" {
            samples = [Float](repeating: 0, count: 320)
        } else {
            samples += Array(UnsafeBufferPointer(start: data, count: count))
            let length = mode == "clip" ? 112000 : (samples.count + 319) / 320 * 320
            samples += [Float](repeating: 0, count: length - samples.count)
        }
        let profile = NameProfile(displayName: "Martin", variants: ["Ann"], engine: apple ? .apple : .whisper)
        let pipeline = MentionPipeline(matcher: NameMatcher(profile: profile))
        let engine: any Transcriber = apple
            ? AppleTranscriber(locales: [locale], hints: profile.allNames)
            : WhisperTranscriber(modelURL: WhisperModel.localURL, languages: [.english])
        let start = now()
        let mention: @Sendable (MentionEvent) async -> Void = { event in
            let elapsed = now() - start - Double(4800 + onset) / 16000
            print(event.matchedVariant == "Martin" ? 0 : 1, elapsed * 1000)
            fflush(stdout)
        }
        #if GATED
        let gate = SpeechGate()
        let bursts = gate.bursts
        let consumer = Task {
            for await burst in bursts {
                do { try await pipeline.run(transcriber: engine, audio: burst.audio, onMention: mention) }
                catch { exit(4) }
            }
        }
        #else
        let (audio, input) = AsyncStream.makeStream(of: AudioChunk.self)
        let consumer = Task {
            await pipeline.run(transcriber: engine, audio: audio, onMention: mention)
        }
        #endif

        // Play one 20 ms block per deadline, without routing anything to speakers or a mic.
        var offset = 0
        repeat {
            for i in stride(from: 0, to: samples.count, by: 320) {
                offset += 320
                let delay = start + Double(offset) / 16000 - now()
                if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
                let chunk = AudioChunk(samples: Array(samples[i..<i + 320]))
                #if GATED
                gate.feed(chunk)
                #else
                input.yield(chunk)
                #endif
            }
        } while mode != "clip"
        #if GATED
        gate.finish()
        #else
        input.finish()
        #endif
        await consumer.value
    }
}
