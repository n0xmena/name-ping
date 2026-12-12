import AppKit
import CoreAudio
import Security

struct ZoomProcess {
    let id: AudioObjectID
    let pid: pid_t
    let bundleID: String?
    let verifiedBundle: URL?

    static let clientID = "us.zoom.xos"
    static let meetingID = "us.zoom.ZoomMeeting"

    static func select(_ records: [Self], clients: [pid_t: URL]) -> [AudioObjectID] {
        records.compactMap { process in
            guard let bundle = process.verifiedBundle else { return nil }
            switch process.bundleID {
            case clientID:
                return clients[process.pid]?.path == bundle.path ? process.id : nil
            case meetingID:
                return clients.values.contains {
                    $0.appending(path: "Contents/Frameworks/ZoomMeeting.app").path == bundle.path
                } ? process.id : nil
            default:
                return nil
            }
        }
    }

    static func runningClients() -> [pid_t: URL] {
        var clients: [pid_t: URL] = [:]
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: clientID) {
            clients[app.processIdentifier] = verifiedBundle(pid: app.processIdentifier, id: clientID)
        }
        return clients
    }

    // Bind the Core Audio PID to the signed running code, including Zoom's team and exact identifier.
    static func verifiedBundle(pid: pid_t, id: String) -> URL? {
        guard id == clientID || id == meetingID else { return nil }
        let attributes = [kSecGuestAttributePid as String: pid] as CFDictionary
        let rule = #"anchor apple generic and certificate leaf[subject.OU] = "BJ4HAAB9B3" and identifier "\#(id)""#
        var code: SecCode?
        var requirement: SecRequirement?
        var diskCode: SecStaticCode?
        var path: CFURL?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, [], &requirement) == errSecSuccess, let requirement,
              SecCodeCheckValidity(code, [], requirement) == errSecSuccess,
              SecCodeCopyStaticCode(code, [], &diskCode) == errSecSuccess, let diskCode,
              SecCodeCopyPath(diskCode, [], &path) == errSecSuccess, let path else { return nil }
        return (path as URL).resolvingSymlinksInPath()
    }
}
