import AppKit
import SwiftUI

/// Settings (Design/spec.md §3): two tabs re-using the onboarding content. Changes save instantly.
/// Hosted in a plain NSWindow so it opens reliably from a menu-bar-only app.
@MainActor
final class SettingsWindowController {
    private unowned let model: AppModel
    private var window: NSWindow?

    init(model: AppModel) { self.model = model }

    func show() {
        if window == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            window.title = "NamePing Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @Bindable var model: AppModel

    var body: some View {
        TabView {
            NameFields(model: model)
                .padding(Space.s6)
                .frame(maxHeight: .infinity, alignment: .top)
                .tabItem { Label("Name", systemImage: "person.text.rectangle") }

            ScrollView {
                VStack(alignment: .leading, spacing: Space.s4) {
                    ListeningFields(model: model)
                    VStack(alignment: .leading, spacing: Space.s2) {
                        Text("Permissions").font(.headline)
                        PermissionRows(model: model)
                    }
                    VStack(alignment: .leading, spacing: Space.s2) {
                        Text("Alerts").font(.headline)
                        GroupedBox {
                            VStack(alignment: .leading, spacing: Space.s2) {
                                Stepper(value: $model.cooldown, in: 0...300, step: 5) {
                                    Text("Quiet period after an alert: \(Int(model.cooldown)) s")
                                }
                                Toggle("Play sound", isOn: $model.soundEnabled)
                            }
                            .padding(Space.s3)
                        }
                    }
                    Toggle("Open NamePing at login", isOn: Binding(
                        get: { model.openAtLogin },
                        set: { model.setOpenAtLogin($0) }
                    ))
                    .toggleStyle(.checkbox)
                    PrivacyNote()
                }
                .padding(Space.s6)
            }
            .tabItem { Label("Listening", systemImage: "waveform") }
        }
        .frame(width: 520, height: 600)
    }
}
