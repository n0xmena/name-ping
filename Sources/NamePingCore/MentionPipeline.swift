import Foundation

/// Audio → Transcriber → NameMatcher → mention callback.
public actor MentionPipeline {
    private var matcher: NameMatcher
    private let clock: @Sendable () -> Date

    public init(matcher: NameMatcher, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.matcher = matcher
        self.clock = clock
    }

    /// Apply new settings without losing dedupe/cooldown state.
    public func update(profile: NameProfile, cooldown: TimeInterval) {
        matcher.update(profile: profile)
        matcher.cooldown = cooldown
    }

    /// Runs until the transcript stream ends or the calling task is cancelled.
    public func run(
        transcriber: any Transcriber,
        audio: AsyncStream<AudioChunk>,
        onMention: @escaping @Sendable (MentionEvent) async -> Void
    ) async {
        let segments = transcriber.start(audio: audio)
        for await segment in segments {
            if let event = matcher.process(segment, now: clock()) {
                await onMention(event)
            }
        }
        transcriber.stop()
    }
}
