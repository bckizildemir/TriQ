import Foundation
import Observation

/// The signed-in user's AI permission, for the permission sheet and the Profile switch.
///
/// It writes the same `AIConsentStore` that `AIConsentGate` reads before each request, so a change
/// here counts from the next request on.
@MainActor
@Observable
final class AIConsentModel {
    private var consent: AIConsent?

    @ObservationIgnored private let store: AIConsentStore
    @ObservationIgnored private var userID: String?

    init(store: AIConsentStore = AIConsentStore()) {
        self.store = store
    }

    /// False until this user says yes. Without a signed-in user a change is dropped.
    var isAllowed: Bool {
        get { consent == .granted }
        set {
            guard let userID else { return }
            let answer: AIConsent = newValue ? .granted : .denied
            store.save(answer, for: userID)
            consent = answer
        }
    }

    /// Points the model at the signed-in user, guest or account.
    func setUser(_ newUserID: String?) {
        userID = newUserID
        consent = newUserID.flatMap(store.consent(for:))
    }
}
