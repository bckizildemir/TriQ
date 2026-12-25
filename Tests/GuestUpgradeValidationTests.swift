import Testing
@testable import TTB

@Suite
@MainActor
struct GuestUpgradeValidationTests {
    @Test(arguments: [true, false])
    func matchingFieldsClearOnlyTheSubmittedPasswordMismatch(editPassword: Bool) {
        var form = GuestUpgradeValidation()
        form.password = "first-entry"
        form.confirmation = "second-entry"
        #expect(form.failure == nil)
        let firstSubmitAccepted = form.validate(email: "guest@example.com")
        #expect(!firstSubmitAccepted)
        #expect(form.failure == .passwordMismatch)

        if editPassword {
            form.password = "still-different"
            #expect(form.failure == .passwordMismatch)
            form.password = "second-entry"
        } else {
            form.confirmation = "still-different"
            #expect(form.failure == .passwordMismatch)
            form.confirmation = "first-entry"
        }
        #expect(form.failure == nil)

        form.confirmation = "different-again"
        #expect(form.failure == nil)
        let resubmitAccepted = form.validate(email: "guest@example.com")
        #expect(!resubmitAccepted)
        #expect(form.failure == .passwordMismatch)
    }

    @Test
    func correctingPasswordsDoesNotDismissAnInvalidEmailError() {
        var form = GuestUpgradeValidation()
        form.password = "first-entry"
        form.confirmation = "second-entry"

        let invalidEmailAccepted = form.validate(email: "not-an-email")
        #expect(!invalidEmailAccepted)
        #expect(form.failure == .invalidEmail)
        form.confirmation = "first-entry"
        #expect(form.failure == .invalidEmail)
        let correctedEmailAccepted = form.validate(email: "guest@example.com")
        #expect(correctedEmailAccepted)
        #expect(form.failure == nil)
    }
}
