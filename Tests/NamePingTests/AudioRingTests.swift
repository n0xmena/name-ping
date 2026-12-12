import AVFoundation
import NamePingAudio
import NamePingCore
import Testing
@testable import NamePing

private final class RingFixture: @unchecked Sendable {
    let ring: OpaquePointer
    init() throws { ring = try #require(NPRingCreate()) }
    deinit { NPRingDestroy(ring) }

    func write(_ index: Int, channels: UInt32 = 1) {
        Self.write(index, to: ring, channels: channels)
    }

    // Invoke the actual IO proc with a synthetic mono callback.
    static func write(_ index: Int, to ring: OpaquePointer, channels: UInt32 = 1) {
        var stamp = AudioTimeStamp()
        stamp.mFlags = .sampleTimeValid
        stamp.mSampleTime = Double(index * 128)
        var data = [Float](repeating: Float(index), count: 128)
        data.withUnsafeMutableBytes { bytes in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: channels, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            var output = AudioBufferList()
            withUnsafePointer(to: &stamp) { time in
                _ = NPCapture(0, time, &list, time, &output, time, UnsafeMutableRawPointer(ring))
            }
        }
    }

    func read() -> Int? {
        var list = AudioBufferList()
        var position = 0.0
        guard NPRingPeek(ring, &list, &position) else { return nil }
        defer { NPRingRelease(ring) }
        let data = list.mBuffers.mData!.assumingMemoryBound(to: Float.self)
        let index = Int(position) / 128
        #expect(list.mBuffers.mDataByteSize == 128 * 4)
        #expect(data[0] == Float(index) && data[127] == Float(index))
        return index
    }
}

@Test func ringCountsOverrunsAndPreservesCapturePositions() throws {
    let fixture = try RingFixture()
    for i in 0..<500 { fixture.write(i) }
    let dropped = Int(NPRingOverruns(fixture.ring))
    #expect(dropped > 0)
    for i in 0..<(500 - dropped) { #expect(fixture.read() == i) }
    #expect(fixture.read() == nil)
    fixture.write(500)
    #expect(fixture.read() == 500)
    fixture.write(501, channels: 2)
    #expect(NPRingInvalid(fixture.ring))
    #expect(fixture.read() == nil)
}

@Test(.timeLimit(.minutes(1))) func concurrentSmallBufferCaptureUnderPressure() async throws {
    let fixture = try RingFixture()
    let producer = Task.detached {
        for i in 0..<20_000 { fixture.write(i) }
    }
    let pressure = Task.detached {
        var total = 0
        for i in 0..<2000 {
            let data = [Int](repeating: i, count: 4096)
            total += data.reduce(0, +)
        }
        return total
    }
    var previous = -1, read = 0
    while read + Int(NPRingOverruns(fixture.ring)) < 20_000 {
        if let index = fixture.read() {
            #expect(index > previous)
            previous = index
            read += 1
        } else { await Task.yield() }
    }
    await producer.value
    #expect(await pressure.value > 0)
    #expect(read > 0 && read + Int(NPRingOverruns(fixture.ring)) == 20_000)
}

@Test func smallCallbacksMaintainConvertedDurationAndGaps() throws {
    for rate in [44_100.0, 48_000.0] {
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
        let converter = try TapConverter(format: format)
        var samples = [Float](repeating: 0.1, count: 128)
        try samples.withUnsafeMutableBytes { data in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 1, mDataByteSize: UInt32(data.count), mData: data.baseAddress))
            var end: Int64 = 0
            for i in 0..<375 {
                if let chunk = try converter.chunk(&list, position: Double(i * 128)) {
                    #expect(chunk.startSample == end)
                    end += Int64(chunk.samples.count)
                }
            }
            #expect(abs(Double(end) - 48_000 * 16_000 / rate) < 64)
            let afterGap = try #require(try converter.chunk(&list, position: 49_280))
            #expect((afterGap.startSample ?? 0) > end + 400)
        }
    }
}

@Test(.timeLimit(.minutes(1))) func workerPublishesAndFinishesAfterIOStops() async throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let worker = try CaptureWorker(converter: TapConverter(format: format))
    for i in 0..<12 { RingFixture.write(i, to: worker.ring) }
    var end: Int64 = 0
    for await burst in worker.bursts {
        worker.stop()
        for await chunk in burst.audio {
            #expect(chunk.startSample == end)
            end += Int64(chunk.samples.count)
        }
    }
    #expect(abs(end - 512) < 32)
    #expect(worker.lastSoundTime.isFinite)
}

@Test func fiftyMillisecondDrainsKeepUpWithSmallCallbacks() throws {
    let fixture = try RingFixture()
    let interval = CaptureWorker.drainMilliseconds
    #expect(interval == 50)
    var written = 0, read = 0
    // Advance a 48 kHz clock in 50 ms steps, rounding up for callbacks in flight.
    for tick in 1...200 {
        let due = (tick * interval * 48 + 127) / 128
        while written < due {
            fixture.write(written)
            written += 1
        }
        while let index = fixture.read() {
            #expect(index == read)
            read += 1
        }
    }
    #expect(NPRingOverruns(fixture.ring) == 0 && read == 3750)
}
