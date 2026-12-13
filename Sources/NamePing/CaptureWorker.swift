import CoreAudio
import Foundation
import NamePingAudio
import NamePingCore
import NamePingSpeech

/// Only the worker queue reads packets, runs the converter and publishes audio.
/// The owner keeps this object alive until the device and IO proc have stopped.
final class CaptureWorker: @unchecked Sendable {
    static let drainMilliseconds = 50
    let ring: OpaquePointer
    private let converter: TapConverter
    private let gate = SpeechGate()
    var bursts: AsyncStream<SpeechBurst> { gate.bursts }
    private let queue = DispatchQueue(label: "dev.nameping.convert", qos: .userInitiated)
    private let timer: DispatchSourceTimer

    init(converter: TapConverter) throws {
        guard let ring = NPRingCreate() else { throw ZoomAudioTap.TapError.coreAudio("allocate audio ring", -1) }
        self.ring = ring
        self.converter = converter
        timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(Self.drainMilliseconds), leeway: .milliseconds(2))
        timer.setEventHandler { [weak self] in self?.drain() }
        timer.resume()
    }

    /// Grows with every ring overrun or timestamp gap; each one starts a new speech burst.
    var captureGaps: Int { Int(NPRingOverruns(ring)) + queue.sync { gate.gaps } }
    var recognitionBehind: Bool { queue.sync { gate.behind } }
    var lastSoundTime: TimeInterval { queue.sync { gate.lastSound } }

    func stop() {
        timer.cancel()
        queue.sync { gate.finish() }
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
                gate.feed(chunk)
            }
        } catch {
            timer.cancel()
            gate.finish()
        }
    }
}
