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
    private static let requestedEmailsKey = "emailChange.requestedEmails"
    private static let unansweredKey = "emailChange.unanswered"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        explainsEndedSession = defaults.bool(forKey: Self.explainsEndedSessionKey)
        keepUnansweredRequests()
    }

    func isRequested(by userId: String) -> Bool {
        requesterIds.contains(userId)
    }

    /// Stored before the mail is asked for: the app can quit after Auth takes the request and before it answers.
    func willRequest(_ email: String, by userId: String) {
        guard !deletedUserIds.contains(userId) else { return }
        unanswered.append([userId, email])
    }

    func requestFailed(_ email: String, by userId: String) {
        removeUnanswered(email, by: userId)
        if endedUserId == userId, !isUnanswered(userId) { defaults.removeObject(forKey: Self.sessionUserIdKey) }
    }

    func request(_ email: String, by userId: String, session: UUID) {
        removeUnanswered(email, by: userId)
        guard !deletedUserIds.contains(userId) else { return }
        if session == sessionID, endedUserId == userId {
            defaults.removeObject(forKey: Self.sessionUserIdKey)
            showNotice(for: userId)
            return
        }
        record(email, by: userId)
    }

    func finish(by userId: String) {
        requesterIds.removeAll { $0 == userId }
        requestedEmails[userId] = nil
    }

    /// Ends the request for `email` only: a later request for another address stays.
    func finish(by userId: String, changedTo email: String) {
        if let requested = requestedEmails[userId], requested.caseInsensitiveCompare(email) != .orderedSame { return }
        finish(by: userId)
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
        unanswered.removeAll { $0.first == userId }
        finish(by: userId)
        forgetSession(for: userId)
    }

    func sessionEnded() {
        guard let userId = defaults.string(forKey: Self.sessionUserIdKey) else { return }
        // Kept while a request has no answer, so the next launch still knows whose session ended.
        if !isUnanswered(userId) { defaults.removeObject(forKey: Self.sessionUserIdKey) }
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

    private var requestedEmails: [String: String] {
        get { defaults.dictionary(forKey: Self.requestedEmailsKey) as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: Self.requestedEmailsKey) }
    }

    /// `[userId, email]` for each request Auth has not answered.
    private var unanswered: [[String]] {
        get { defaults.array(forKey: Self.unansweredKey) as? [[String]] ?? [] }
        set { defaults.set(newValue, forKey: Self.unansweredKey) }
    }

    private func isUnanswered(_ userId: String) -> Bool {
        unanswered.contains { $0.first == userId }
    }

    private func removeUnanswered(_ email: String, by userId: String) {
        guard let index = unanswered.firstIndex(of: [userId, email]) else { return }
        unanswered.remove(at: index)
    }

    private func record(_ email: String, by userId: String) {
        requesterIds = requesterIds.filter { $0 != userId } + [userId]
        requestedEmails[userId] = email
    }

    /// An answer that did not arrive before the app quit never will, and Auth may have sent the mail.
    private func keepUnansweredRequests() {
        for entry in unanswered where entry.count == 2 {
            record(entry[1], by: entry[0])
        }
        defaults.removeObject(forKey: Self.unansweredKey)
    }
}
