import FirebaseAuth
import Foundation

/// The Firebase calls behind "change email" in Edit Profile (#262). `EmailChangeStore` owns the
/// rules; this seam is what tests fake.
protocol ProfileEmailChanging: Sendable {
    /// The Firebase Auth email of the signed-in user, as the SDK has it now. `nil` for a guest or
    /// when nobody is signed in.
    func authEmail() -> String?

    /// Reloads the Auth user from the server and returns its email. Opening the verification link
    /// changes the email on the server, and the SDK learns of it only through a reload. Returns
    /// `nil` without reloading when the signed-in user is no longer `userId`.
    func reloadedAuthEmail(forUserId userId: String) async throws -> String?

    /// Proves the user knows the current password. Firebase asks for it before a sensitive change.
    /// Returns the id of that user.
    func reauthenticate(password: String) async throws -> String

    /// Mails a link to `newEmail`. Auth keeps the old email until the user opens it.
    /// Throws without sending when the signed-in user is no longer `userId`.
    func sendVerification(beforeUpdatingEmail newEmail: String, forUserId userId: String) async throws

    /// Writes `email` to the user document and the username registry, which `resolveUsername`
    /// reads at username sign-in. Keeps `username`. Throws without writing when the signed-in user
    /// is no longer `userId`.
    func writeStoredEmail(userId: String, username: String, email: String) async throws
}

/// The live adapter. It only forwards to the SDK; the rules and the error mapping are in
/// `EmailChangeStore` and `EmailChangeFailure`, which tests cover.
struct LiveProfileEmailChanger: ProfileEmailChanging {
    func authEmail() -> String? {
        guard let user = Auth.auth().currentUser, !user.isAnonymous else { return nil }
        return user.email
    }

    func reloadedAuthEmail(forUserId userId: String) async throws -> String? {
        guard let user = Auth.auth().currentUser, user.uid == userId, !user.isAnonymous else {
            return nil
        }
        try await user.reloadAsync()
        // A sign-in as another user can finish during the reload.
        guard Auth.auth().currentUser?.uid == userId else { return nil }
        return user.email
    }

    func reauthenticate(password: String) async throws -> String {
        guard let user = Auth.auth().currentUser, let email = user.email else {
            throw EmailChangeFailure.notAvailable
        }
        let credential = EmailAuthProvider.credential(withEmail: email, password: password)
        try await user.reauthenticateAsync(with: credential)
        return user.uid
    }

    func sendVerification(beforeUpdatingEmail newEmail: String, forUserId userId: String) async throws {
        guard let user = Auth.auth().currentUser, user.uid == userId else {
            throw EmailChangeFailure.notAvailable
        }
        try await user.sendEmailVerificationAsync(beforeUpdatingEmail: newEmail)
    }

    func writeStoredEmail(userId: String, username: String, email: String) async throws {
        guard Auth.auth().currentUser?.uid == userId else { throw EmailChangeFailure.notAvailable }
        // The server takes the email from the ID token, which still carries the old one until it is
        // refreshed after the change.
        try await Auth.auth().currentUser?.forceRefreshIDToken()
        // The write runs as whoever is signed in now, so check again right before it.
        guard Auth.auth().currentUser?.uid == userId else { throw EmailChangeFailure.notAvailable }
        _ = try await UsernameService().claimUsername(username, email: email, isAnonymous: false)
    }
}
