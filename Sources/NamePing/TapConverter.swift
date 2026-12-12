@preconcurrency import AVFoundation
import NamePingCore

/// The configured tap follows any explicitly included physical streams.
final class TapConverter {
    private let inputFormat: AVAudioFormat
    private let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: AudioChunk.sampleRate, channels: 1, interleaved: false
    )!
    private let converter: AVAudioConverter
    private let physicalBuffers: Int

    init(format: AVAudioFormat, physicalBuffers: Int = 0) throws {
        guard format.channelCount == 1, format.commonFormat == .pcmFormatFloat32,
              format.sampleRate > 0, let converter = AVAudioConverter(from: format, to: outputFormat)
        else { throw ZoomAudioTap.TapError.unsupportedFormat }
        converter.primeMethod = .none
        self.converter = converter
        inputFormat = format
        self.physicalBuffers = physicalBuffers
    }

    func convert(_ list: UnsafePointer<AudioBufferList>) throws -> [Float]? {
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard buffers.count == physicalBuffers + 1, buffers[physicalBuffers].mNumberChannels == 1
        else { throw ZoomAudioTap.TapError.unsupportedFormat }
        var mono = AudioBufferList(mNumberBuffers: 1, mBuffers: buffers[physicalBuffers])
        guard mono.mBuffers.mDataByteSize > 0 else { return nil }
        return try withUnsafePointer(to: &mono) { pointer in
            guard let input = AVAudioPCMBuffer(pcmFormat: inputFormat, bufferListNoCopy: pointer, deallocator: nil)
            else { throw ZoomAudioTap.TapError.unsupportedFormat }
            return try convert(input)
        }
    }

    private func convert(_ input: AVAudioPCMBuffer) throws -> [Float]? {
        let capacity = AVAudioFrameCount(Double(input.frameLength) * AudioChunk.sampleRate / inputFormat.sampleRate) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { throw ZoomAudioTap.TapError.unsupportedFormat }

        let cursor = Cursor()
        var error: NSError?
        converter.convert(to: output, error: &error) { requested, status in
            if cursor.offset == input.frameLength {
                status.pointee = .noDataNow
                return nil
            }
            let count = min(requested, input.frameLength - cursor.offset)
            status.pointee = .haveData
            if count == input.frameLength {
                cursor.offset = count
                return input
            }
            guard let part = AVAudioPCMBuffer(pcmFormat: input.format, frameCapacity: count) else {
                status.pointee = .noDataNow
                return nil
            }
            part.frameLength = count
            part.floatChannelData![0].update(from: input.floatChannelData![0] + Int(cursor.offset), count: Int(count))
            cursor.offset += count
            return part
        }
        guard error == nil, cursor.offset == input.frameLength, let channel = output.floatChannelData?[0] else { throw ZoomAudioTap.TapError.unsupportedFormat }
        return output.frameLength > 0 ? Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength))) : nil
    }

    private final class Cursor: @unchecked Sendable { var offset: AVAudioFrameCount = 0 }
}
