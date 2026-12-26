import FirebaseFunctions
import Foundation
import Testing
@testable import TTB

struct UsernameRefusalTests {
    @Test(arguments: [("username-not-allowed", true), ("something-else", false)])
    func aRefusedNameIsToldApartFromABadOne(reason: String, isRefused: Bool) {
        let serverError = NSError(
            domain: FunctionsErrorDomain,
            code: FunctionsErrorCode.invalidArgument.rawValue,
            userInfo: [FunctionsErrorDetailsKey: ["reason": reason]]
        )

        let error = UsernameService().mapFunctionsError(serverError, context: .claimUsername)

        switch error as? UsernameServiceError {
        case .usernameNotAllowed: #expect(isRefused)
        case .invalidUsername: #expect(!isRefused)
        default: Issue.record("unexpected \(error)")
        }
    }
}
