import AppKit
import NamePingCore
import NamePingSpeech
import Observation

@MainActor
@Observable
final class AppModel {
    enum Status: String {
        case listening = "Listening"
        case paused = "Paused"
        case zoomNotRunning = "Zoom not running"
    }

    enum ModelState: Equatable {
        case notDownloaded
        case downloading(Double)
        case ready
        case failed(String)
    }

    static let zoomBundleID = "us.zoom.xos"

    var profile: NameProfile {
        didSet {
            profile.save(to: defaults)
            if profile.engine != oldValue.engine || profile.languages != oldValue.languages {
                speechSettingsChanged()
            } else {
                applySettings()
            }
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
    /// The engine that runs for the current settings, after runtime checks.
    private(set) var resolvedEngine: ResolvedEngine?
    private(set) var modelState: ModelState = WhisperModel.isInstalled ? .ready : .notDownloaded
    private(set) var preparingSpeech: String?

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
    @ObservationIgnored private var modelDownload: Task<URL, Error>?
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
        // ggml's Metal backend aborts at exit if a whisper context is still alive.
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopListening() }
            WhisperTranscriber.releaseAll()
        })
        refreshEngine()
        refreshZoomState()
    }

    func togglePause() {
        isPaused.toggle()
        reconcile()
    }

    /// Downloads the Whisper model (if needed). Shared by first use and the Settings button.
    @discardableResult
    func downloadWhisperModel() async throws -> URL {
        if let modelDownload { return try await modelDownload.value }
        let task = Task { () throws -> URL in
            try await WhisperModel.ensureInstalled { fraction in
                Task { @MainActor [weak self] in
                    if case .downloading = self?.modelState { self?.modelState = .downloading(fraction) }
                }
            }
        }
        modelDownload = task
        if !WhisperModel.isInstalled { modelState = .downloading(0) }
        defer { modelDownload = nil }
        do {
            let url = try await task.value
            modelState = .ready
            reconcile() // start listening if an earlier attempt was waiting on the model
            return url
        } catch {
            modelState = .failed(error.localizedDescription)
            throw error
        }
    }

    // MARK: Listening

    private func refreshZoomState() {
        zoomRunning = NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == Self.zoomBundleID }
        reconcile()
    }

    private func applySettings() {
        let (profile, cooldown, pipeline) = (profile, cooldown, pipeline)
        Task { await pipeline.update(profile: profile, cooldown: cooldown) }
    }

    private func speechSettingsChanged() {
        applySettings()
        refreshEngine()
        stopListening()
        reconcile()
    }

    private func refreshEngine() {
        let (engine, languages) = (profile.engine, profile.orderedLanguages)
        Task {
            let resolved = await SpeechEngineResolver.resolve(engine, languages: languages)
            if engine == profile.engine, languages == profile.orderedLanguages { resolvedEngine = resolved }
        }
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
        listenTask = Task {
            // A cancelled task has already been replaced; only clear our own slot.
            guard let transcriber = await prepareTranscriber() else {
                if !Task.isCancelled { listenTask = nil }
                return
            }
            guard !Task.isCancelled else { return }
            let tap = ZoomAudioTap()
            let audio: AsyncStream<AudioChunk>
            do {
                audio = try tap.start()
            } catch {
                captureError = error.localizedDescription
                listenTask = nil
                scheduleRetry() // Zoom may not have opened audio yet.
                return
            }
            captureError = nil
            self.tap = tap
            await pipeline.run(transcriber: transcriber, audio: audio) { event in
                await self.record(event)
            }
        }
    }

    /// Resolves the engine, then installs what it needs (Apple assets or the Whisper model).
    private func prepareTranscriber() async -> (any Transcriber)? {
        let languages = profile.orderedLanguages
        let resolved = await SpeechEngineResolver.resolve(profile.engine, languages: languages)
        resolvedEngine = resolved
        defer { preparingSpeech = nil }
        do {
            if resolved.engine == .apple, #available(macOS 26, *) {
                preparingSpeech = "Preparing Apple Speech…"
                for locale in resolved.appleLocales { try await AppleTranscriber.installAssets(for: locale) }
                return AppleTranscriber(locales: resolved.appleLocales, hints: profile.allNames)
            }
            preparingSpeech = WhisperModel.isInstalled ? "Loading Whisper…" : "Downloading Whisper model…"
            let model = try await downloadWhisperModel()
            return WhisperTranscriber(modelURL: model, languages: languages)
        } catch {
            if !Task.isCancelled { captureError = "Speech engine: \(error.localizedDescription)" }
            return nil
        }
    }

    private func scheduleRetry() {
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.retryTask = nil
            self?.reconcile()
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
