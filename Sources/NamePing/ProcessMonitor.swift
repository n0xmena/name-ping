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
    private var retry: Task<Void, Never>?
    private(set) var ids: [AudioObjectID] = []

    init(read: @escaping () throws -> [AudioObjectID] = ZoomAudioTap.zoomProcessObjects,
         subscribe: @escaping Subscription = ProcessMonitor.observe) {
        self.read = read
        self.subscribe = subscribe
    }

    func start(_ changed: @escaping ([AudioObjectID]) -> Void) throws {
        guard unsubscribe == nil else { return }
        unsubscribe = try subscribe { [weak self] in self?.refresh() }
        self.changed = changed
        refresh()
    }

    private func refresh() {
        guard unsubscribe != nil else { return }
        retry?.cancel()
        do {
            replace(try Array(Set(read())).sorted())
        } catch {
            replace([])
            retry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                if !Task.isCancelled { self?.refresh() }
            }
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
        retry?.cancel()
        replace([])
        changed = nil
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
