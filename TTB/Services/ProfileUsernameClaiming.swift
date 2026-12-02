import FirebaseAuth
import Foundation

/// The server call behind "save" in Edit Profile. `ProfileModel` owns the rules; this seam is what
/// tests fake, so a failed claim can be tested without Firebase.
protocol ProfileUsernameClaiming: Sendable {
    /// Claims `username` for the signed-in user and keeps `email` in the registry. Throws a
    /// `UsernameServiceError` the model shows to the user.
    func claimUsername(_ username: String, email: String?) async throws
}

/// The live adapter. It only forwards to the SDK.
struct LiveProfileUsernameClaimer: ProfileUsernameClaiming {
    func claimUsername(_ username: String, email: String?) async throws {
        // The server takes the email from the ID token. After "change email" (#262) the token can
        // still carry the old one, so refresh it first. Best effort: a refresh that fails must not
        // block a save that worked before.
        _ = try? await Auth.auth().currentUser?.forceRefreshIDToken()
        _ = try await UsernameService().claimUsername(
            username,
            email: email,
            isAnonymous: Auth.auth().currentUser?.isAnonymous
        )
    }
}
