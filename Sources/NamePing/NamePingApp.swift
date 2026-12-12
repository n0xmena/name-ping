import AppKit
import SwiftUI

@main
struct NamePingApp: App {
    @State private var model = AppModel()

    init() {
        let model = _model.wrappedValue
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            model.didLaunch()
        }
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model)
        } label: {
            Image(nsImage: model.glyph.image())
                .accessibilityLabel(model.glyph.accessibilityLabel)
        }
        .menuBarExtraStyle(.window)
    }
}
