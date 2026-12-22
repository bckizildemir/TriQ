import Foundation

/// Keeps one FCM token tied to one account.
///
/// The token belongs to the app install, not to the user, so after an account switch the previous
/// user's `notificationDevices` document would still hold a working token, and this phone would get
/// that user's pushes too. The app cannot delete that document: the switch already happened, and the
/// rules let only its owner do it. So the token itself is replaced. The old one stops working, and
/// the server drops the document on its next send.
@MainActor
final class PushTokenOwnership {
    /// Internal so a test can start from a known owner.
    static let ownerKey = "pushTokenOwnerID"
    /// Stored when nobody owns the token.
    static let noOwner = ""

    private let defaults: UserDefaults
    private let resetToken: @MainActor () async throws -> Void
    /// The latest call. Each call waits for the one before it, so two syncs at the same moment
    /// cannot both replace the token.
    private var latestCall: Task<Bool, Never>?

    init(defaults: UserDefaults = .standard, resetToken: @escaping @MainActor () async throws -> Void) {
        self.defaults = defaults
        self.resetToken = resetToken
    }

    /// Call before registering the token for `userID`. Returns `false` when the token still belongs
    /// to another account and could not be replaced: do not register it, a later call tries again.
    func claim(for userID: String) async -> Bool {
        await setOwner(userID)
    }

    /// Call when nobody is signed in: a signed-out phone gets no account's pushes.
    func release() async {
        _ = await setOwner(Self.noOwner)
    }

    private func setOwner(_ newOwner: String) async -> Bool {
        let call = Task { [latestCall] in
            _ = await latestCall?.value
            return await replaceTokenIfNeeded(for: newOwner)
        }
        latestCall = call
        return await call.value
    }

    /// No stored value means the owner is unknown: the first launch of a version that stores it. The
    /// token may then be registered under an earlier account, so it is replaced once.
    private func replaceTokenIfNeeded(for newOwner: String) async -> Bool {
        let owner = defaults.string(forKey: Self.ownerKey)
        guard owner != newOwner else { return true }
        if owner != Self.noOwner {
            do {
                try await resetToken()
            } catch {
                return false
            }
        }
        defaults.set(newOwner, forKey: Self.ownerKey)
        return true
    }
}
