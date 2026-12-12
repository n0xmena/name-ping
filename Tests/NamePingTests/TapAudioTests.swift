import AVFoundation
import Testing
@testable import NamePing

private func tone(_ hz: Double, rate: Double) -> [Float] {
    (0..<Int(rate / 10)).map { sin(Float(2 * Double.pi * hz * Double($0) / rate)) }
}

private func converted(rate: Double, duplex: Bool) throws -> [Float] {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1))
    let converter = try TapConverter(format: format, physicalBuffers: duplex ? 1 : 0)
    let list = AudioBufferList.allocate(maximumBuffers: 2)
    defer { free(list.unsafeMutablePointer) }
    var hardware = tone(300, rate: rate)
    var tap = tone(1000, rate: rate)
    return try hardware.withUnsafeMutableBytes { mic in
        try tap.withUnsafeMutableBytes { speech in
            list.unsafeMutablePointer.pointee.mNumberBuffers = duplex ? 2 : 1
            if duplex { list[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(mic.count), mData: mic.baseAddress) }
            list[duplex ? 1 : 0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(speech.count), mData: speech.baseAddress)
            return try #require(try converter.convert(list.unsafePointer))
        }
    }
}

@Test func convertsOnlyConfiguredTapTone() throws {
    let duplex = try converted(rate: 48_000, duplex: true)
    let mono = try converted(rate: 48_000, duplex: false)
    #expect(duplex == mono)
    #expect(abs(mono.count - 1600) < 64)
    let crossings = zip(mono, mono.dropFirst()).filter { $0 <= 0 && $1 > 0 }.count
    #expect((95...102).contains(crossings))
}

@Test func tapOnlyRejectsUnexpectedInput() throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
    let converter = try TapConverter(format: format)
    let list = AudioBufferList.allocate(maximumBuffers: 2)
    defer { free(list.unsafeMutablePointer) }
    list.unsafeMutablePointer.pointee.mNumberBuffers = 2
    #expect(throws: ZoomAudioTap.TapError.self) { try converter.convert(list.unsafePointer) }
}
