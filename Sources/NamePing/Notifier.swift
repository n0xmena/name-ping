import AppKit
import NamePingCore
import UserNotifications

/// Banner per Design/spec.md §4. Clicking it brings Zoom to the front.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    func activate() {
        clearMentions()
        AlertsPermission.center?.delegate = self
    }

    // Mentions are the only notifications this app produces. Include legacy requests.
    func clearMentions() {
        AlertsPermission.center?.removeAllPendingNotificationRequests()
        AlertsPermission.center?.removeAllDeliveredNotifications()
    }

    func notify(_ event: MentionEvent, playSound: Bool) {
        guard let center = AlertsPermission.center else { return }
        let content = Self.content(for: event, playSound: playSound)
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    nonisolated static func content(for _: MentionEvent, playSound: Bool) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Someone said your name"
        content.body = "In Zoom. Open NamePing to see what was said."
        content.sound = playSound ? .default : nil
        content.threadIdentifier = "mentions"
        content.interruptionLevel = .active
        return content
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
