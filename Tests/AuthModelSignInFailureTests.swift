import FirebaseAuth
import Foundation
import Testing
@testable import TTB

/// #377: a wrong password at sign-in showed Firebase's technical sentence.
@MainActor
struct AuthModelSignInFailureTests {
    private static let firebaseInvalidCredentialText =
        "The supplied auth credential is malformed or has expired."

    @Test func usernameSignInWithAWrongPasswordShowsPlainWords() async {
        let (model, auth, _, _) = makeAuthModelForTesting()
        auth.signInError = Self.invalidCredentialError()
        model.identifier = "tester"
        model.password = "wrong-password"

        await model.signIn()

        #expect(model.errorState.isShowing)
        #expect(model.errorState.message != Self.firebaseInvalidCredentialText)
        #expect(model.errorState.message == Self.expectedWrongCredentialsMessage)
        #expect(model.showMainView == false)
        #expect(model.authState == .signedOut)
    }

    @Test func emailSignInWithAWrongPasswordShowsPlainWords() async {
        let (model, auth, usernameService, _) = makeAuthModelForTesting()
        auth.signInError = Self.invalidCredentialError()
        model.identifier = "user@example.com"
        model.password = "wrong-password"

        await model.signIn()

        #expect(usernameService.resolveEmailCalls.isEmpty)
        #expect(model.errorState.message == Self.expectedWrongCredentialsMessage)
        #expect(model.errorState.message != Self.firebaseInvalidCredentialText)
    }

    @Test func aWrongPasswordCodeShowsTheSamePlainWords() async {
        let (model, auth, _, _) = makeAuthModelForTesting()
        auth.signInError = NSError(
            domain: AuthErrors.domain,
            code: AuthErrorCode.wrongPassword.rawValue,
            userInfo: [NSLocalizedDescriptionKey: "The password is invalid or the user does not have a password."]
        )
        model.identifier = "tester"
        model.password = "wrong-password"

        await model.signIn()

        #expect(model.errorState.message == Self.expectedWrongCredentialsMessage)
    }

    @Test func aNetworkFailureSaysThereIsNoConnection() async {
        let (model, auth, _, _) = makeAuthModelForTesting()
        let networkText = "Network error (such as timeout, interrupted connection or unreachable host) has occurred."
        auth.signInError = NSError(
            domain: AuthErrors.domain,
            code: AuthErrorCode.networkError.rawValue,
            userInfo: [NSLocalizedDescriptionKey: networkText]
        )
        model.identifier = "tester"
        model.password = "password"

        await model.signIn()

        #expect(
            model.errorState.message
                == (AppLocalization.prefersEnglish
                    ? "No connection. Check your internet and try again."
                    : "Bağlantı yok. İnternetini kontrol edip tekrar dene.")
        )
    }

    @Test func anUnknownUsernameKeepsTheUserNotFoundMessage() async {
        let usernameService = MockUsernameService()
        usernameService.resolveEmailError = UsernameServiceError.userNotFound
        let (model, auth, _, _) = makeAuthModelForTesting(usernameService: usernameService)
        model.identifier = "missing-user"
        model.password = "password"

        await model.signIn()

        #expect(auth.signInCalls.isEmpty)
        #expect(model.errorState.message == String(localized: "auth.error.userNotFound"))
        #expect(model.errorState.message != Self.expectedWrongCredentialsMessage)
    }

    @Test(arguments: [
        ("en", "Wrong username, email or password."),
        ("tr", "Kullanıcı adı, e-posta veya şifre yanlış.")
    ])
    func catalogHasThePlainWords(language: String, expected: String) throws {
        let strings = try #require(try catalog()["strings"] as? [String: Any])
        let entry = try #require(
            strings["auth.error.wrongCredentials"] as? [String: Any],
            "auth.error.wrongCredentials is not in Localizable.xcstrings"
        )
        let localizations = try #require(entry["localizations"] as? [String: Any])
        let localization = try #require(
            localizations[language] as? [String: Any],
            "auth.error.wrongCredentials has no \(language) text"
        )
        let unit = try #require(localization["stringUnit"] as? [String: Any])
        let value = try #require(unit["value"] as? String)

        #expect(value == expected)
    }

    private static var expectedWrongCredentialsMessage: String {
        AppLocalization.prefersEnglish
            ? "Wrong username, email or password."
            : "Kullanıcı adı, e-posta veya şifre yanlış."
    }

    private static func invalidCredentialError() -> NSError {
        NSError(
            domain: AuthErrors.domain,
            code: AuthErrorCode.invalidCredential.rawValue,
            userInfo: [NSLocalizedDescriptionKey: firebaseInvalidCredentialText]
        )
    }

    private func catalog() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "TTB/Localizable.xcstrings")
        let data = try Data(contentsOf: url)

        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
