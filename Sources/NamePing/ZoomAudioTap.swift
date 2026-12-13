@preconcurrency import AVFoundation
import CoreAudio
import NamePingCore
import NamePingAudio

@MainActor
protocol ZoomCapture: AnyObject {
    func start(processes: [AudioObjectID]) throws -> AsyncStream<SpeechBurst>
    func checkHealth() -> CaptureStatus
    func setQuietMode(_ mode: QuietMode) throws
    func stop()
}

extension ZoomAudioTap: ZoomCapture {}

/// Captures only Zoom's audio output with a Core Audio process tap (macOS 14.2+) and delivers it
/// as 16 kHz mono Float32 chunks. Audio stays in memory; nothing is written to disk.
final class ZoomAudioTap {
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

    private var tapDescription: CATapDescription?
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var worker: CaptureWorker?
    private var health: CaptureHealth?

    func checkHealth() -> CaptureStatus {
        let now = ProcessInfo.processInfo.systemUptime
        guard let worker else { return CaptureStatus(restart: true, active: false) }
        let count = Int(NPRingWritten(worker.ring))
        health?.heardSound(at: worker.lastSoundTime)
        let restart = health?.needsRestart(route: try? currentRoute(), callbacks: count, now: now) ?? true
        return CaptureStatus(restart: restart, active: health?.active(at: now) ?? false,
                             gaps: worker.captureGaps, recognitionBehind: worker.recognitionBehind)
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

    func start(processes: [AudioObjectID]) throws -> AsyncStream<SpeechBurst> {
        do {
            return try startTap(processes: processes)
        } catch {
            stop()
            throw error
        }
    }

    func stop() {
        if let ioProcID {
            AudioDeviceStop(aggregateID, ioProcID)
            AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            self.ioProcID = nil
        }
        if aggregateID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        worker?.stop()
        worker = nil
        tapDescription = nil
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    deinit { stop() }

    static func description(processes: [AudioObjectID], uuid: UUID, mode: QuietMode) -> CATapDescription {
        let description = CATapDescription(monoMixdownOfProcesses: processes)
        description.uuid = uuid
        description.name = "NamePing Zoom tap"
        description.isPrivate = true
        description.muteBehavior = mode.zoomMuted ? .mutedWhenTapped : .unmuted
        return description
    }

    /// Keep the aggregate, IO proc and audio timeline intact while changing local playback.
    func setQuietMode(_ mode: QuietMode) throws {
        guard let current = tapDescription else { throw TapError.noZoomAudioProcess }
        let updated = Self.description(processes: current.processes, uuid: current.uuid, mode: mode)
        var address = Self.address(kAudioTapPropertyDescription)
        let status = withUnsafePointer(to: updated) { pointer in
            AudioObjectSetPropertyData(tapID, &address, 0, nil, UInt32(MemoryLayout<CATapDescription>.size), pointer)
        }
        try check(status, "update Zoom playback")
        tapDescription = updated
    }

    // MARK: Setup

    private func startTap(processes: [AudioObjectID]) throws -> AsyncStream<SpeechBurst> {
        guard !processes.isEmpty else { throw TapError.noZoomAudioProcess }

        let description = Self.description(processes: processes, uuid: UUID(), mode: .off)

        var tap = AudioObjectID(kAudioObjectUnknown)
        try check(AudioHardwareCreateProcessTap(description, &tap), "create tap")
        tapID = tap
        tapDescription = description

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
        aggregateID = aggregate

        let route = try currentRoute()
        health = CaptureHealth(route: route, now: ProcessInfo.processInfo.systemUptime)
        let converter = try TapConverter(format: route.format)

        let worker = try CaptureWorker(converter: converter)
        self.worker = worker
        var procID: AudioDeviceIOProcID?
        try check(NPRingRegister(aggregate, worker.ring, &procID),
                  "create IO proc")
        ioProcID = procID
        try check(AudioDeviceStart(aggregate, procID), "start device")
        return worker.bursts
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
