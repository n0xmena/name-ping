import AppKit
import NamePingCore
import NamePingSpeech
import SwiftUI

/// First-launch onboarding (Design/spec.md §2): 520 × 480, hidden title bar, 4 screens.
/// Closing the window = finish later; it comes back next launch until Done.
@MainActor
final class OnboardingWindowController {
    private unowned let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) { self.model = model }

    func show(page: Int = 0) {
        if window == nil {
            let view = OnboardingView(model: model, page: page) { [weak self] openAtLogin in
                self?.model.finishOnboarding(openAtLogin: openAtLogin)
            }
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 520, height: 480),
                styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
            window.title = "Welcome to NamePing"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
        window = nil
    }
}

struct OnboardingView: View {
    @Bindable var model: AppModel
    @State var page: Int
    let onDone: (_ openAtLogin: Bool) -> Void
    @State private var openAtLogin = true

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch page {
                case 0: nameStep
                case 1: listenStep
                case 2: permissionsStep
                default: doneStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.top, 44)
            .padding(.horizontal, Space.s8)

            Rectangle().fill(Color.separatorToken).frame(height: 1)
            HStack(spacing: Space.s2) {
                PageDots(count: 4, current: page)
                Spacer()
                if page == 1 || page == 2 {
                    Button("Back") { page -= 1 }.buttonStyle(.bordered)
                }
                if page < 3 {
                    Button("Continue") { page += 1 }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(page == 0 && model.profile.displayName.trimmingCharacters(in: .whitespaces).isEmpty)
                } else {
                    Button("Done") { onDone(openAtLogin) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, Space.s8)
            .frame(height: 60)
        }
        .frame(width: 520, height: 480)
    }

    private var nameStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            AppIconView(size: 48).padding(.bottom, Space.s3)
            StepHeader(title: "Who should NamePing listen for?",
                       message: "Add your name and the ways people say or spell it. Any script works.")
            NameFields(model: model, autofocus: true)
        }
    }

    private var listenStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "How should it listen?",
                       message: "Pick the languages spoken in your calls and a speech engine.")
            ListeningFields(model: model)
            PrivacyNote().padding(.top, Space.s3)
        }
    }

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            StepHeader(title: "Two permissions",
                       message: "NamePing needs these to hear Zoom and to tap you on the shoulder.")
            PermissionRows(model: model)
        }
    }

    private var doneStep: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            AppIconView(size: 88)
            Text("You're all set")
                .font(.title.weight(.semibold))
                .padding(.top, Space.s3)
            Text("Look for \(Image(nsImage: Glyph.listening.image(size: 14)).renderingMode(.template)) in the menu bar. When someone says your name in Zoom, you'll get a banner and a chime.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
                .padding(.top, Space.s2)
            Toggle("Open NamePing at login", isOn: $openAtLogin)
                .toggleStyle(.checkbox)
                .padding(.top, Space.s5)
            Spacer(minLength: 0)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }
}

struct StepHeader: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s1) {
            Text(title).font(.title.weight(.semibold))
            Text(message).font(.body).foregroundStyle(.secondary)
        }
        .padding(.bottom, Space.s4)
    }
}

struct PageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { index in
                Circle()
                    .fill(Color.primary.opacity(index == current ? 0.7 : 0.2))
                    .frame(width: 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(current + 1) of \(count)")
    }
}

struct PrivacyNote: View {
    var body: some View {
        HStack(spacing: Space.s1) {
            Image(systemName: "lock.fill").font(.system(size: 10))
            Text("Audio is turned into text on this Mac. It is never saved or sent anywhere.")
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
}

// MARK: - Screen 1 fields (also the Settings "Name" tab)

struct NameFields: View {
    @Bindable var model: AppModel
    var autofocus = false
    @State private var draft = ""
    @FocusState private var nameFocused: Bool

    private static let maxVariants = 20
    private static let maxLength = 40

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Text("Your name").font(.headline)
            TextField("Your first name", text: $model.profile.displayName)
                .textFieldStyle(.roundedBorder)
                .focused($nameFocused)

            Text("Nicknames and other spellings").font(.headline).padding(.top, Space.s2)
            if !chips.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(chips, id: \.self) { variant in
                        Chip(text: variant) { remove(variant) }
                    }
                }
            }
            TextField("Add another, then press Return", text: $draft)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    add(draft)
                    draft = ""
                }
                .onChange(of: draft) { _, text in
                    guard text.contains(",") else { return }
                    let parts = text.split(separator: ",", omittingEmptySubsequences: false)
                    parts.dropLast().forEach { add(String($0)) }
                    draft = String(parts.last ?? "")
                }
        }
        .onAppear {
            if autofocus { Task { nameFocused = true } }
        }
    }

    private var chips: [String] {
        model.profile.variants.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    /// Duplicates (case-insensitive) are ignored silently; max 20 entries of 40 characters.
    private func add(_ raw: String) {
        let variant = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxLength))
        guard !variant.isEmpty, chips.count < Self.maxVariants else { return }
        let existing = Set(([model.profile.displayName] + chips).map { $0.lowercased() })
        guard !existing.contains(variant.lowercased()) else { return }
        model.profile.variants = chips + [variant]
    }

    private func remove(_ variant: String) {
        model.profile.variants = chips.filter { $0 != variant }
    }
}

struct Chip: View {
    let text: String
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: Space.s1) {
            Text(text).font(.body)
            Button(action: onRemove) {
                Image(systemName: "xmark").font(.system(size: 8, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("Remove \(text)")
        }
        .padding(.horizontal, Space.s2)
        .padding(.vertical, 3)
        .background(Capsule().fill(Color.groupFill))
        .overlay(Capsule().strokeBorder(Color.separatorToken))
    }
}

/// Wrapping row of chips.
struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].indices.isEmpty ? size.width : spacing + size.width
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let last = rows.count - 1
            rows[last].width += rows[last].indices.isEmpty ? size.width : spacing + size.width
            rows[last].height = max(rows[last].height, size.height)
            rows[last].indices.append(index)
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}

// MARK: - Screen 2 fields (also the Settings "Listening" tab)

extension Language {
    /// Native name first, as in the spec: "हिन्दी Hindi".
    var checkboxLabel: String {
        switch self {
        case .english: "English"
        case .hindi: "हिन्दी Hindi"
        case .bengali: "বাংলা Bengali"
        }
    }
}

struct ListeningFields: View {
    @Bindable var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s2) {
            Text("Languages").font(.headline)
            GroupedBox {
                HStack(spacing: Space.s5) {
                    ForEach(Language.allCases, id: \.self) { language in
                        Toggle(language.checkboxLabel, isOn: languageBinding(language))
                            .toggleStyle(.checkbox)
                            .disabled(model.profile.languages == [language])
                    }
                }
                .padding(.horizontal, Space.s3)
                .padding(.vertical, 9)
            }

            Text("Speech engine").font(.headline).padding(.top, Space.s2)
            GroupedBox {
                EngineRow(isSelected: model.profile.engine == .apple, title: "Apple (built in)",
                          subtitle: "No download. Light on battery.") {
                    model.selectEngine(.apple)
                } extra: {
                    if !model.appleUnsupported.isEmpty {
                        let names = ListFormatter.localizedString(byJoining: model.appleUnsupported.map(\.displayName))
                        Text("Not available for \(names) on this Mac. Choose Whisper for \(names).")
                            .font(.subheadline)
                            .foregroundStyle(Color.statusProblem)
                    }
                }
                Rectangle().fill(Color.separatorToken).frame(height: 1).padding(.horizontal, Space.s3)
                EngineRow(isSelected: model.profile.engine == .whisper, title: "Whisper",
                          subtitle: "Better with accents, Indian names and mixed-language calls. One-time \(WhisperModel.displayMegabytes) MB download.") {
                    model.selectEngine(.whisper)
                } extra: {
                    WhisperDownloadStatus(model: model)
                }
            }
        }
    }

    /// The last checked language can't be unchecked.
    private func languageBinding(_ language: Language) -> Binding<Bool> {
        Binding(
            get: { model.profile.languages.contains(language) },
            set: { isOn in
                if isOn {
                    model.profile.languages.insert(language)
                } else if model.profile.languages.count > 1 {
                    model.profile.languages.remove(language)
                }
            }
        )
    }
}

struct EngineRow<Extra: View>: View {
    let isSelected: Bool
    let title: String
    let subtitle: String
    let select: () -> Void
    @ViewBuilder var extra: Extra

    var body: some View {
        HStack(alignment: .top, spacing: Space.s2) {
            RadioButton(isOn: isSelected, label: title, action: select)
                .fixedSize()
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body)
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                extra
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: select)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, Space.s3)
    }
}

/// A native AppKit radio button (rows hold extra controls, so they can't live in a Picker).
struct RadioButton: NSViewRepresentable {
    let isOn: Bool
    let label: String
    let action: () -> Void

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(radioButtonWithTitle: "", target: context.coordinator, action: #selector(Coordinator.clicked))
        button.setAccessibilityLabel(label)
        return button
    }

    func updateNSView(_ button: NSButton, context: Context) {
        button.state = isOn ? .on : .off
        context.coordinator.action = action
    }

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    @MainActor
    final class Coordinator: NSObject {
        var action: () -> Void
        init(action: @escaping () -> Void) { self.action = action }
        @objc func clicked() { action() }
    }
}

struct WhisperDownloadStatus: View {
    @Bindable var model: AppModel
    private let total = WhisperModel.displayMegabytes

    var body: some View {
        switch model.modelState {
        case let .downloading(fraction):
            VStack(alignment: .leading, spacing: Space.s1) {
                ProgressView(value: fraction).progressViewStyle(.linear)
                HStack(spacing: 0) {
                    Text("Downloading… \(Int(fraction * Double(total))) of \(total) MB · ")
                    Button("Cancel") { model.cancelWhisperDownload() }.buttonStyle(.link)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .padding(.top, Space.s2)
        case .ready where model.profile.engine == .whisper:
            Text("✓ Downloaded").font(.subheadline).foregroundStyle(Color.statusOK).padding(.top, Space.s2)
        case .needsRepair:
            Button("Repair speech model") { model.repairWhisper() }.buttonStyle(.link)
        case .cancelled:
            Button("Try again") { model.retryWhisper() }.buttonStyle(.link)
        case .failed:
            HStack(spacing: 0) {
                Text("Download failed. Check your connection. · ")
                Button("Try again") { model.retryWhisper() }.buttonStyle(.link)
            }
            .font(.subheadline)
            .foregroundStyle(Color.statusProblem)
            .padding(.top, Space.s2)
        default:
            EmptyView()
        }
    }
}

// MARK: - Screen 3 rows (also in the Settings "Listening" tab)

struct PermissionRows: View {
    @Bindable var model: AppModel

    var body: some View {
        GroupedBox {
            PermissionRow(symbol: "waveform", title: "Hear Zoom's audio",
                          subtitle: "Only sound coming from Zoom. Nothing is recorded.",
                          status: model.audioPermission,
                          allow: { await model.requestAudioPermission() },
                          openSettings: AudioCapturePermission.openSystemSettings)
            Rectangle().fill(Color.separatorToken).frame(height: 1).padding(.horizontal, Space.s3)
            PermissionRow(symbol: "bell.badge", title: "Show alerts",
                          subtitle: "A banner and a chime when your name comes up.",
                          status: model.alertsPermission,
                          settingsPane: "Notifications",
                          allow: { await model.requestAlertsPermission() },
                          openSettings: AlertsPermission.openSystemSettings)
        }
    }
}

struct PermissionRow: View {
    let symbol: String
    let title: String
    let subtitle: String
    let status: PermissionStatus
    /// Where the switch lives in System Settings, for the denied sub-line.
    var settingsPane = "Privacy & Security"
    let allow: () async -> Void
    let openSettings: () -> Void

    var body: some View {
        HStack(spacing: Space.s3) {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .foregroundStyle(Color.accentColor)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body)
                Text(status == .denied ? "Turned off. Turn it on in System Settings → \(settingsPane)." : subtitle)
                    .font(.callout)
                    .foregroundStyle(status == .denied ? Color.statusProblem : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Space.s2)
            switch status {
            case .notAsked:
                Button("Allow…") { Task { await allow() } }.buttonStyle(.bordered)
            case .allowed:
                Text("✓ Allowed").font(.subheadline.weight(.medium)).foregroundStyle(Color.statusOK)
            case .denied:
                Button("Open Settings", action: openSettings).buttonStyle(.bordered)
            }
        }
        .padding(.vertical, 9)
        .padding(.horizontal, Space.s3)
    }
}
