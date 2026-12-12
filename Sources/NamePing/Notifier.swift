import AppKit
import NamePingCore
import UserNotifications

/// Posts a banner for each mention and plays the system chime.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    /// UNUserNotificationCenter requires a real app bundle; `swift run` has none.
    private let center: UNUserNotificationCenter? = Bundle.main.bundleIdentifier == nil ? nil : .current()

    func requestAuthorization() {
        guard let center else { return }
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func notify(name: String, event: MentionEvent, playSound: Bool) {
        if let center {
            let content = UNMutableNotificationContent()
            content.title = "NamePing"
            content.body = "\(name) mentioned: \(event.snippet)"
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
        if playSound {
            NSSound(named: "Glass")?.play()
        }
    }

    /// Show banners even though the menu-bar app counts as frontmost.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
