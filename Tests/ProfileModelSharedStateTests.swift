import Testing
@testable import TTB

/// Home and the profile screen share one app-wide `ProfileModel` (#70), so state that a screen
/// leaves behind outlives it. These tests cover the state that must not leak between presentations.
@MainActor
struct ProfileModelSharedStateTests {
    private static func makeModel() -> ProfileModel {
        ProfileModel(
            uiTestUsername: "saved-name",
            email: "saved@example.com",
            statistics: .init(daily: 1, weekly: 2, total: 3)
        )
    }

    /// A pending email change belongs to one account: the next user must not see its banner (#262).
    @Test func changingTheSignedInUserClearsAPendingEmailChange() async {
        let changer = StubEmailChanger()
        let model = ProfileModel(
            uiTestUsername: "saved-name",
            email: "saved@example.com",
            statistics: .init(),
            emailChanger: changer
        )
        await model.emailChange.requestChange(
            to: "new@example.com",
            password: "secret",
            currentEmail: "saved@example.com"
        )
        #expect(model.emailChange.pendingEmail == "new@example.com")

        model.applySignedInUser("")

        #expect(model.emailChange.pendingEmail == nil)
    }

    /// An alert flag that no screen showed (a failed load at launch) must not stay `true`: the
    /// profile screen only shows an alert when the flag changes, and Edit Profile would replay it.
    @Test func presentingTheProfileClearsAStaleAlertFlag() async {
        let model = Self.makeModel()
        model.alertMessage = "Old load error"
        model.showingAlert = true

        await model.refreshForPresentation()

        #expect(!model.showingAlert)
    }

    /// A UI-test fixture model has no remote data, so presenting it keeps its fixture counters.
    @Test func presentingAFixtureModelKeepsItsStatistics() async {
        let model = Self.makeModel()

        await model.refreshForPresentation()

        #expect(model.statistics.daily == 1)
        #expect(model.statistics.weekly == 2)
        #expect(model.statistics.total == 3)
    }

    /// A new account in the same process must not show the previous account's data (#70).
    @Test func changingTheSignedInUserClearsThePreviousUsersState() {
        let model = Self.makeModel()
        model.alertMessage = "Old load error"
        model.showingAlert = true

        model.applySignedInUser("")

        #expect(model.username.isEmpty)
        #expect(model.email.isEmpty)
        #expect(model.statistics.total == 0)
        #expect(!model.isAdmin)
        #expect(!model.showingAlert)

        model.applySignedInUser("new-user")

        #expect(model.username.isEmpty)
        #expect(model.email.isEmpty)
    }
}

/// Accepts every request, so a test can reach a pending email change offline.
private struct StubEmailChanger: ProfileEmailChanging {
    func authEmail() -> String? { "saved@example.com" }
    func reloadedAuthEmail() async throws -> String? { "saved@example.com" }
    func reauthenticate(password: String) async throws {}
    func sendVerification(beforeUpdatingEmail newEmail: String) async throws {}
    func writeStoredEmail(username: String, email: String) async throws {}
}
