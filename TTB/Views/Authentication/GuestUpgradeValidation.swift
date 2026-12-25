import Foundation

struct GuestUpgradeValidation {
    enum Failure: Equatable {
        case invalidEmail
        case passwordMismatch
    }

    var password = "" {
        didSet { passwordFieldsDidChange() }
    }
    var confirmation = "" {
        didSet { passwordFieldsDidChange() }
    }
    private(set) var failure: Failure?

    mutating func validate(email: String) -> Bool {
        let emailPattern = #"^[A-Z0-9a-z._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$"#
        guard email.range(of: emailPattern, options: .regularExpression) != nil else {
            failure = .invalidEmail
            return false
        }
        guard password == confirmation else {
            failure = .passwordMismatch
            return false
        }
        failure = nil
        return true
    }

    private mutating func passwordFieldsDidChange() {
        if failure == .passwordMismatch, password == confirmation {
            failure = nil
        }
    }
}
