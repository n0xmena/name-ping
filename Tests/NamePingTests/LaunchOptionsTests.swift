import Foundation
import Testing
@testable import NamePing

private final class LaunchArguments: UserDefaults, @unchecked Sendable {
    var options: [String: Any] = [:]
    override func bool(forKey key: String) -> Bool { options[key] as? Bool ?? false }
    override func string(forKey key: String) -> String? { options[key] as? String }
}

@Test func snapshotsNeverStartLiveCapture() {
    for snapshot in [false, true] {
        for menu in [false, true] {
            for demo in [false, true] {
                let arguments = LaunchArguments()
                arguments.options = ["NPOpenMenu": menu, "NPDemoMentions": demo]
                if snapshot { arguments.options["NPSnapshot"] = "synthetic.png" }
                let options = LaunchOptions(arguments: arguments)
                var sentinelDelivered = false
                func startTap() { sentinelDelivered = true }
                if options.allowsLiveCapture { startTap() }
                #expect(sentinelDelivered == (!snapshot && !demo))
                if snapshot && menu { #expect(options.demoMentions) }
            }
        }
    }
}
