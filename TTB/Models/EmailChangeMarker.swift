import Foundation

/// Opening the mailed link ends every session of the account, often while the app is closed, so the
/// sign-in screen needs this to say why the user is signed out (#314).
struct EmailChangeMarker {
    private static let requesterIdsKey = "emailChange.requesterIds"
    private static let sessionUserIdKey = "emailChange.sessionUserId"
    private static let explainsEndedSessionKey = "emailChange.explainsEndedSession"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var explainsEndedSession: Bool {
        defaults.bool(forKey: Self.explainsEndedSessionKey)
    }

    func isRequested(by userId: String) -> Bool {
        requesterIds.contains(userId)
    }

    func request(by userId: String) {
        requesterIds = requesterIds.filter { $0 != userId } + [userId]
    }

    func finish(by userId: String) {
        requesterIds.removeAll { $0 == userId }
    }

    func signedIn(as userId: String) {
        defaults.set(userId, forKey: Self.sessionUserIdKey)
        defaults.removeObject(forKey: Self.explainsEndedSessionKey)
    }

    func forgetSession() {
        defaults.removeObject(forKey: Self.sessionUserIdKey)
    }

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
