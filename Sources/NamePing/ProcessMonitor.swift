import CoreAudio
import Foundation

/// Stay subscribed even when the last audio object disappears between meetings.
@MainActor
final class ProcessMonitor {
    typealias Subscription = (@escaping @MainActor () -> Void) throws -> () -> Void
    private let read: () throws -> [AudioObjectID]
    private let subscribe: Subscription
    private var unsubscribe: (() -> Void)?
    private var changed: (([AudioObjectID]) -> Void)?
    private var onFailure: (() -> Void)?
    private(set) var ids: [AudioObjectID] = []

    init(read: @escaping () throws -> [AudioObjectID] = ZoomAudioTap.zoomProcessObjects,
         subscribe: @escaping Subscription = ProcessMonitor.observe) {
        self.read = read
        self.subscribe = subscribe
    }

    func start(onFailure: @escaping () -> Void = {}, _ changed: @escaping ([AudioObjectID]) -> Void) throws {
        guard unsubscribe == nil else { return }
        unsubscribe = try subscribe { [weak self] in self?.refresh() }
        self.onFailure = onFailure
        self.changed = changed
        refresh()
    }

    private func refresh() {
        guard unsubscribe != nil else { return }
        do {
            replace(try Array(Set(read())).sorted())
        } catch {
            let report = onFailure
            stop()
            report?()
        }
    }

    private func replace(_ current: [AudioObjectID]) {
        guard ids != current else { return }
        ids = current
        changed?(current)
    }

    func stop() {
        unsubscribe?()
        unsubscribe = nil
        replace([])
        changed = nil
        onFailure = nil
    }

    private nonisolated static func observe(_ changed: @escaping @MainActor () -> Void) throws -> () -> Void {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { _, _ in MainActor.assumeIsolated { changed() } }
        let status = AudioObjectAddPropertyListenerBlock(system, &address, .main, block)
        guard status == noErr else { throw ZoomAudioTap.TapError.coreAudio("observe processes", status) }
        return { AudioObjectRemovePropertyListenerBlock(system, &address, .main, block) }
    }
}
