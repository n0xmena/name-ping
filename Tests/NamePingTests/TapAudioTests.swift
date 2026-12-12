import AVFoundation
import Testing
import NamePingAudio
@testable import NamePing

private func tone(_ hz: Double, rate: Double) -> [Float] {
    (0..<Int(rate / 10)).map { sin(Float(2 * Double.pi * hz * Double($0) / rate)) }
}

private func converted(rate: Double) throws -> [Float] {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
    let converter = try TapConverter(format: format)
    var tap = tone(1000, rate: rate)
    return try tap.withUnsafeMutableBytes { speech in
        var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
            mNumberChannels: 1, mDataByteSize: UInt32(speech.count), mData: speech.baseAddress))
        return try #require(try converter.chunk(&list, position: 0)).samples
    }
}

@Test func convertsOnlyConfiguredTapTone() throws {
    let mono = try converted(rate: 48_000)
    #expect(abs(mono.count - 1600) < 64)
    let crossings = zip(mono, mono.dropFirst()).filter { $0 <= 0 && $1 > 0 }.count
    #expect((95...102).contains(crossings))
}

@Test func tapOnlyRejectsUnexpectedInput() throws {
    let ring = try #require(NPRingCreate())
    defer { NPRingDestroy(ring) }
    let list = AudioBufferList.allocate(maximumBuffers: 2)
    defer { free(list.unsafeMutablePointer) }
    list.unsafeMutablePointer.pointee.mNumberBuffers = 2
    var stamp = AudioTimeStamp()
    var output = AudioBufferList()
    var samples = tone(1000, rate: 48_000)
    samples.withUnsafeMutableBytes { data in
        for i in 0..<2 {
            list[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(data.count), mData: data.baseAddress)
        }
        withUnsafePointer(to: &stamp) { time in
            _ = NPCapture(0, time, list.unsafePointer, time, &output, time, UnsafeMutableRawPointer(ring))
        }
    }
    #expect(NPRingInvalid(ring) && NPRingWritten(ring) == 0)
}

@Test func routeAndCallbackWatchdog() throws {
    let external = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let internalOutput = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
    let start = CaptureRoute(output: 1, format: external)
    let replacement = CaptureRoute(output: 2, format: internalOutput)
    var health = CaptureHealth(route: start, now: 0)
    health.heardSound(at: 1)
    #expect(health.active(at: 10))
    #expect(!health.active(at: 11))
    #expect(health.needsRestart(route: start, callbacks: 10, now: 1) == false)
    #expect(health.needsRestart(route: start, callbacks: 10, now: 11) == true)
    #expect(health.needsRestart(route: nil, callbacks: 11, now: 12) == true)
    #expect(health.needsRestart(route: CaptureRoute(output: 1, format: internalOutput), callbacks: 12, now: 13) == true)
    #expect(health.needsRestart(route: replacement, callbacks: 13, now: 14) == true)
    health = CaptureHealth(route: replacement, now: 14)
    #expect(health.needsRestart(route: replacement, callbacks: 1, now: 15) == false)
    for rate in [48_000.0, 44_100.0] {
        let samples = try converted(rate: rate)
        #expect(abs(samples.count - 1600) < 64)
    }
}
