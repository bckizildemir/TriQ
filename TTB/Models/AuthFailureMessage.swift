import FirebaseAuth
import FirebaseFunctions
import Foundation

/// What the account forms say about a failure. Firebase and the server describe theirs in English,
/// so only the app's own errors keep their text.
enum AuthFailureMessage {
    static func text(for error: any Error) -> String {
        switch error {
        case UsernameServiceError.unknown(let underlying), AuthModel.AuthError.unknown(let underlying):
            return text(for: underlying)
        case let ownError as any LocalizedError:
            return ownError.localizedDescription
        default:
            return text(for: error as NSError)
        }
    }

    private static func text(for error: NSError) -> String {
        switch error.domain {
        case AuthErrors.domain:
            text(for: AuthErrorCode(rawValue: error.code))
        case FunctionsErrorDomain:
            CallableRefusal(error)?.message ?? String(localized: "auth.error.usernameServiceUnavailable")
        case NSURLErrorDomain:
            String(localized: "profile.emailChange.error.network")
        default:
            String(localized: "safety.error.failed")
        }
    }

    private static func text(for code: AuthErrorCode?) -> String {
        switch code {
        case .emailAlreadyInUse, .credentialAlreadyInUse:
            String(localized: "auth.error.emailTaken")
        case .wrongPassword, .invalidCredential:
            // With email enumeration protection a wrong password is answered with `invalidCredential`.
            String(localized: "auth.error.wrongCredentials")
        case .userNotFound:
            String(localized: "auth.error.userNotFound")
        case .weakPassword:
            String(localized: "auth.error.invalidPassword")
        case .invalidEmail:
            String(localized: "auth.error.invalidEmail")
        case .userDisabled:
            String(localized: "auth.error.accountDisabled")
        case .networkError:
            String(localized: "profile.emailChange.error.network")
        case .tooManyRequests:
            String(localized: "profile.emailChange.error.tooManyRequests")
        default:
            String(localized: "safety.error.failed")
        }
    }
}
