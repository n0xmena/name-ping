import Foundation
import NamePingCore
import os
import NamePingSpeech

/// One continuous speech interval. Closing input lets the engine finalize and release its context.
final class SpeechBurst: Sendable {
    let audio: AsyncStream<AudioChunk>
    fileprivate let input: AsyncStream<AudioChunk>.Continuation
    private let completion = NSLock()
    private nonisolated(unsafe) var closed = false
    private let reading: OSAllocatedUnfairLock<Bool>
    var ended: Bool { completion.withLock { closed } }

    fileprivate init(reading: OSAllocatedUnfairLock<Bool>) {
        self.reading = reading
        (audio, input) = AsyncStream.makeStream(of: AudioChunk.self, bufferingPolicy: .bufferingNewest(1500))
    }

    /// Call when the engine starts reading. Overflow before then (model download, asset install)
    /// only drops the oldest queued speech; it is not a recognition backlog.
    func startReading() { reading.withLock { $0 = true } }

    fileprivate func close() {
        completion.withLock { closed = true }
        input.finish()
    }
}

/// Confined to the conversion queue. Only wake the speech consumer for non-silent audio.
final class SpeechGate {
    private let output: AsyncStream<SpeechBurst>.Continuation
    let bursts: AsyncStream<SpeechBurst>
    private var current: SpeechBurst?
    private var preRoll: [AudioChunk] = []
    private var pending: [Float] = []
    private var position: Int64 = 0
    private var quietBlocks = 0
    private let reading = OSAllocatedUnfairLock(initialState: false)
    /// Capture discontinuities. Each one closes the burst; it is not a recognition failure.
    private(set) var gaps = 0
    /// Recognition dropped queued speech after the engine started reading.
    private(set) var behind = false
    private(set) var started = 0
    private(set) var lastSound = -TimeInterval.infinity
    var active: Bool { current != nil }
    var retainedSamples: Int { pending.count + preRoll.reduce(0) { $0 + $1.samples.count } }

    init() {
        (bursts, output) = AsyncStream.makeStream(of: SpeechBurst.self, bufferingPolicy: .bufferingNewest(2))
    }

    func feed(_ chunk: AudioChunk) {
        if let start = chunk.startSample, start != position + Int64(pending.count) {
            gaps += 1
            flush()
            preRoll.removeAll()
            position = start
        }
        pending += chunk.samples
        while pending.count >= 320 {
            process(Array(pending.prefix(320)))
            pending.removeFirst(320)
        }
    }

    private func process(_ samples: [Float]) {
        var chunk = AudioChunk(samples: samples, startSample: position)
        position += Int64(samples.count)
        if WhisperTranscriber.rms(samples) > 0.003 {
            lastSound = ProcessInfo.processInfo.systemUptime
            quietBlocks = 0
            if current == nil {
                let burst = SpeechBurst(reading: reading)
                current = burst
                started += 1
                if case .dropped = output.yield(burst) { dropped() }
            }
            for prior in preRoll { submit(prior) }
            preRoll.removeAll(keepingCapacity: true)
        } else {
            // Keep two seconds of tail for final words. Hold the idle engine for five
            // minutes without submitting silence, retaining only the next pre-roll.
            if current != nil { quietBlocks += 1 }
            if quietBlocks == 5 * 60 * 50 {
                current?.close()
                current = nil
            }
            if current == nil || quietBlocks > 100 {
                preRoll.append(chunk)
                if preRoll.count > 15 { preRoll.removeFirst() }
                return
            }
            chunk.endsUtterance = quietBlocks == 100
        }
        submit(chunk)
    }

    private func submit(_ chunk: AudioChunk) {
        if case .dropped = current?.input.yield(chunk) { dropped() }
    }

    private func dropped() {
        if reading.withLock({ $0 }) { behind = true }
    }

    private func flush() {
        if !pending.isEmpty { process(pending); pending.removeAll() }
        current?.close()
        current = nil
    }

    func finish() {
        flush()
        output.finish()
    }
}
