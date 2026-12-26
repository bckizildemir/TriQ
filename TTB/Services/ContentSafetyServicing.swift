import Foundation

/// Everything `ContentSafetyStore` needs from the backend. The app uses `ContentSafetyService`,
/// the tests a fake. The writes throw `ContentSafetyError`.
protocol ContentSafetyServicing: Sendable {
    /// Streams everyone `userId` has blocked. `onChange` runs on the main actor.
    func blockedPeopleListener(
        userId: String,
        onChange: @escaping @MainActor @Sendable (Result<BlockedPeopleSnapshot, Error>) -> Void
    ) async -> any BlockedPeopleListenerHandle

    /// Repeating a report of the same content is harmless: the server keeps one.
    func submitReport(_ content: ReportedContent, reason: ContentReportReason) async throws
    func block(_ target: BlockTarget) async throws
    func unblock(personID: String, userId: String) async throws
}
