import AppKit
import UserNotifications

enum PermissionStatus: Equatable {
    case notAsked, allowed, denied
}

/// "System Audio Recording" (Core Audio process taps). macOS has no public API to read or request
/// this permission, so this uses the TCC preflight/request functions (looked up at runtime, as
/// process-tap apps commonly do). If they're unavailable it falls back to "not asked" and lets the
/// first tap trigger the system prompt.
enum AudioCapturePermission {
    private static let service = "kTCCServiceAudioCapture"
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void

    nonisolated(unsafe) private static let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)

    static var status: PermissionStatus {
        guard let symbol = dlsym(tcc, "TCCAccessPreflight") else { return .notAsked }
        switch unsafeBitCast(symbol, to: Preflight.self)(service as CFString, nil) {
        case 0: return .allowed
        case 1: return .denied
        default: return .notAsked
        }
    }

    static func request() async -> PermissionStatus {
        guard let symbol = dlsym(tcc, "TCCAccessRequest") else { return status }
        let request = unsafeBitCast(symbol, to: Request.self)
        let granted = await withCheckedContinuation { continuation in
            request(service as CFString, nil) { continuation.resume(returning: $0) }
        }
        return granted ? .allowed : .denied
    }

    static func openSystemSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
    }
}

enum AlertsPermission {
    static var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : .current()
    }

    static func status() async -> PermissionStatus {
        guard let center else { return .notAsked }
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: return .allowed
        case .denied: return .denied
        default: return .notAsked
        }
    }

    static func request() async -> PermissionStatus {
        guard let center else { return .notAsked }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        return await status()
    }

    static func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? "dev.nameping.app"
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")!)
    }
}
