import Foundation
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
            emailChanger: changer,
            emailChangeMarker: .isolated()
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

    // MARK: Syncing the stored email after "change email" (#262)

    private static let fixtureUserId = "ui-test-profile-user"

    private static func makeModel(
        changer: FakeProfileEmailChanger,
        claimer: FakeProfileUsernameClaimer = FakeProfileUsernameClaimer()
    ) -> ProfileModel {
        ProfileModel(
            uiTestUsername: "saved-name",
            email: "saved@example.com",
            statistics: .init(),
            emailChanger: changer,
            emailChangeMarker: .isolated(),
            usernameClaimer: claimer
        )
    }

    @Test func aSyncWritesTheAuthEmailForTheLoadedUserAndShowsIt() async {
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")
        let model = Self.makeModel(changer: changer)

        await model.syncStoredEmail(forUserId: Self.fixtureUserId)

        #expect(changer.writeRecords == [
            .init(userId: Self.fixtureUserId, username: "saved-name", email: "new@example.com")
        ])
        #expect(model.email == "new@example.com")
    }

    /// Runs a sync that stops in the Auth reload, applies `change` there, then lets it finish.
    private static func syncWhile(
        _ model: ProfileModel,
        changer: FakeProfileEmailChanger,
        gate: TestGate,
        change: () -> Void
    ) async {
        let sync = Task { await model.syncStoredEmail(forUserId: fixtureUserId) }
        await gate.waitUntilStarted()
        change()
        gate.open()
        await sync.value
    }

    @Test func aSyncWritesNothingWhenAnotherUserSignsInDuringTheReload() async {
        let gate = TestGate()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com", reloadGate: gate)
        let model = Self.makeModel(changer: changer)

        await Self.syncWhile(model, changer: changer, gate: gate) {
            model.applySignedInUser("other-user")
        }

        #expect(changer.writes.isEmpty)
        #expect(model.email.isEmpty)
    }

    @Test func aSyncWritesNothingWhenTheStoredEmailChangesDuringTheReload() async {
        let gate = TestGate()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com", reloadGate: gate)
        let model = Self.makeModel(changer: changer)

        await Self.syncWhile(model, changer: changer, gate: gate) {
            model.setLoadedProfileForTesting(username: "saved-name", email: "edited@example.com")
        }

        #expect(changer.writes.isEmpty)
    }

    /// The write re-claims the username, so a name saved during the reload must win (#262).
    @Test func aSyncWritesNothingWhenTheUsernameChangesDuringTheReload() async {
        let gate = TestGate()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com", reloadGate: gate)
        let model = Self.makeModel(changer: changer)

        await Self.syncWhile(model, changer: changer, gate: gate) {
            model.setLoadedProfileForTesting(username: "new-name", email: "saved@example.com")
        }

        #expect(changer.writes.isEmpty)
        #expect(model.email == "saved@example.com")
    }

    @Test func aSyncWritesNothingWhileASaveIsInFlight() async {
        let claimGate = TestGate()
        let claimer = FakeProfileUsernameClaimer(error: URLError(.notConnectedToInternet), gate: claimGate)
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")
        let model = Self.makeModel(changer: changer, claimer: claimer)
        model.username = "draft-name"
        let save = Task { await model.updateProfile() }
        await claimGate.waitUntilStarted()
        #expect(model.isLoading)

        await model.syncStoredEmail(forUserId: Self.fixtureUserId)

        #expect(changer.writes.isEmpty)
        claimGate.open()
        _ = await save.value
    }

    // MARK: A failed save in Edit Profile

    /// The edit sheet writes its drafts into the shared model before the save; a failed claim must
    /// bring back the saved username and email instead of showing the drafts as saved.
    @Test func aFailedClaimRestoresTheSavedUsernameAndEmail() async {
        let claimer = FakeProfileUsernameClaimer(error: URLError(.notConnectedToInternet))
        let model = Self.makeModel(changer: FakeProfileEmailChanger(), claimer: claimer)
        model.username = "  draft-name "
        model.email = "typed@example.com"

        await model.updateProfile()

        #expect(claimer.claims == [.init(username: "draft-name", email: "saved@example.com")])
        #expect(model.username == "saved-name")
        #expect(model.email == "saved@example.com")
        #expect(model.showingAlert)
        #expect(!model.isLoading)
    }

    /// An older name the server now refuses must not stop a save that keeps it, such as a new photo.
    @Test func aSaveThatKeepsTheUsernameDoesNotClaimItAgain() async {
        let claimer = FakeProfileUsernameClaimer(error: URLError(.badServerResponse))
        let saver = FakeProfileEditSaver()
        let model = ProfileModel(
            uiTestUsername: "saved-name",
            email: "saved@example.com",
            statistics: .init(),
            emailChanger: FakeProfileEmailChanger(),
            usernameClaimer: claimer,
            editSaver: saver
        )

        let didSave = await model.updateProfile()

        #expect(didSave)
        #expect(claimer.claims.isEmpty)
        #expect(!model.showingAlert)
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
    func reloadedAuthEmail(forUserId userId: String) async throws -> String? { "saved@example.com" }
    func reauthenticate(password: String) async throws -> String { "user-1" }
    func sendVerification(beforeUpdatingEmail newEmail: String, forUserId userId: String) async throws {}
    func writeStoredEmail(userId: String, username: String, email: String) async throws {}
}
