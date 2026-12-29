import Combine
import Foundation

/// Opening the mailed link ends every session of the account, often while the app is closed, so the
/// sign-in screen needs this to say why the user is signed out (#314).
@MainActor
final class EmailChangeMarker {
    static let shared = EmailChangeMarker()
    private(set) var sessionID = UUID()
    private var endedUserId: String?
    private var deletedUserIds: Set<String> = []
    @Published private(set) var explainsEndedSession: Bool
    private static let requesterIdsKey = "emailChange.requesterIds"
    private static let sessionUserIdKey = "emailChange.sessionUserId"
    private static let explainsEndedSessionKey = "emailChange.explainsEndedSession"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        explainsEndedSession = defaults.bool(forKey: Self.explainsEndedSessionKey)
    }

    func isRequested(by userId: String) -> Bool {
        requesterIds.contains(userId)
    }

    func request(by userId: String, session: UUID? = nil) {
        guard !deletedUserIds.contains(userId) else { return }
        if session == sessionID, endedUserId == userId {
            showNotice(for: userId)
            return
        }
        requesterIds = requesterIds.filter { $0 != userId } + [userId]
    }

    func finish(by userId: String) {
        requesterIds.removeAll { $0 == userId }
    }

    func signedIn(as userId: String) {
        if defaults.string(forKey: Self.sessionUserIdKey) != userId { sessionID = UUID() }
        endedUserId = nil
        defaults.set(userId, forKey: Self.sessionUserIdKey)
        explainsEndedSession = false
        defaults.removeObject(forKey: Self.explainsEndedSessionKey)
    }

    func forgetSession() {
        sessionID = UUID()
        endedUserId = nil
        defaults.removeObject(forKey: Self.sessionUserIdKey)
    }

    func forgetSession(for userId: String) {
        guard defaults.string(forKey: Self.sessionUserIdKey) == userId || endedUserId == userId else { return }
        if endedUserId == userId {
            explainsEndedSession = false
            defaults.removeObject(forKey: Self.explainsEndedSessionKey)
        }
        forgetSession()
    }

    func accountDeleted(_ userId: String) {
        deletedUserIds.insert(userId)
        finish(by: userId)
        forgetSession(for: userId)
    }

    func sessionEnded() {
        guard let userId = defaults.string(forKey: Self.sessionUserIdKey) else { return }
        defaults.removeObject(forKey: Self.sessionUserIdKey)
        endedUserId = userId
        guard isRequested(by: userId) else { return }
        showNotice(for: userId)
    }

    private func showNotice(for userId: String) {
        finish(by: userId)
        defaults.set(true, forKey: Self.explainsEndedSessionKey)
        explainsEndedSession = true
    }

    private var requesterIds: [String] {
        get { defaults.stringArray(forKey: Self.requesterIdsKey) ?? [] }
        set { defaults.set(newValue, forKey: Self.requesterIdsKey) }
    }
}
