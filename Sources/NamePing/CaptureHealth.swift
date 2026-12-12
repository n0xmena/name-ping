import AVFoundation

struct CaptureRoute: Equatable {
    let output: AudioObjectID
    let format: AVAudioFormat
    var tapFormat: AVAudioFormat?
}

/// Driven by monotonic time even when the device stops calling us entirely.
struct CaptureHealth {
    let route: CaptureRoute
    private var lastProgress: TimeInterval
    private var callbacks = 0
    private var lastSound = -TimeInterval.infinity

    init(route: CaptureRoute, now: TimeInterval) {
        self.route = route
        lastProgress = now
    }

    mutating func heardSound(at now: TimeInterval) { lastSound = now }
    func active(at now: TimeInterval) -> Bool { now - lastSound < 10 }

    mutating func needsRestart(route: CaptureRoute?, callbacks: Int, now: TimeInterval) -> Bool {
        guard self.route == route else { return true }
        if callbacks != self.callbacks {
            self.callbacks = callbacks
            lastProgress = now
        }
        return now - lastProgress >= 10
    }
}
