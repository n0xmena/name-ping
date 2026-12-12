import AppKit

/// Launch arguments used for UI verification (scripts/verify-ui.sh). All are inert by default.
///   -NPDefaultsSuite <name>   use a separate defaults domain (e.g. a fresh one, so onboarding shows)
///   -NPOnboardingPage <1-4>   open onboarding on that page
///   -NPOpenMenu YES           open the menu-bar panel after launch
///   -NPDemoMentions YES       show sample recent mentions; never captures audio
///   -NPSnapshot <file.png>    render the onboarding window (or, with -NPOpenMenu, the menu panel)
///                             to a PNG, then quit. The app draws its own views, so no Screen
///                             Recording permission is needed.
struct LaunchOptions {
    let defaults: UserDefaults
    let onboardingPage: Int
    let openMenu: Bool
    let demoMentions: Bool
    let snapshotPath: String?
    var allowsLiveCapture: Bool { snapshotPath == nil && !demoMentions }

    init(arguments: UserDefaults = .standard) {
        if let suite = arguments.string(forKey: "NPDefaultsSuite"), let custom = UserDefaults(suiteName: suite) {
            defaults = custom
        } else {
            defaults = .standard
        }
        onboardingPage = min(4, max(1, arguments.integer(forKey: "NPOnboardingPage"))) - 1
        openMenu = arguments.bool(forKey: "NPOpenMenu")
        snapshotPath = arguments.string(forKey: "NPSnapshot")
        demoMentions = arguments.bool(forKey: "NPDemoMentions") || (openMenu && snapshotPath != nil)
    }
}

@MainActor
enum Snapshot {
    /// Writes `window` as a PNG. Prefers the window server's composited image (keeps vibrancy,
    /// materials and the shadow); an app may capture its own windows without Screen Recording
    /// permission. Falls back to drawing the view hierarchy, which loses vibrant content.
    static func write(_ window: NSWindow, to path: String) -> Bool {
        let rep: NSBitmapImageRep
        if let image = composited(window) {
            rep = NSBitmapImageRep(cgImage: image)
        } else {
            guard let view = window.contentView?.superview ?? window.contentView,
                  let cached = view.bitmapImageRepForCachingDisplay(in: view.bounds)
            else { return false }
            view.cacheDisplay(in: view.bounds, to: cached)
            rep = cached
        }
        guard let png = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }

    /// `CGWindowListCreateImage` is marked unavailable in the macOS 15+ SDK but still exported;
    /// ScreenCaptureKit would need Screen Recording permission even for our own window.
    private static func composited(_ window: NSWindow) -> CGImage? {
        typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { return nil }
        let create = unsafeBitCast(symbol, to: Fn.self)
        let includingWindow: UInt32 = 1 << 3
        let bestResolution: UInt32 = 1 << 3
        let image = create(.null, includingWindow, UInt32(window.windowNumber), bestResolution)?.takeRetainedValue()
        guard let image, image.width > 1, image.height > 1 else { return nil }
        return image
    }

    /// The visible window to capture: the menu panel when it was opened, else the onboarding window.
    static func target(menu: Bool) -> NSWindow? {
        let visible = NSApp.windows.filter { $0.isVisible && !$0.className.contains("StatusBar") }
        return menu
            ? visible.first { $0.title != "Welcome to NamePing" && $0.title != "NamePing Settings" }
            : visible.first { $0.title == "Welcome to NamePing" }
    }
}

/// Opens the MenuBarExtra panel by clicking our status item (no public API for this).
@MainActor
enum MenuBarPanel {
    static func open() {
        Task {
            try? await Task.sleep(for: .milliseconds(500))
            for window in NSApp.windows where window.className.contains("StatusBar") {
                if let button = findButton(in: window.contentView) {
                    button.performClick(nil)
                    return
                }
            }
        }
    }

    private static func findButton(in view: NSView?) -> NSStatusBarButton? {
        guard let view else { return nil }
        if let button = view as? NSStatusBarButton { return button }
        for subview in view.subviews {
            if let button = findButton(in: subview) { return button }
        }
        return nil
    }
}
