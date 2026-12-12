import Foundation
import Testing
@testable import NamePing

@Test func onlyClientAndVerifiedMeetingHelperReachTap() {
    let client = URL(fileURLWithPath: "/Applications/zoom.us.app")
    let helper = client.appending(path: "Contents/Frameworks/ZoomMeeting.app")
    let records = [
        ZoomProcess(id: 1, pid: 10, bundleID: "us.zoom.xos", verifiedBundle: client),
        ZoomProcess(id: 2, pid: 11, bundleID: "us.zoom.ZoomMeeting", verifiedBundle: helper),
        ZoomProcess(id: 3, pid: 12, bundleID: "us.zoomother.player", verifiedBundle: client),
        ZoomProcess(id: 4, pid: 13, bundleID: nil, verifiedBundle: helper),
        ZoomProcess(id: 5, pid: 14, bundleID: "us.zoom.ZoomMeeting", verifiedBundle: URL(fileURLWithPath: "/Other/ZoomMeeting.app")),
        ZoomProcess(id: 6, pid: 15, bundleID: "us.zoom.xos", verifiedBundle: client),
        ZoomProcess(id: 7, pid: 16, bundleID: "us.zoom.ZoomMeeting", verifiedBundle: nil),
        ZoomProcess(id: 8, pid: 17, bundleID: "us.zoom.unrelated", verifiedBundle: helper),
    ]
    #expect(ZoomProcess.select(records, clients: [10: client]) == [1, 2])
    #expect(ZoomProcess.select(records, clients: [:]).isEmpty)
}

@MainActor @Test func membershipChangesRetireTapsAndListener() throws {
    var ids: [UInt32] = [1]
    var change: (@MainActor () -> Void)?
    var listeners = 0
    var live: [UInt32] = []
    var delivered: [UInt32] = []
    var retired = 0
    let monitor = ProcessMonitor(read: { ids }, subscribe: { callback in
        change = callback
        listeners += 1
        return { listeners -= 1 }
    })
    try monitor.start { current in
        if !live.isEmpty { retired += 1 }
        live = current
    }
    for next: [UInt32] in [[1], [1, 2], [2], [], [3]] {
        ids = next
        change?()
        change?()
        #expect(live == next)
        delivered += live
    }
    monitor.stop()
    change?()
    #expect(delivered == [1, 1, 2, 2, 3])
    #expect(live.isEmpty && retired == 4 && listeners == 0)
}
