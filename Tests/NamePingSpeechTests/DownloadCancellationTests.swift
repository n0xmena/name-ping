import Foundation
import Testing
@testable import NamePingSpeech

@Test(.timeLimit(.minutes(1))) func immediateCancellationBeforeAndDuringRegistration() async {
    for i in 0..<300 {
        let registration = DownloadRegistration()
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let task = Task {
            if i % 3 == 0 { withUnsafeCurrentTask { $0?.cancel() } }
            try await registration.wait(start: { signal.yield(()) }, cancel: {
                // A task allowed to call the delegate synchronously even before resume.
                registration.complete(.failure(CancellationError()))
                registration.complete(.success(()))
            })
        }
        if i % 3 == 1 { for await _ in started { break } }
        task.cancel()
        do {
            try await task.value
            Issue.record("Expected cancellation")
        } catch {
            #expect(error is CancellationError)
        }
    }
}
