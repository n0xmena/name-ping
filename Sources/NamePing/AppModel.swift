import AppKit
import NamePingCore
import NamePingSpeech
import Observation
import ServiceManagement

@MainActor
@Observable
final class AppModel {
    enum ModelState: Equatable {
        case checking, needsRepair
        case notDownloaded
        case downloading(Double)
        case ready
        case failed
        case cancelled

        func allowsPreparation(for engine: SpeechEngine) -> Bool {
            engine == .apple || (self != .cancelled && self != .failed && self != .needsRepair)
        }

        mutating func retry() {
            if self == .cancelled || self == .failed { self = .notDownloaded }
        }
    }

    /// The menu's status row (Design/spec.md §3).
    struct StatusLine {
        var title: String
        var detail: String
        var isProblem = false
        var detailAction: (@MainActor () -> Void)?
        var toggleOn: Bool
        var toggleEnabled: Bool
    }

    /// The installed Whisper model, injectable for tests.
    struct WhisperFiles: Sendable {
        var status: @Sendable () async -> WhisperModel.Status = { await WhisperModel.status() }
        var install: @Sendable (_ repair: Bool, _ progress: @escaping @Sendable (Double) -> Void) async throws -> URL = {
            try await WhisperModel.ensureInstalled(repair: $0, progress: $1)
        }
    }

    static let zoomBundleID = ZoomProcess.clientID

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

    private(set) var onboardingDone: Bool
    private(set) var isPaused = false
    private(set) var quietMode: QuietMode = .off
    private var stalledLocales: Set<String> = []
    private var recognitionReady = false
    private(set) var zoomRunning = false
    /// Zoom's tapped audio had sound in the last few seconds.
    private(set) var zoomAudioActive = false
    private(set) var recentMentions: [MentionEvent] = []
    /// True for 10 s after a mention (menu-bar glyph + unread dot).
    private(set) var isMentionHighlighted = false
    var captureError: String? { recovery.problem }
    private let selection: EngineSelection
    var resolvedEngine: ResolvedEngine? { selection.resolved }
    /// Selected languages Apple Speech can't handle on this Mac.
    var appleUnsupported: [Language] { resolvedEngine?.unsupported ?? [] }
    private(set) var modelState: ModelState = .checking
    private(set) var audioPermission: PermissionStatus = .notAsked
    private(set) var alertsPermission: PermissionStatus = .notAsked
    private(set) var openAtLogin = false

    @ObservationIgnored let launchOptions: LaunchOptions
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let whisperFiles: WhisperFiles
    @ObservationIgnored private let notifier = Notifier()
    @ObservationIgnored private let pipeline: MentionPipeline
    private let recovery = EngineRecovery()
    @ObservationIgnored private let processes = ProcessMonitor()
    @ObservationIgnored private var tap: (any ZoomCapture)?
    @ObservationIgnored private var listenTask: Task<Void, Never>?
    @ObservationIgnored private var healthTask: Task<Void, Never>?
    @ObservationIgnored private var highlightTask: Task<Void, Never>?
    @ObservationIgnored private var downloadID = UUID()
    @ObservationIgnored private var modelDownload: Task<URL, Error>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private lazy var settingsWindow = SettingsWindowController(model: self)
    @ObservationIgnored private lazy var onboardingWindow = OnboardingWindowController(model: self)

    init(profile: NameProfile, launchOptions: LaunchOptions, clock: @escaping @Sendable () -> Date = { Date() },
         whisperFiles: WhisperFiles = WhisperFiles(),
         appleLocales: @escaping SpeechEngineResolver.LocaleProvider = SpeechEngineResolver.availableLocales) {
        self.launchOptions = launchOptions
        self.whisperFiles = whisperFiles
        selection = EngineSelection(provider: appleLocales)
        defaults = launchOptions.defaults
        let cooldown = defaults.object(forKey: "cooldownSeconds") as? Double ?? 20
        self.profile = profile
        self.cooldown = cooldown
        self.soundEnabled = defaults.object(forKey: "soundEnabled") as? Bool ?? true
        self.onboardingDone = defaults.bool(forKey: "onboardingDone")
        self.pipeline = MentionPipeline(matcher: NameMatcher(profile: profile, cooldown: cooldown), clock: clock)
        refreshEngine()
    }

    convenience init() {
        let options = LaunchOptions()
        self.init(profile: NameProfile.load(from: options.defaults) ?? NameProfile(displayName: ""), launchOptions: options)
        Task { await checkWhisperModelAtLaunch() }
        notifier.activate()
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshZoomState() }
            })
        }
        let app = NotificationCenter.default
        observers.append(app.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshPermissions() }
        })
        // ggml's Metal backend aborts at exit if a whisper context is still alive.
        observers.append(app.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.stopListening()
                self?.notifier.clearMentions()
            }
            WhisperTranscriber.releaseAll()
        })

        if launchOptions.demoMentions { seedDemoMentions() }
        refreshPermissions()
        refreshZoomState()
    }

    /// Hashing the 488 MB model costs time and memory, so launch verifies it only when Whisper is
    /// in use: selected, or the fallback for a language Apple Speech can't handle. Otherwise
    /// `ensureInstalled` verifies it before Whisper first loads.
    func checkWhisperModelAtLaunch() async {
        guard modelState == .checking else { return }
        let engine = await selection.value()?.engine ?? profile.engine
        guard engine == .whisper, modelState == .checking else { return }
        let status = await whisperFiles.status()
        guard modelState == .checking else { return }
        switch status {
        case .ready: modelState = .ready
        case .missing: modelState = .notDownloaded
        case .invalid: modelState = .needsRepair
        }
    }

    /// Called once the app has finished launching.
    func didLaunch() {
        if !onboardingDone { onboardingWindow.show(page: launchOptions.onboardingPage) }
        if launchOptions.openMenu { MenuBarPanel.open() }
        if let path = launchOptions.snapshotPath {
            let menu = launchOptions.openMenu
            Task {
                try? await Task.sleep(for: .seconds(2))
                if let window = Snapshot.target(menu: menu), Snapshot.write(window, to: path) {
                    print("snapshot: \(path)")
                } else {
                    print("snapshot: no window to capture")
                }
                NSApp.terminate(nil)
            }
        }
    }

    // MARK: Presentation

    var glyph: Glyph {
        if isMentionHighlighted { return .mentioned }
        return isPaused || audioPermission == .denied ? .paused : .listening
    }

    var engineName: String {
        (resolvedEngine?.engine ?? profile.engine) == .whisper ? "Whisper" : "Apple"
    }

    var quietDisabledReason: String? {
        if quietMode.zoomMuted { return nil } // Always allow manual unmute during a lull.
        if isPaused { return "Resume listening to use Quiet mode." }
        if audioPermission == .denied { return "Allow Zoom audio access first." }
        if !stalledLocales.isEmpty { return SpeechFailure.degraded.localizedDescription }
        if captureError != nil { return "Resume listening to use Quiet mode." }
        guard zoomAudioActive else { return "Available when Zoom plays audio." }
        guard recognitionReady else { return "Waiting for speech recognition." }
        return nil
    }

    var statusLine: StatusLine {
        if audioPermission == .denied {
            return StatusLine(title: "Can't hear Zoom", detail: "Allow audio access in Settings…", isProblem: true,
                              detailAction: { AudioCapturePermission.openSystemSettings() }, toggleOn: false, toggleEnabled: false)
        }
        if isPaused {
            return StatusLine(title: "Paused", detail: "Turn on to listen again", toggleOn: false, toggleEnabled: true)
        }
        let detail = alertsPermission == .allowed
            ? "\(profile.orderedLanguages.map(\.displayName).joined(separator: ", ")) · \(engineName)"
            : "Alerts are off. Mentions show only here."
        if quietMode.zoomMuted {
            return StatusLine(title: "Quiet - listening for your name", detail: detail, toggleOn: true, toggleEnabled: true)
        }
        if modelState == .needsRepair {
            return StatusLine(title: "Can't start Whisper", detail: "Repair speech model", isProblem: true,
                              detailAction: { [weak self] in self?.repairWhisper() }, toggleOn: true, toggleEnabled: true)
        }
        if resolvedEngine?.engine == .whisper {
            switch modelState {
            case let .downloading(fraction):
                return StatusLine(title: "Getting ready…", detail: "Downloading Whisper · \(Int(fraction * 100))%",
                                  toggleOn: true, toggleEnabled: false)
            case .cancelled:
                return StatusLine(title: "Whisper download cancelled", detail: "Try again",
                                  detailAction: { [weak self] in self?.retryWhisper() }, toggleOn: true, toggleEnabled: true)
            case .failed:
                return StatusLine(title: "Can't start Whisper", detail: "Download failed. Try again in Settings…", isProblem: true,
                                  detailAction: { [weak self] in self?.showSettings() }, toggleOn: true, toggleEnabled: true)
            case .ready, .notDownloaded, .checking, .needsRepair:
                break
            }
        }
        if let problem = captureError {
            let action = recovery.failure == .format ? "Change audio output and try again" : "Try again"
            return StatusLine(title: problem, detail: action,
                              isProblem: true, detailAction: { [weak self] in
                                  self?.stopListening()
                                  self?.reconcile()
                              }, toggleOn: true, toggleEnabled: true)
        }
        if !stalledLocales.isEmpty {
            return StatusLine(title: SpeechFailure.degraded.localizedDescription, detail: "Restarting Apple Speech…",
                              isProblem: true, toggleOn: true, toggleEnabled: true)
        }
        let title = tap != nil && zoomAudioActive ? "Listening to Zoom" : "Waiting for Zoom"
        return StatusLine(title: title, detail: detail, toggleOn: true, toggleEnabled: true)
    }

    // MARK: Actions

    func setQuietMode(_ on: Bool) {
        updateQuietMode(.userToggled(on: on))
    }

    private func updateQuietMode(_ event: QuietMode.Event) {
        var next = quietMode
        next.handle(event, listening: quietDisabledReason == nil)
        guard next != quietMode, let tap else { return }
        do {
            try tap.setQuietMode(next)
            quietMode = next
        } catch {
            // Destroy the tap if we cannot guarantee the requested playback state.
            quietMode = .off
            if let id = recovery.current { fail(id, .capture) }
        }
    }

    func setListening(_ on: Bool) {
        isPaused = !on
        reconcile()
    }

    func showSettings() { settingsWindow.show() }

    func finishOnboarding(openAtLogin: Bool) {
        setOpenAtLogin(openAtLogin)
        onboardingDone = true
        defaults.set(true, forKey: "onboardingDone")
        onboardingWindow.close()
        reconcile()
    }

    func setOpenAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {}
        openAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Selecting Whisper starts the model download right away.
    func selectEngine(_ engine: SpeechEngine) {
        if engine == .whisper { modelState.retry() }
        profile.engine = engine
        if engine == .whisper, modelState != .ready { Task { try? await downloadWhisperModel() } }
    }

    func repairWhisper() {
        Task { try? await downloadWhisperModel(repair: true) }
    }

    func retryWhisper() {
        modelState.retry()
        Task { try? await downloadWhisperModel() }
    }

    func cancelWhisperDownload() {
        downloadID = UUID()
        modelDownload?.cancel()
        modelDownload = nil
        modelState = .cancelled
        stopListening()
        reconcile()
    }

    func requestAudioPermission() async {
        audioPermission = await AudioCapturePermission.request()
        reconcile()
    }

    func requestAlertsPermission() async {
        alertsPermission = await AlertsPermission.request()
    }

    /// Downloads the Whisper model if needed. Shared by first use, onboarding and Settings.
    @discardableResult
    func downloadWhisperModel(repair: Bool = false) async throws -> URL {
        guard !Task.isCancelled, repair || modelState.allowsPreparation(for: .whisper) else { throw CancellationError() }
        if let modelDownload { return try await modelDownload.value }
        let id = UUID()
        downloadID = id
        let install = whisperFiles.install
        let task = Task { () throws -> URL in
            try await install(repair) { fraction in
                Task { @MainActor [weak self] in
                    guard let self, self.downloadID == id else { return }
                    switch self.modelState {
                    case .downloading, .checking: self.modelState = .downloading(fraction)
                    default: break
                    }
                }
            }
        }
        modelDownload = task
        // An unverified model shows as downloading only once bytes arrive, not while it is hashed.
        if modelState != .ready, modelState != .checking { modelState = .downloading(0) }
        do {
            let url = try await task.value
            guard modelDownload == task else { throw CancellationError() }
            modelDownload = nil
            modelState = .ready
            if recovery.failure == .download { recovery.reset() }
            reconcile() // start listening if an earlier attempt was waiting on the model
            return url
        } catch {
            if modelDownload == task {
                modelDownload = nil
                if repair || (error as? WhisperModel.DownloadError) == .invalidInstalled {
                    modelState = .needsRepair
                } else {
                    modelState = task.isCancelled ? .notDownloaded : .failed
                }
            }
            throw error
        }
    }

    // MARK: Listening

    private func refreshPermissions() {
        audioPermission = AudioCapturePermission.status
        openAtLogin = SMAppService.mainApp.status == .enabled
        Task { alertsPermission = await AlertsPermission.status() }
        reconcile()
    }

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
        selection.select(profile.engine, languages: profile.orderedLanguages)
    }

    private func reconcile() {
        let shouldListen = onboardingDone && !isPaused && zoomRunning && audioPermission != .denied
            && launchOptions.allowsLiveCapture
        guard shouldListen else { stopListening(); return }
        guard recovery.canStart else { return }
        do {
            try processes.start(onFailure: { [weak self] in self?.processReadFailed() }) { [weak self] ids in
                guard let self else { return }
                self.stopRun()
                if !ids.isEmpty, self.recovery.canStart { self.startListening() }
            }
            if !processes.ids.isEmpty, listenTask == nil, recovery.canStart { startListening() }
        } catch {
            processReadFailed()
        }
    }

    private func processReadFailed() {
        guard recovery.canStart else { return }
        fail(recovery.begin(), .capture)
    }

    private func fail(_ id: UUID, _ reason: EngineRecovery.Failure) {
        if recovery.finish(id, failure: reason, teardown: stopRun) {
            recovery.schedule { [weak self] in self?.reconcile() }
        }
    }

    func startListening(tap: any ZoomCapture = ZoomAudioTap(), transcriber: (any Transcriber)? = nil) {
        let id = recovery.begin()
        listenTask = Task {
            guard recovery.accepts(id) else { return }
            let bursts: AsyncStream<SpeechBurst>
            do {
                bursts = try tap.start(processes: processes.ids)
            } catch ZoomAudioTap.TapError.unsupportedFormat {
                fail(id, .format)
                return
            } catch {
                fail(id, .capture)
                return
            }
            self.tap = tap
            healthTask = Task { [weak self] in
                var gaps = 0
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    guard let self, self.recovery.accepts(id), self.tap === tap else { return }
                    let status = tap.checkHealth()
                    self.zoomAudioActive = status.active
                    if status.restart {
                        self.stopRun()
                        self.reconcile()
                        return
                    }
                    if status.recognitionBehind {
                        self.fail(id, .speech(.degraded))
                        return
                    }
                    if status.gaps != gaps {
                        // Audio was lost while Zoom may be muted: restore sound; the gate has
                        // already started a new burst.
                        gaps = status.gaps
                        self.updateQuietMode(.listeningStopped)
                    }
                    self.recovery.captureHealthy(id, now: ProcessInfo.processInfo.systemUptime)
                }
            }
            let failure: SpeechFailure
            do {
                var prepared = transcriber
                for await burst in bursts {
                    if prepared == nil { prepared = await prepareTranscriber(run: id) }
                    guard recovery.accepts(id) else { return }
                    guard let prepared else { stopRun(); return }
                    recognitionReady = true
                    zoomAudioActive = true
                    burst.startReading()
                    try await pipeline.run(transcriber: prepared, audio: burst.audio, onSuppressed: {
                        await self.record(nil, run: id)
                    }) { event in
                        await self.record(event, run: id)
                    }
                    guard burst.ended else { throw SpeechFailure.ended }
                }
                failure = .ended
            } catch {
                failure = error as? SpeechFailure ?? .ended
            }
            if failure == .modelInvalid {
                // The model changed on disk after it was verified: offer Repair, don't retry.
                modelState = .needsRepair
                fail(id, .download)
            } else {
                fail(id, .speech(failure))
            }
        }
    }

    /// Resolves the engine, then installs what it needs (Apple assets or the Whisper model).
    private func prepareTranscriber(run: UUID) async -> (any Transcriber)? {
        let languages = profile.orderedLanguages
        guard let resolved = await selection.value(), recovery.accepts(run) else { return nil }
        guard modelState.allowsPreparation(for: resolved.engine) else { return nil }
        do {
            if resolved.engine == .apple, #available(macOS 26, *) {
                for locale in resolved.appleLocales {
                    guard recovery.accepts(run) else { return nil }
                    try await AppleTranscriber.installAssets(for: locale)
                }
                return AppleTranscriber(locales: resolved.appleLocales, hints: profile.allNames) { [weak self] locale, stalled in
                    await self?.laneChanged(locale, stalled: stalled, run: run)
                }
            }
            guard recovery.accepts(run) else { return nil }
            let model = try await downloadWhisperModel()
            let status = whisperFiles.status
            return WhisperTranscriber(modelURL: model, languages: languages) { await status() == .ready }
        } catch {
            if !Task.isCancelled { fail(run, resolved.engine == .apple ? .assets : .download) }
            return nil
        }
    }

    private func laneChanged(_ locale: String, stalled: Bool, run: UUID) {
        guard recovery.accepts(run) else { return }
        if stalled {
            stalledLocales.insert(locale)
            updateQuietMode(.listeningStopped)
        } else {
            stalledLocales.remove(locale)
        }
    }

    private func stopListening() {
        recovery.reset()
        processes.stop()
        stopRun()
    }

    private func stopRun() {
        recovery.invalidate()
        updateQuietMode(.listeningStopped)
        stalledLocales.removeAll()
        recognitionReady = false
        healthTask?.cancel()
        healthTask = nil
        listenTask?.cancel()
        listenTask = nil
        tap?.stop()
        tap = nil
        zoomAudioActive = false
    }

    private func record(_ event: MentionEvent?, run: UUID) {
        guard recovery.accepts(run) else { return }
        updateQuietMode(.mention)
        guard let event else { return }
        recentMentions.insert(event, at: 0)
        if recentMentions.count > 5 { recentMentions.removeLast(recentMentions.count - 5) }
        highlight()
        notifier.notify(event, playSound: soundEnabled)
    }

    private func highlight() {
        isMentionHighlighted = true
        highlightTask?.cancel()
        highlightTask = Task {
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { isMentionHighlighted = false }
        }
    }

    /// Sample rows for UI verification screenshots only (`-NPDemoMentions YES`); never captures audio.
    private func seedDemoMentions() {
        let now = Date()
        recentMentions = [
            MentionEvent(matchedVariant: "Ananya", snippet: "…okay so Ananya, can you take the next item on the…", at: now, heard: "Ananya"),
            MentionEvent(matchedVariant: "Anu", snippet: "…I think Anu already sent the doc to everyone…", at: now - 12 * 60, heard: "Anu"),
            MentionEvent(matchedVariant: "অনন্যা", snippet: "…অনন্যা দি, তুমি কি শুনতে পাচ্ছ…", at: now - 3 * 3600, heard: "অনন্যা"),
        ]
        highlight()
    }
}
