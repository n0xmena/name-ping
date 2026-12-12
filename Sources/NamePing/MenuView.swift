import AppKit
import NamePingCore
import SwiftUI

/// The menu-bar panel (Design/spec.md §3): 320 pt, styled like a native menu.
struct MenuView: View {
    @Bindable var model: AppModel

    var body: some View {
        let status = model.statusLine
        let quietReason = model.quietDisabledReason
        let quietHelp = "Zoom stays silent until someone says your name."
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.s3) {
                Image(nsImage: model.glyph.image())
                    .renderingMode(.template)
                    .foregroundStyle(.primary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(status.title)
                        .font(.body)
                        .foregroundStyle(status.isProblem ? Color.statusProblem : .primary)
                    if let action = status.detailAction {
                        Button(action: action) { Text(status.detail).underline() }
                            .buttonStyle(.plain)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(status.detail).font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: Space.s2)
                Toggle("Listening", isOn: Binding(get: { status.toggleOn }, set: { model.setListening($0) }))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .disabled(!status.toggleEnabled)
                    .accessibilityLabel("Listening")
            }
            .padding(.vertical, Space.s2)
            .padding(.horizontal, 14)
            .background {
                // ⌘P toggles listening.
                Button("") { model.setListening(model.isPaused) }
                    .keyboardShortcut("p")
                    .disabled(!status.toggleEnabled)
                    .opacity(0)
                    .accessibilityHidden(true)
            }

            HStack(spacing: Space.s3) {
                Image(systemName: "speaker.slash")
                    .frame(width: 18, height: 18)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Quiet until my name").font(.body)
                    Text(quietReason ?? quietHelp)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Space.s2)
                Toggle("Quiet until my name", isOn: Binding(
                    get: { model.quietMode.zoomMuted }, set: { model.setQuietMode($0) }
                ))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .accessibilityLabel("Quiet until my name")
                .accessibilityHint(quietReason ?? quietHelp)
                .disabled(quietReason != nil)
            }
            .padding(.vertical, Space.s2)
            .padding(.horizontal, 14)
            .help(quietHelp)

            Divider().padding(.horizontal, 14)

            Text("Recent mentions")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.top, Space.s1 + 4)
                .padding(.bottom, 2)
                .padding(.horizontal, 14)

            if model.recentMentions.isEmpty {
                Text("No mentions yet. They show here until you quit.")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 5)
                    .padding(.horizontal, 14)
            } else {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(model.recentMentions.enumerated()), id: \.offset) { index, event in
                            MentionRow(event: event, isNew: index == 0 && model.isMentionHighlighted, now: context.date)
                        }
                    }
                }
            }

            Divider().padding(.horizontal, 14).padding(.vertical, Space.s1)

            MenuItemRow(title: "Settings…", shortcut: "⌘,") { model.showSettings() }
                .keyboardShortcut(",")
            MenuItemRow(title: "Quit NamePing", shortcut: "⌘Q") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(.vertical, 6)
        .frame(width: 320)
    }
}

struct MentionRow: View {
    let event: MentionEvent
    let isNew: Bool
    let now: Date

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ZStack(alignment: .leading) {
                if isNew {
                    Circle().fill(Color.ping).frame(width: 6, height: 6)
                        .padding(.leading, 9)
                        .accessibilityLabel("New")
                }
            }
            .frame(width: 26, height: 16, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(snippet).font(.body).lineLimit(2).truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                Text(Self.timeText(event.at, now: now)).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5)
        .padding(.trailing, 14)
        .accessibilityElement(children: .combine)
    }

    /// Curly quotes around the snippet, the heard words in semibold.
    private var snippet: AttributedString {
        var text = AttributedString("“\(event.snippet)”")
        if !event.heard.isEmpty, let range = text.range(of: event.heard) {
            text[range].font = .body.weight(.semibold)
        }
        return text
    }

    /// Just now · N min ago · HH:mm (today) · Yesterday HH:mm · d MMM HH:mm
    static func timeText(_ date: Date, now: Date) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "Just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        let time = date.formatted(date: .omitted, time: .shortened)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return time }
        if calendar.isDateInYesterday(date) { return "Yesterday \(time)" }
        let day = DateFormatter()
        day.setLocalizedDateFormatFromTemplate("d MMM")
        return "\(day.string(from: date)) \(time)"
    }
}

/// Menu-style row: 22 pt, accent fill + white text on hover.
struct MenuItemRow: View {
    let title: String
    let shortcut: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Text(shortcut).foregroundStyle(isHovered ? Color.white.opacity(0.85) : Color.textTertiary)
            }
            .font(.body)
            .foregroundStyle(isHovered ? Color.white : Color.primary)
            .padding(.horizontal, 9)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 5).fill(isHovered ? Color.accentColor : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 5)
        .onHover { isHovered = $0 }
    }
}
