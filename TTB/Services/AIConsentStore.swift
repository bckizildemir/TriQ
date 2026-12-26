import Foundation

/// Keeps the answer on this device, one per user, so a second person on the same phone is asked
/// again. "Continue" on the old Trio notice (`AITabDisclosureStore`) is not an answer to this.
struct AIConsentStore: Sendable {
    /// The name, not the object: `UserDefaults` is not `Sendable`, and the AI actor reads this store.
    private let suiteName: String?

    /// `nil` is the app's standard defaults. A test passes its own suite.
    init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private var userDefaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    /// `nil` when this user has not answered yet.
    func consent(for userID: String) -> AIConsent? {
        userDefaults.string(forKey: Self.key(for: userID)).flatMap(AIConsent.init(rawValue:))
    }

    /// Saving `.denied` takes an earlier yes back.
    func save(_ consent: AIConsent, for userID: String) {
        userDefaults.set(consent.rawValue, forKey: Self.key(for: userID))
    }

    private static func key(for userID: String) -> String {
        "ai.consent.v1.\(userID)"
    }
}
