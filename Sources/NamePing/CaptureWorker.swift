import CoreAudio
import Foundation
import NamePingAudio
import NamePingCore
import NamePingSpeech

/// Only the worker queue reads packets, runs the converter and publishes audio.
/// The owner keeps this object alive until the device and IO proc have stopped.
final class CaptureWorker: @unchecked Sendable {
    let ring: OpaquePointer
    private let converter: TapConverter
    private let output: AsyncStream<AudioChunk>.Continuation
    private let queue = DispatchQueue(label: "dev.nameping.convert", qos: .userInitiated)
    private let timer: DispatchSourceTimer
    private var lastSound = -TimeInterval.infinity

    init(converter: TapConverter, output: AsyncStream<AudioChunk>.Continuation) throws {
        guard let ring = NPRingCreate() else { throw ZoomAudioTap.TapError.coreAudio("allocate audio ring", -1) }
        self.ring = ring
        self.converter = converter
        self.output = output
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.drain() }
        timer.resume()
    }

    var lastSoundTime: TimeInterval { queue.sync { lastSound } }

    func stop() {
        timer.cancel()
        queue.sync { output.finish() }
    }

    deinit { NPRingDestroy(ring) }

    private func drain() {
        do {
            guard !NPRingInvalid(ring) else { throw ZoomAudioTap.TapError.unsupportedFormat }
            var list = AudioBufferList()
            var position = 0.0
            // Limit a single turn even if the producer keeps filling the ring.
            for _ in 0..<128 {
                guard NPRingPeek(ring, &list, &position) else { break }
                defer { NPRingRelease(ring) }
                guard let chunk = try converter.chunk(&list, position: position) else { continue }
                if WhisperTranscriber.rms(chunk.samples) > 0.003 {
                    lastSound = ProcessInfo.processInfo.systemUptime
                }
                if case .terminated = output.yield(chunk) { timer.cancel(); return }
            }
        } catch {
            timer.cancel()
            output.finish()
        }
    }
}
