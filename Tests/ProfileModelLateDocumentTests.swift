import Foundation
import Testing
@testable import TTB

/// `ProfileModel` loads when the signed-in user changes. At a sign-up that is before the server has
/// written the user document, and a guest upgrade keeps the uid, so neither load sees the final name.
/// Opening Profile must show it without a relaunch.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct ProfileModelLateDocumentTests {
    private static let email = "alice@example.com"
    private static let guest: [String: Any] = ["username": "Guest User", "email": ""]
    private static let alice: [String: Any] = ["username": "alice", "email": email, "totalAnswered": 4]

    private static func makeModel(
        reader: FakeProfileDocumentReader,
        loadsRemoteData: Bool = true
    ) -> ProfileModel {
        ProfileModel(
            startsAuthListener: false,
            loadsRemoteData: loadsRemoteData,
            documentReader: reader,
            emailChanger: FakeProfileEmailChanger(authEmail: email),
            usernameClaimer: FakeProfileUsernameClaimer()
        )
    }

    @Test func openingProfileAfterASignUpShowsTheNewAccount() async {
        let reader = FakeProfileDocumentReader(document: nil)
        let model = Self.makeModel(reader: reader)
        model.applySignedInUser("uid-1")
        await reader.waitUntilRead()
        #expect(model.username.isEmpty)

        reader.document = Self.alice
        await model.refreshForPresentation()

        #expect(model.username == "alice")
        #expect(model.email == Self.email)
        #expect(model.statistics.total == 4)
    }

    @Test func openingProfileAfterAGuestUpgradeShowsTheChosenName() async {
        let reader = FakeProfileDocumentReader(document: Self.guest)
        let model = Self.makeModel(reader: reader)
        model.applySignedInUser("uid-1")
        await reader.waitUntilRead()
        #expect(model.username == "Guest User")

        reader.document = Self.alice
        await model.refreshForPresentation()

        #expect(model.username == "alice")
        #expect(model.email == Self.email)
    }

    /// The refresh read the old name, then the user saved a new one: the saved name must stay.
    @Test func aRefreshThatStartedBeforeASaveKeepsTheSavedName() async {
        let reader = FakeProfileDocumentReader(document: Self.alice)
        let model = Self.makeModel(reader: reader)
        model.applySignedInUser("uid-1")
        await reader.waitUntilRead()
        let gate = TestGate()
        reader.gate = gate

        let refresh = Task { await model.refreshForPresentation() }
        await gate.waitUntilStarted()
        model.username = "alice-new"
        model.setLoadedProfileForTesting(username: "alice-new", email: Self.email)
        gate.open()
        await refresh.value

        #expect(model.username == "alice-new")
    }

    /// The model is shared, so a slow load of the previous account must not land in the next one.
    @Test func aLoadThatEndsAfterAnAccountSwitchShowsNothingOfTheOldAccount() async {
        let reader = FakeProfileDocumentReader(document: Self.alice)
        let model = Self.makeModel(reader: reader, loadsRemoteData: false)
        model.applySignedInUser("uid-1")
        let gate = TestGate()
        reader.gate = gate

        let load = Task { await model.loadUserProfile() }
        await gate.waitUntilStarted()
        model.applySignedInUser("uid-2")
        gate.open()
        await load.value

        #expect(model.username.isEmpty)
        #expect(model.email.isEmpty)
        #expect(model.statistics.total == 0)
        #expect(!model.isLoading)
    }

    @Test func aCounterReadThatEndsAfterAnAccountSwitchChangesNothing() async {
        let reader = FakeProfileDocumentReader(document: Self.alice)
        let model = Self.makeModel(reader: reader, loadsRemoteData: false)
        model.applySignedInUser("uid-1")
        let gate = TestGate()
        reader.gate = gate

        let load = Task { await model.loadStatistics() }
        await gate.waitUntilStarted()
        model.applySignedInUser("uid-2")
        gate.open()
        await load.value

        #expect(model.statistics.total == 0)
    }
}
