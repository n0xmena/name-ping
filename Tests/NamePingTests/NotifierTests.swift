import Foundation
import NamePingCore
import Testing
import UserNotifications
@testable import NamePing

@Test func notificationContainsNoEventText() throws {
    let event = MentionEvent(matchedVariant: "variantToken", snippet: "snippetToken", at: Date(), heard: "heardToken")
    let content = Notifier.content(for: event, playSound: true)
    #expect(content.title == "Someone said your name")
    #expect(content.body == "In Zoom. Open NamePing to see what was said.")
    #expect(content.subtitle.isEmpty && content.userInfo.isEmpty)
    #expect(content.threadIdentifier == "mentions")
    #expect(content.sound != nil)
    #expect(Notifier.content(for: event, playSound: false).sound == nil)
    let request = UNNotificationRequest(identifier: "test", content: content, trigger: nil)
    let data = try NSKeyedArchiver.archivedData(withRootObject: request, requiringSecureCoding: true)
    for token in [event.matchedVariant, event.snippet, event.heard] {
        #expect(data.range(of: Data(token.utf8)) == nil)
    }
}
