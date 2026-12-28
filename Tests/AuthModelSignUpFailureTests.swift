import FirebaseAuth
import FirebaseFunctions
import Foundation
import Testing
@testable import TTB

@MainActor
struct AuthModelSignUpFailureTests {
    nonisolated private static let rawText = "RAW SDK TEXT"

    struct Case: Sendable, CustomTestStringConvertible {
        let domain: String
        let code: Int
        let turkish: String
        let english: String

        var testDescription: String { "\(domain) \(code)" }
        var error: NSError {
            NSError(domain: domain, code: code, userInfo: [NSLocalizedDescriptionKey: AuthModelSignUpFailureTests.rawText])
        }
        @MainActor var expected: String { AppLocalization.prefersEnglish ? english : turkish }

        static func auth(_ code: AuthErrorCode, _ turkish: String, _ english: String) -> Case {
            Case(domain: AuthErrors.domain, code: code.rawValue, turkish: turkish, english: english)
        }
    }

    nonisolated private static let emailTaken = (
        tr: "Bu e-posta adresiyle zaten bir hesap var. Giriş yapmayı dene.",
        en: "There is already an account with this email address. Try signing in."
    )
    nonisolated private static let noConnection = (
        tr: "Bağlantı yok. İnternetini kontrol edip tekrar dene.",
        en: "No connection. Check your internet and try again."
    )
    nonisolated private static let notCompleted = (
        tr: "İşlem tamamlanamadı. Bağlantını kontrol edip tekrar dene.",
        en: "That didn’t go through. Check your connection and try again."
    )

    nonisolated static let accountCases: [Case] = [
        .auth(.emailAlreadyInUse, emailTaken.tr, emailTaken.en),
        .auth(.credentialAlreadyInUse, emailTaken.tr, emailTaken.en),
        .auth(.weakPassword, "Şifre en az 6 karakter olmalı.", "Password must be at least 6 characters."),
        .auth(.invalidEmail, "Lütfen geçerli bir e-posta adresi gir.", "Please enter a valid email address."),
        .auth(.networkError, noConnection.tr, noConnection.en),
        .auth(
            .tooManyRequests, "Çok fazla deneme yapıldı. Daha sonra tekrar dene.",
            "Too many attempts. Try again later."
        ),
        .auth(.internalError, notCompleted.tr, notCompleted.en),
        Case(domain: "FIRFirestoreErrorDomain", code: 14, turkish: notCompleted.tr, english: notCompleted.en)
    ]

    @Test(arguments: accountCases)
    func signUpSaysItInTheAppsLanguage(failure: Case) async {
        let (model, auth, _, _) = makeAuthModelForTesting()
        auth.createUserError = failure.error
        fillSignUpForm(of: model)

        await model.signUp()

        #expect(model.errorState.isShowing)
        #expect(model.errorState.message == failure.expected)
        #expect(model.showMainView == false)
    }

    @Test(arguments: accountCases)
    func guestUpgradeSaysItInTheAppsLanguage(failure: Case) async {
        let (model, auth, _, _) = makeAuthModelForTesting()
        let guest = MockAuthUser(uid: "guest", isAnonymous: true)
        guest.linkError = failure.error
        auth.currentUserValue = guest

        let isLinked = await model.linkAnonymousAccount(
            email: "user@example.com", password: "password", username: "tester"
        )

        #expect(isLinked == false)
        #expect(model.errorState.message == failure.expected)
    }

    @Test(arguments: [
        Case(
            domain: FunctionsErrorDomain, code: FunctionsErrorCode.unavailable.rawValue,
            turkish: "Kullanıcı adı servisine ulaşılamıyor. Lütfen tekrar dene.",
            english: "Username service is unavailable. Please try again."
        ),
        Case(domain: NSURLErrorDomain, code: NSURLErrorTimedOut, turkish: noConnection.tr, english: noConnection.en)
    ])
    func aFailedNameClaimSaysItInTheAppsLanguage(failure: Case) async {
        let usernameService = MockUsernameService()
        usernameService.claimShouldFail = true
        usernameService.claimError = UsernameService().mapFunctionsError(failure.error, context: .claimUsername)
        let (model, _, _, _) = makeAuthModelForTesting(usernameService: usernameService)
        fillSignUpForm(of: model)

        await model.signUp()

        #expect(model.errorState.message == failure.expected)
    }

    @Test func aDisabledAccountIsNotToldToCheckTheConnection() async {
        let (model, auth, _, _) = makeAuthModelForTesting()
        auth.signInError = Case.auth(.userDisabled, "", "").error
        model.email = "user@example.com"
        model.password = "password"

        await model.signIn()

        #expect(
            model.errorState.message
                == (AppLocalization.prefersEnglish ? "This account has been disabled." : "Bu hesap devre dışı bırakılmış.")
        )
    }

    @Test func aTakenNameKeepsItsOwnMessage() async {
        let usernameService = MockUsernameService()
        usernameService.claimShouldFail = true
        let (model, _, _, _) = makeAuthModelForTesting(usernameService: usernameService)
        fillSignUpForm(of: model)

        await model.signUp()

        #expect(
            model.errorState.message
                == (AppLocalization.prefersEnglish ? "This username is already taken." : "Bu kullanıcı adı zaten alınmış.")
        )
    }

    private func fillSignUpForm(of model: AuthModel) {
        model.email = "user@example.com"
        model.password = "password"
        model.confirmPassword = "password"
        model.username = "tester"
    }
}
