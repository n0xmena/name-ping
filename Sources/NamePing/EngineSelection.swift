import NamePingCore
import NamePingSpeech
import Observation

/// The menu and listening task share the same result for one settings generation.
@MainActor @Observable
final class EngineSelection {
    private let provider: SpeechEngineResolver.LocaleProvider
    private var pending: Task<ResolvedEngine, Never>?
    private(set) var resolved: ResolvedEngine?

    init(provider: @escaping SpeechEngineResolver.LocaleProvider = SpeechEngineResolver.availableLocales) {
        self.provider = provider
    }

    @discardableResult
    func select(_ engine: SpeechEngine, languages: [Language]) -> Task<ResolvedEngine, Never> {
        pending?.cancel()
        resolved = nil
        let task = Task { [weak self, provider] in
            let result = await SpeechEngineResolver.resolve(engine, languages: languages, provider: provider)
            if !Task.isCancelled { self?.resolved = result }
            return result
        }
        pending = task
        return task
    }

    func value() async -> ResolvedEngine? {
        guard let task = pending else { return nil }
        let result = await task.value
        return pending == task && !Task.isCancelled ? result : nil
    }
}
