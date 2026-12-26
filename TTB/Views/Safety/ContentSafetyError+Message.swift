import Foundation

extension ContentSafetyError {
    /// What to tell the user. A refusal brings its own text.
    var message: String {
        switch self {
        case .notSignedIn: String(localized: .safetyErrorNotSignedIn)
        case .contentUnavailable: String(localized: .safetyErrorContentUnavailable)
        case .notAllowed: String(localized: .safetyErrorNotAllowed)
        case .refused(let refusal): refusal.message
        case .failed: String(localized: .safetyErrorFailed)
        }
    }
}
