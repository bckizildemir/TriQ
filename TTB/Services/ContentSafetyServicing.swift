import Foundation

/// Cancels a blocked-people subscription. Safe to call more than once.
protocol BlockedPeopleListenerHandle: Sendable {
    func cancel()
}

/// Why a report, a block or an unblock did not happen. It holds no server text, which is English.
enum ContentSafetyError: Error, Equatable {
    case notSignedIn
    /// The question, answer or share is gone, or this user may no longer see it.
    case contentUnavailable
    /// The server does not allow it: the user's own content, a question with no author, or a closed
    /// share link. The server sends these as one code, so they cannot be told apart here.
    case notAllowed
    /// A daily limit or an App Check refusal. It carries its own localized message.
    case refused(CallableRefusal)
    case failed
}

/// Everything `ContentSafetyStore` needs from the backend. The app uses `ContentSafetyService`,
/// the tests a fake. The writes throw `ContentSafetyError`.
protocol ContentSafetyServicing: Sendable {
    /// Streams everyone `userId` has blocked. `onChange` runs on the main actor.
    func blockedPeopleListener(
        userId: String,
        onChange: @escaping @MainActor @Sendable (Result<[BlockedPerson], Error>) -> Void
    ) async -> any BlockedPeopleListenerHandle

    /// Repeating a report of the same content is harmless: the server keeps one.
    func submitReport(_ content: ReportedContent, reason: ContentReportReason) async throws
    func block(_ target: BlockTarget) async throws
    func unblock(personID: String, userId: String) async throws
}
