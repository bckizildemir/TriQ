import Foundation

/// The one check between the user's text and the AI. `AIService` runs it before every request, so
/// a new screen or a new AI feature cannot forget it.
///
/// It reads the user and the answer at call time: a sign-out or a "not now" counts at once.
struct AIConsentGate: Sendable {
    private let store: AIConsentStore
    private let currentUser: any CurrentUserIDProviding

    init(
        store: AIConsentStore = AIConsentStore(),
        currentUser: any CurrentUserIDProviding = FirebaseCurrentUserIDProvider()
    ) {
        self.store = store
        self.currentUser = currentUser
    }

    /// Throws `AIServiceError.consentRequired` unless the signed-in user said yes.
    func check() throws {
        guard let userID = currentUser.currentUserID, store.consent(for: userID) == .granted else {
            throw AIServiceError.consentRequired
        }
    }
}
