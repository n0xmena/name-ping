import AppKit
import SwiftUI

@main
struct NamePingApp: App {
    @State private var model = AppModel()
    private let settingsWindow = SettingsWindowController()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model, openSettings: { settingsWindow.show(model: model) })
        } label: {
            Image(systemName: model.status == .listening ? "bell.badge" : "bell.slash")
        }
    }
}

struct MenuContent: View {
    let model: AppModel
    let openSettings: () -> Void

    var body: some View {
        Text("Status: \(model.status.rawValue)")
        if let error = model.captureError {
            Text(error)
        }
        Button(model.isPaused ? "Resume" : "Pause") { model.togglePause() }

        Divider()
        Text("Recent mentions")
        if model.recentMentions.isEmpty {
            Text("None yet")
        } else {
            ForEach(Array(model.recentMentions.enumerated()), id: \.offset) { _, event in
                Text("\(event.at.formatted(date: .omitted, time: .shortened))  \(event.snippet)")
            }
        }

        Divider()
        Button("Settings…", action: openSettings)
            .keyboardShortcut(",")
        Button("Quit NamePing") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}

/// A plain NSWindow so the settings open reliably from an LSUIElement (menu-bar only) app.
@MainActor
final class SettingsWindowController {
    private var window: NSWindow?

    func show(model: AppModel) {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            window.title = "NamePing Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
