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
    private static let ownerKey = "pushTokenOwnerID"

    private let defaults: UserDefaults
    private let resetToken: @MainActor () async throws -> Void

    init(defaults: UserDefaults = .standard, resetToken: @escaping @MainActor () async throws -> Void) {
        self.defaults = defaults
        self.resetToken = resetToken
    }

    /// Call before registering the token for `userID`. Returns `false` when the token still belongs
    /// to another account and could not be replaced: do not register it, a later call tries again.
    func claim(for userID: String) async -> Bool {
        defaults.set(userID, forKey: Self.ownerKey)
        return true
    }

    /// Call when nobody is signed in: a signed-out phone gets no account's pushes.
    func release() async {
        defaults.removeObject(forKey: Self.ownerKey)
    }
}
