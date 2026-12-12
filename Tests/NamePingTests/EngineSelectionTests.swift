import Foundation
import NamePingCore
import NamePingSpeech
import Testing
@testable import NamePing

private actor LocaleProvider {
    var calls = 0
    var first: CheckedContinuation<[Locale]?, Never>?
    func read() async -> [Locale]? {
        calls += 1
        if calls == 1 { return await withCheckedContinuation { first = $0 } }
        return [Locale(identifier: "en_US")]
    }
    func finishFirst() {
        first?.resume(returning: [Locale(identifier: "hi_IN")])
    }
}

@MainActor @Test(.timeLimit(.minutes(1))) func sharedLocaleScanRejectsStaleSelection() async {
    let provider = LocaleProvider()
    let selection = EngineSelection { await provider.read() }
    let old = selection.select(.apple, languages: [.hindi])
    while await provider.calls == 0 { await Task.yield() }
    let current = selection.select(.apple, languages: [.english, .bengali])
    let preparation = await selection.value()
    #expect(await current.value == preparation)
    #expect(preparation?.engine == .whisper)
    #expect(preparation?.unsupported == [.bengali])
    #expect(preparation?.fallbackReason?.contains("Bengali") == true)
    await provider.finishFirst()
    _ = await old.value
    #expect(selection.resolved == preparation)
    #expect(await selection.value() == preparation)
    #expect(await provider.calls == 2)
    selection.select(.apple, languages: [.english])
    let supported = await selection.value()
    #expect(supported?.engine == .apple && supported?.unsupported == [])
    #expect(await provider.calls == 3)
}
