import Foundation

/// Audio → Transcriber → NameMatcher → mention callback.
public actor MentionPipeline {
    private var runID = UUID()
    private var active: (any Transcriber)?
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
        onSuppressed: @Sendable () async -> Void = {},
        onMention: @escaping @Sendable (MentionEvent) async -> Void
    ) async throws {
        guard !Task.isCancelled else { return }
        let id = UUID()
        runID = id
        active?.stop()
        active = transcriber
        matcher.beginSession()
        defer {
            if runID == id {
                active = nil
                transcriber.stop()
            }
        }
        let segments = transcriber.start(audio: audio)
        for try await segment in segments {
            guard runID == id, !Task.isCancelled else { break }
            // Main-actor delivery may suspend across pause or replacement. Commit the
            // cooldown only if that run still owns the pipeline after delivery.
            var candidate = matcher
            if let match = candidate.occurrence(segment, now: clock()) {
                switch match {
                case .alert(let event): await onMention(event)
                case .suppressed: await onSuppressed()
                }
                guard runID == id, !Task.isCancelled else { break }
            }
            matcher.commitRecognition(from: candidate)
        }
    }
}
