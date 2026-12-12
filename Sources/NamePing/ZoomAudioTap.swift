@preconcurrency import AVFoundation
import CoreAudio
import NamePingCore

/// Captures only Zoom's audio output with a Core Audio process tap (macOS 14.2+) and delivers it
/// as 16 kHz mono Float32 chunks. Audio stays in memory; nothing is written to disk.
final class ZoomAudioTap: @unchecked Sendable {
    enum TapError: LocalizedError {
        case noZoomAudioProcess
        case coreAudio(String, OSStatus)
        case unsupportedFormat

        var errorDescription: String? {
            switch self {
            case .noZoomAudioProcess: "Zoom has no audio process yet"
            case let .coreAudio(step, status): "Audio capture failed (\(step), \(status))"
            case .unsupportedFormat: "Unsupported Zoom audio format"
            }
        }
    }

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "dev.nameping.audiotap", qos: .userInitiated)
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var continuation: AsyncStream<AudioChunk>.Continuation?
    private var converter: AVAudioConverter?
    private var inputFormat: AVAudioFormat?
    private let outputFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: AudioChunk.sampleRate, channels: 1, interleaved: false
    )!

    func start(processes: [AudioObjectID]) throws -> AsyncStream<AudioChunk> {
        do {
            return try startTap(processes: processes)
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        // Take ownership under the lock, but tear down outside it: AudioDeviceStop waits for an
        // in-flight IO callback, and that callback takes the same lock.
        let (tap, aggregate, procID, continuation) = lock.withLock {
            defer {
                tapID = AudioObjectID(kAudioObjectUnknown)
                aggregateID = AudioObjectID(kAudioObjectUnknown)
                ioProcID = nil
                self.continuation = nil
                converter = nil
                inputFormat = nil
            }
            return (tapID, aggregateID, ioProcID, self.continuation)
        }
        if aggregate != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregate, procID)
                AudioDeviceDestroyIOProcID(aggregate, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregate)
        }
        if tap != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tap)
        }
        continuation?.finish()
    }

    deinit { stop() }

    // MARK: Setup

    private func startTap(processes: [AudioObjectID]) throws -> AsyncStream<AudioChunk> {
        guard !processes.isEmpty else { throw TapError.noZoomAudioProcess }

        let description = CATapDescription(monoMixdownOfProcesses: processes)
        description.uuid = UUID()
        description.name = "NamePing Zoom tap"
        description.isPrivate = true
        description.muteBehavior = .unmuted

        var tap = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateProcessTap(description, &tap), "create tap")
        lock.withLock { tapID = tap }

        let outputUID = try Self.defaultOutputDeviceUID()
        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey: "NamePing Zoom tap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        var aggregate = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &aggregate), "create aggregate device")
        lock.withLock { aggregateID = aggregate }

        var asbd = AudioStreamBasicDescription()
        try Self.getProperty(tap, kAudioTapPropertyFormat, into: &asbd, "read tap format")
        guard let inputFormat = AVAudioFormat(streamDescription: &asbd),
              let converter = AVAudioConverter(from: inputFormat, to: outputFormat)
        else { throw TapError.unsupportedFormat }

        let (stream, continuation) = AsyncStream.makeStream(of: AudioChunk.self, bufferingPolicy: .bufferingNewest(64))
        lock.withLock {
            self.inputFormat = inputFormat
            self.converter = converter
            self.continuation = continuation
        }

        var procID: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregate, queue) { [weak self] _, input, _, _, _ in
            self?.process(input)
        }, "create IO proc")
        lock.withLock { ioProcID = procID }
        try check(AudioDeviceStart(aggregate, procID), "start device")
        return stream
    }

    // MARK: IO (runs on `queue`)

    private func process(_ bufferList: UnsafePointer<AudioBufferList>) {
        guard let (inputFormat, converter, continuation) = lock.withLock({ () -> (AVAudioFormat, AVAudioConverter, AsyncStream<AudioChunk>.Continuation)? in
            guard let f = self.inputFormat, let c = self.converter, let k = self.continuation else { return nil }
            return (f, c, k)
        }) else { return }

        guard let input = AVAudioPCMBuffer(pcmFormat: inputFormat, bufferListNoCopy: bufferList, deallocator: nil),
              input.frameLength > 0
        else { return }
        let capacity = AVAudioFrameCount(Double(input.frameLength) * AudioChunk.sampleRate / inputFormat.sampleRate) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: capacity) else { return }

        let fed = FedFlag()
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if fed.value {
                status.pointee = .noDataNow
                return nil
            }
            fed.value = true
            status.pointee = .haveData
            return input
        }
        guard error == nil, output.frameLength > 0, let channel = output.floatChannelData?[0] else { return }
        continuation.yield(AudioChunk(samples: Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))))
    }

    private final class FedFlag: @unchecked Sendable { var value = false }

    // MARK: Core Audio helpers

    private func check(_ status: OSStatus, _ step: String) throws {
        guard status == noErr else { throw TapError.coreAudio(step, status) }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func getProperty<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, into value: inout T, _ step: String) throws {
        var address = address(selector)
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
        guard status == noErr else { throw TapError.coreAudio(step, status) }
    }

    private static func stringProperty(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var value: Unmanaged<CFString>?
        guard (try? getProperty(object, selector, into: &value, "read string")) != nil else { return nil }
        return value?.takeRetainedValue() as String?
    }

    /// Core Audio process objects belonging to Zoom.
    static func zoomProcessObjects() throws -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size)
        guard status == noErr else { throw TapError.coreAudio("list processes", status) }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        status = AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids)
        guard status == noErr else { throw TapError.coreAudio("list processes", status) }
        let clients = ZoomProcess.runningClients()
        let records = ids.compactMap { id -> ZoomProcess? in
            var pid: pid_t = 0
            guard let bundleID = stringProperty(id, kAudioProcessPropertyBundleID),
                  bundleID == ZoomProcess.clientID || bundleID == ZoomProcess.meetingID,
                  (try? getProperty(id, kAudioProcessPropertyPID, into: &pid, "read process PID")) != nil else { return nil }
            let bundle = bundleID == ZoomProcess.clientID ? clients[pid] : ZoomProcess.verifiedBundle(pid: pid, id: bundleID)
            return ZoomProcess(id: id, pid: pid, bundleID: bundleID, verifiedBundle: bundle)
        }
        return ZoomProcess.select(records, clients: clients)
    }

    private static func defaultOutputDeviceUID() throws -> String {
        var device = AudioObjectID(kAudioObjectUnknown)
        try getProperty(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultSystemOutputDevice, into: &device, "find output device")
        guard let uid = stringProperty(device, kAudioDevicePropertyDeviceUID) else {
            throw TapError.coreAudio("read output device UID", -1)
        }
        return uid
    }
}
