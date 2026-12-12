import AppKit
import NamePingCore
import Observation

@MainActor
@Observable
final class AppModel {
    enum Status: String {
        case listening = "Listening"
        case paused = "Paused"
        case zoomNotRunning = "Zoom not running"
    }

    static let zoomBundleID = "us.zoom.xos"

    var profile: NameProfile {
        didSet {
            profile.save(to: defaults)
            applySettings()
        }
    }

    var cooldown: TimeInterval {
        didSet {
            defaults.set(cooldown, forKey: "cooldownSeconds")
            applySettings()
        }
    }

    var soundEnabled: Bool {
        didSet { defaults.set(soundEnabled, forKey: "soundEnabled") }
    }

    private(set) var isPaused = false
    private(set) var zoomRunning = false
    private(set) var recentMentions: [MentionEvent] = []
    private(set) var captureError: String?

    var status: Status {
        if isPaused { return .paused }
        return zoomRunning ? .listening : .zoomNotRunning
    }

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let notifier = Notifier()
    @ObservationIgnored private let pipeline: MentionPipeline
    @ObservationIgnored private var tap: ZoomAudioTap?
    @ObservationIgnored private var listenTask: Task<Void, Never>?
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init() {
        let firstName = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        let profile = NameProfile.load(from: defaults) ?? NameProfile(displayName: firstName)
        let cooldown = defaults.object(forKey: "cooldownSeconds") as? Double ?? 20
        self.profile = profile
        self.cooldown = cooldown
        self.soundEnabled = defaults.object(forKey: "soundEnabled") as? Bool ?? true
        self.pipeline = MentionPipeline(matcher: NameMatcher(profile: profile, cooldown: cooldown))

        notifier.requestAuthorization()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshZoomState() }
            })
        }
        refreshZoomState()
    }

    func togglePause() {
        isPaused.toggle()
        reconcile()
    }

    /// The speech-to-text engine is chosen in the next milestone; until then audio is drained and ignored.
    private static func makeTranscriber() -> any Transcriber {
        FakeTranscriber()
    }

    private func refreshZoomState() {
        zoomRunning = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == Self.zoomBundleID }
        reconcile()
    }

    private func applySettings() {
        let (profile, cooldown, pipeline) = (profile, cooldown, pipeline)
        Task { await pipeline.update(profile: profile, cooldown: cooldown) }
    }

    private func reconcile() {
        let shouldListen = !isPaused && zoomRunning
        if shouldListen, listenTask == nil {
            startListening()
        } else if !shouldListen {
            stopListening()
        }
    }

    private func startListening() {
        retryTask?.cancel()
        retryTask = nil
        let tap = ZoomAudioTap()
        let audio: AsyncStream<AudioChunk>
        do {
            audio = try tap.start()
        } catch {
            captureError = error.localizedDescription
            // Zoom may not have opened audio yet; try again shortly.
            retryTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                self?.retryTask = nil
                self?.reconcile()
            }
            return
        }
        captureError = nil
        self.tap = tap
        let pipeline = pipeline
        let transcriber = Self.makeTranscriber()
        listenTask = Task {
            await pipeline.run(transcriber: transcriber, audio: audio) { event in
                await self.record(event)
            }
        }
    }

    private func stopListening() {
        retryTask?.cancel()
        retryTask = nil
        listenTask?.cancel()
        listenTask = nil
        tap?.stop()
        tap = nil
        captureError = nil
    }

    private func record(_ event: MentionEvent) {
        recentMentions.insert(event, at: 0)
        if recentMentions.count > 5 { recentMentions.removeLast(recentMentions.count - 5) }
        notifier.notify(name: profile.displayName, event: event, playSound: soundEnabled)
    }
}
