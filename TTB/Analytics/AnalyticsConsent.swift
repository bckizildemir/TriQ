import Foundation

/// The user's answer to "Share anonymous usage data?".
enum AnalyticsConsent: String, Equatable, Sendable {
    /// Not asked yet, skipped, or an Allow taken back with Not now. Nothing is sent.
    case undetermined
    case granted
    case denied
}

/// Keeps the consent answer on this device (not per account: the data is anonymous).
struct AnalyticsConsentStore {
    private let userDefaults: UserDefaults
    private let storageKey = "analytics.consent.v1"
    private let newIdentityKey = "analytics.needsNewIdentity.v1"

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    var consent: AnalyticsConsent {
        userDefaults.string(forKey: storageKey).flatMap(AnalyticsConsent.init(rawValue:)) ?? .undetermined
    }

    /// True from a withdrawal until the next Allow has taken a new anonymous id.
    var needsNewIdentity: Bool { userDefaults.bool(forKey: newIdentityKey) }

    func clearNeedsNewIdentity() {
        userDefaults.removeObject(forKey: newIdentityKey)
    }

    func save(_ consent: AnalyticsConsent) {
        if self.consent == .granted, consent != .granted {
            userDefaults.set(true, forKey: newIdentityKey)
        }
        userDefaults.set(consent.rawValue, forKey: storageKey)
    }
}
