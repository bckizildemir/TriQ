import FirebaseAuth
import Foundation

/// Why a change-email request failed, in terms the Edit Profile sheet can explain (#262).
enum EmailChangeFailure: LocalizedError, Equatable {
    /// The typed email has no `@`.
    case invalidEmail
    /// The new email is the current one.
    case sameEmail
    /// The password does not match the account.
    case wrongPassword
    /// Another account already uses the new email.
    case emailAlreadyInUse
    /// No connection, or the request timed out.
    case network
    case tooManyRequests
    /// A guest, or nobody is signed in: there is no email to change.
    case notAvailable
    /// Anything else, with the SDK's own text.
    case other(String)

    /// Maps what the Firebase SDK throws. Firebase Auth with email enumeration protection answers a
    /// wrong password with `invalidCredential`, so both mean "wrong password" here: the user has just
    /// typed the password, and the email is the one the account signed in with.
    init(error: Error) {
        if let failure = error as? EmailChangeFailure {
            self = failure
            return
        }
        let nsError = error as NSError
        if nsError.domain == AuthErrors.domain, let code = AuthErrorCode(rawValue: nsError.code) {
            switch code {
            case .wrongPassword, .invalidCredential:
                self = .wrongPassword
            case .emailAlreadyInUse:
                self = .emailAlreadyInUse
            case .invalidEmail:
                self = .invalidEmail
            case .networkError:
                self = .network
            case .tooManyRequests:
                self = .tooManyRequests
            default:
                self = .other(nsError.localizedDescription)
            }
        } else if nsError.domain == NSURLErrorDomain {
            self = .network
        } else {
            self = .other(nsError.localizedDescription)
        }
    }

    var errorDescription: String? {
        switch self {
        case .invalidEmail:
            String(localized: "profile.emailChange.error.invalidEmail")
        case .sameEmail:
            String(localized: "profile.emailChange.error.sameEmail")
        case .wrongPassword:
            String(localized: "profile.emailChange.error.wrongPassword")
        case .emailAlreadyInUse:
            String(localized: "profile.emailChange.error.emailInUse")
        case .network:
            String(localized: "profile.emailChange.error.network")
        case .tooManyRequests:
            String(localized: "profile.emailChange.error.tooManyRequests")
        case .notAvailable:
            String(localized: "profile.emailChange.error.notAvailable")
        case .other(let message):
            String(
                format: String(localized: "profile.emailChange.error.other"),
                locale: AppLocalization.currentLocale,
                message
            )
        }
    }
}
