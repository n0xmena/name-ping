import AppKit
import NamePingCore
import UserNotifications

/// Banner per Design/spec.md §4. Clicking it brings Zoom to the front.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    func activate() {
        AlertsPermission.center?.delegate = self
    }

    func notify(_ event: MentionEvent, playSound: Bool) {
        guard let center = AlertsPermission.center else { return }
        let content = UNMutableNotificationContent()
        content.title = "Someone said “\(event.matchedVariant)”"
        content.subtitle = "Zoom"
        content.body = Self.quoted(event.snippet, limit: 120)
        content.sound = playSound ? .default : nil
        content.threadIdentifier = "mentions"
        content.interruptionLevel = .active
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// “…snippet…” in curly quotes, cut to about `limit` characters.
    static func quoted(_ snippet: String, limit: Int) -> String {
        var text = snippet
        if text.count > limit - 2 {
            text = String(text.prefix(limit - 3)).trimmingCharacters(in: .whitespaces)
            if !text.hasSuffix("…") { text += "…" }
        }
        return "“\(text)”"
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        _ = await MainActor.run {
            NSRunningApplication.runningApplications(withBundleIdentifier: AppModel.zoomBundleID).first?.activate()
        }
    }
}
