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
    private var converter: TapConverter?
    private var callbacks = 0
    private var health: CaptureHealth?

    func heardSound() { health?.heardSound(at: ProcessInfo.processInfo.systemUptime) }

    func checkHealth() -> (restart: Bool, active: Bool) {
        let now = ProcessInfo.processInfo.systemUptime
        let count = lock.withLock { callbacks }
        let restart = health?.needsRestart(route: try? currentRoute(), callbacks: count, now: now) ?? true
        return (restart, health?.active(at: now) ?? false)
    }

    private func currentRoute() throws -> CaptureRoute {
        var output = AudioObjectID(kAudioObjectUnknown)
        try Self.getProperty(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice,
                             into: &output, "read output route")
        for device in [output, aggregateID] {
            var alive: UInt32 = 0
            try Self.getProperty(device, kAudioDevicePropertyDeviceIsAlive, into: &alive, "check device")
            guard alive != 0 else { throw TapError.coreAudio("device unavailable", -1) }
        }
        var tap = AudioStreamBasicDescription()
        var input = AudioStreamBasicDescription()
        try Self.getProperty(tapID, kAudioTapPropertyFormat, into: &tap, "read tap format")
        try Self.getProperty(aggregateID, kAudioDevicePropertyStreamFormat, into: &input, "read aggregate input",
                             scope: kAudioObjectPropertyScopeInput)
        guard let format = AVAudioFormat(streamDescription: &input),
              let tapFormat = AVAudioFormat(streamDescription: &tap) else { throw TapError.unsupportedFormat }
        return CaptureRoute(output: output, format: format, tapFormat: tapFormat)
    }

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

        // A tap-only aggregate has no physical input streams, even on a duplex route.
        let aggregateDescription: [String: Any] = [
            kAudioAggregateDeviceNameKey: "NamePing Zoom tap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        var aggregate = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateAggregateDevice(aggregateDescription as CFDictionary, &aggregate), "create aggregate device")
        lock.withLock { aggregateID = aggregate }

        let route = try currentRoute()
        health = CaptureHealth(route: route, now: ProcessInfo.processInfo.systemUptime)
        let converter = try TapConverter(format: route.format)

        let (stream, continuation) = AsyncStream.makeStream(of: AudioChunk.self, bufferingPolicy: .bufferingNewest(64))
        lock.withLock {
            self.converter = converter
            self.continuation = continuation
        }

        var procID: AudioDeviceIOProcID?
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregate, queue) { [weak self] _, input, time, _, _ in
            let stamp = time.pointee
            self?.process(input, position: stamp.mFlags.contains(.sampleTimeValid) ? stamp.mSampleTime : nil)
        }, "create IO proc")
        lock.withLock { ioProcID = procID }
        try check(AudioDeviceStart(aggregate, procID), "start device")
        return stream
    }

    // MARK: IO (runs on `queue`)

    private func process(_ bufferList: UnsafePointer<AudioBufferList>, position: Double?) {
        guard let (converter, continuation) = lock.withLock({ () -> (TapConverter, AsyncStream<AudioChunk>.Continuation)? in
            guard let c = self.converter, let k = self.continuation else { return nil }
            callbacks += 1
            return (c, k)
        }) else { return }
        do {
            if let chunk = try converter.chunk(bufferList, position: position) {
                continuation.yield(chunk)
            }
        } catch {
            continuation.finish()
        }
    }

    // MARK: Core Audio helpers

    private func check(_ status: OSStatus, _ step: String) throws {
        guard status == noErr else { throw TapError.coreAudio(step, status) }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func getProperty<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, into value: inout T, _ step: String,
                                       scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) throws {
        var address = address(selector)
        address.mScope = scope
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
}
