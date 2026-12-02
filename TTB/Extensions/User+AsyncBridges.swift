import FirebaseAuth
import Foundation

/// The `nonisolated(nonsending)` completion-handler bridges for Firebase `User`. The SDK's own
/// `async` overloads are not `nonisolated(nonsending)`, so calling them from an actor that holds
/// the `User` is a region error. These run on the caller's executor instead.
extension User {
    /// Satisfies `AuthModelUser.deleteAsync()`.
    nonisolated(nonsending) func deleteAsync() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            delete { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    /// Used by `AccountDeletionService`'s reauthentication step.
    nonisolated(nonsending) func reauthenticateAsync(with credential: AuthCredential) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            reauthenticate(with: credential) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    /// Used by `LiveProfileEmailChanger`: Firebase mails a link to `newEmail`, and the Auth email
    /// changes only after the user opens it.
    nonisolated(nonsending) func sendEmailVerificationAsync(beforeUpdatingEmail newEmail: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sendEmailVerification(beforeUpdatingEmail: newEmail) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    /// Used by `LiveAccountDeletionOperations` to find out whether the account still exists.
    nonisolated(nonsending) func reloadAsync() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            reload { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    /// Satisfies `AuthModelUser.forceRefreshIDToken()`.
    nonisolated(nonsending) func forceRefreshIDToken() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            getIDTokenForcingRefresh(true) { _, error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }
}
