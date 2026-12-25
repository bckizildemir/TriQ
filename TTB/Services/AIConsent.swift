import Foundation

/// The user's answer to "may the text I write go to an AI company?".
enum AIConsent: String {
    case granted
    /// "Not now", or a yes that was taken back.
    case denied
}
