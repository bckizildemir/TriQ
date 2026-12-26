import Foundation

/// Remembers on this device which accounts asked for a new email and have not seen it finish (#314).
///
/// Opening the mailed link ends every session of the account, often while the app is closed, so the
/// sign-in screen needs this to say why the user is signed out. A request outlives a sign-out by
/// hand, because the link still works then. It explains one ended session: a later one has another
/// reason. It holds account ids, no email.
struct EmailChangeMarker {
    private static let requesterIdsKey = "emailChange.requesterIds"
    private static let sessionUserIdKey = "emailChange.sessionUserId"
    private static let explainsEndedSessionKey = "emailChange.explainsEndedSession"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// The last session that ended was a requester's, and they did not end it by hand.
    var explainsEndedSession: Bool {
        defaults.bool(forKey: Self.explainsEndedSessionKey)
    }

    func isRequested(by userId: String) -> Bool {
        requesterIds.contains(userId)
    }

    func request(by userId: String) {
        requesterIds = requesterIds.filter { $0 != userId } + [userId]
        defaults.set(userId, forKey: Self.sessionUserIdKey)
    }

    func finish(by userId: String) {
        requesterIds.removeAll { $0 == userId }
    }

    func signedIn(as userId: String) {
        defaults.set(userId, forKey: Self.sessionUserIdKey)
        defaults.removeObject(forKey: Self.explainsEndedSessionKey)
    }

    func signedOutByHand() {
        defaults.removeObject(forKey: Self.sessionUserIdKey)
    }

    /// Also runs at each launch without a session, so it keeps the explanation the user has not
    /// acted on.
    func sessionEnded() {
        guard let userId = defaults.string(forKey: Self.sessionUserIdKey) else { return }
        defaults.removeObject(forKey: Self.sessionUserIdKey)
        guard isRequested(by: userId) else { return }
        finish(by: userId)
        defaults.set(true, forKey: Self.explainsEndedSessionKey)
    }

    private var requesterIds: [String] {
        get { defaults.stringArray(forKey: Self.requesterIdsKey) ?? [] }
        nonmutating set { defaults.set(newValue, forKey: Self.requesterIdsKey) }
    }
}
