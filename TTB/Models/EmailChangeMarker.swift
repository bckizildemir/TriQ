import Foundation

/// Remembers on this device which account asked for a new email and has not seen it finish (#314).
///
/// Opening the mailed link ends every session of the account, often while the app is closed, so the
/// sign-in screen needs this to say why the user is signed out. The request outlives a sign-out by
/// hand, because the link still works then. It holds no email.
struct EmailChangeMarker {
    private static let requesterKey = "emailChange.requesterId"
    private static let isRequesterAwayKey = "emailChange.isRequesterAway"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The session that ended was the requester's, and they did not end it by hand.
    var explainsEndedSession: Bool {
        defaults.string(forKey: Self.requesterKey) != nil && !defaults.bool(forKey: Self.isRequesterAwayKey)
    }

    func isRequested(by userId: String) -> Bool {
        defaults.string(forKey: Self.requesterKey) == userId
    }

    func request(by userId: String) {
        defaults.set(userId, forKey: Self.requesterKey)
        defaults.set(false, forKey: Self.isRequesterAwayKey)
    }

    func signedIn(as userId: String) {
        defaults.set(!isRequested(by: userId), forKey: Self.isRequesterAwayKey)
    }

    func signedOutByHand() {
        defaults.set(true, forKey: Self.isRequesterAwayKey)
    }

    func clear() {
        defaults.removeObject(forKey: Self.requesterKey)
        defaults.removeObject(forKey: Self.isRequesterAwayKey)
    }
}
