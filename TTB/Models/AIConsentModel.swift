import Foundation
import Observation

/// The signed-in user's permissions to send text out, for the AI and for the image search: for the questions the app
/// asks and the Profile switches.
///
/// It writes the same `AIConsentStore` that `AIConsentGate` reads before each request, so a change
/// here counts from the next request on.
@MainActor
@Observable
final class AIConsentModel {
    private var consent: AIConsent?
    private var imageSearchConsent: AIConsent?

    @ObservationIgnored private let store: AIConsentStore
    @ObservationIgnored private let imageSearchStore: AIConsentStore
    @ObservationIgnored private var userID: String?

    init(
        store: AIConsentStore = AIConsentStore(),
        imageSearchStore: AIConsentStore = AIConsentStore(topic: .imageSearch)
    ) {
        self.store = store
        self.imageSearchStore = imageSearchStore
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

    /// The same for "Find Image", which sends the text of an answer to Pexels.
    var isImageSearchAllowed: Bool {
        get { imageSearchConsent == .granted }
        set {
            guard let userID else { return }
            let answer: AIConsent = newValue ? .granted : .denied
            imageSearchStore.save(answer, for: userID)
            imageSearchConsent = answer
        }
    }

    /// Points the model at the signed-in user, guest or account.
    func setUser(_ newUserID: String?) {
        userID = newUserID
        consent = newUserID.flatMap(store.consent(for:))
        imageSearchConsent = newUserID.flatMap(imageSearchStore.consent(for:))
    }
}
