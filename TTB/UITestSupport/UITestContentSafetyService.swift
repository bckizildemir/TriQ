#if DEBUG
import Foundation

/// In-memory adapter at the report and block seam, for UI-test harnesses: nobody is blocked, and
/// every write succeeds without a backend.
struct UITestContentSafetyService: ContentSafetyServicing {
    private struct ListenerHandle: BlockedPeopleListenerHandle {
        func cancel() {}
    }

    func blockedPeopleListener(
        userId: String,
        onChange: @escaping @MainActor @Sendable (Result<BlockedPeopleSnapshot, Error>) -> Void
    ) async -> any BlockedPeopleListenerHandle {
        await onChange(.success(BlockedPeopleSnapshot(people: [], isConfirmed: true)))
        return ListenerHandle()
    }

    func submitReport(_ content: ReportedContent, reason: ContentReportReason) async throws {}
    func block(_ target: BlockTarget) async throws {}
    func unblock(personID: String, userId: String) async throws {}
}
#endif
