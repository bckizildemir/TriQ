import FirebaseAuth
import Foundation
import Testing
@testable import TTB

/// #262: the stored email must stay the one Firebase Auth has, or username sign-in breaks.
@MainActor
struct EmailChangeStoreTests {
    private static func authError(_ code: AuthErrorCode) -> NSError {
        NSError(domain: AuthErrors.domain, code: code.rawValue)
    }

    @Test func aPendingChangeWritesNothingToTheStoredEmail() async {
        let changer = FakeProfileEmailChanger()
        let store = EmailChangeStore(changer: changer, marker: .isolated())

        await store.requestChange(to: " new@example.com ", password: "secret", currentEmail: "old@example.com")

        #expect(store.pendingEmail == "new@example.com")
        #expect(store.state == .idle)
        #expect(changer.sentTo == ["new@example.com"])
        #expect(changer.writes.isEmpty)
    }

    @Test func aSyncWritesTheAuthEmailAndClearsThePendingOne() async {
        let changer = FakeProfileEmailChanger()
        let store = EmailChangeStore(changer: changer, marker: .isolated())
        await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")
        changer.update { $0.authEmail = "new@example.com" }

        let written = await store.syncStoredEmailIfNeeded(
            userId: "user-1",
            storedEmail: "old@example.com",
            currentUsername: { "berke" }
        )

        #expect(written == "new@example.com")
        #expect(changer.writeRecords == [
            .init(userId: "user-1", username: "berke", email: "new@example.com")
        ])
        #expect(store.pendingEmail == nil)
    }

    @Test func aSyncWhileARequestIsSendingWritesNothing() async {
        let gate = TestGate()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com", reauthenticateGate: gate)
        let store = EmailChangeStore(changer: changer, marker: .isolated())
        let request = Task {
            await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")
        }
        await gate.waitUntilStarted()
        #expect(store.isSending)

        let written = await store.syncStoredEmailIfNeeded(
            userId: "user-1",
            storedEmail: "old@example.com",
            currentUsername: { "berke" }
        )

        #expect(written == nil)
        #expect(changer.writes.isEmpty)
        gate.open()
        await request.value
    }

    @Test func aSyncWithoutAUsernameWritesNothing() async {
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")
        let store = EmailChangeStore(changer: changer, marker: .isolated())

        let emptyName = await store.syncStoredEmailIfNeeded(
            userId: "user-1",
            storedEmail: "old@example.com",
            currentUsername: { "" }
        )
        let noName = await store.syncStoredEmailIfNeeded(
            userId: "user-1",
            storedEmail: "old@example.com",
            currentUsername: { nil }
        )

        #expect(emptyName == nil)
        #expect(noName == nil)
        #expect(changer.writes.isEmpty)
    }

    /// The write re-sends the username; a name saved during the reload must not be re-claimed as the old one.
    @Test func aSyncWritesNothingWhenTheUsernameChangesDuringTheReload() async {
        let gate = TestGate()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com", reloadGate: gate)
        let store = EmailChangeStore(changer: changer, marker: .isolated())
        var username: String? = "old-name"

        let sync = Task {
            await store.syncStoredEmailIfNeeded(
                userId: "user-1",
                storedEmail: "old@example.com",
                currentUsername: { username }
            )
        }
        await gate.waitUntilStarted()
        username = "new-name"
        gate.open()
        let written = await sync.value

        #expect(written == nil)
        #expect(changer.writes.isEmpty)
    }

    @Test func aSyncWhileAuthStillHasTheOldEmailWritesNothingAndKeepsThePendingOne() async {
        let changer = FakeProfileEmailChanger()
        let store = EmailChangeStore(changer: changer, marker: .isolated())
        await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")

        let written = await store.syncStoredEmailIfNeeded(
            userId: "user-1",
            storedEmail: "old@example.com",
            currentUsername: { "berke" }
        )

        #expect(written == nil)
        #expect(changer.writes.isEmpty)
        #expect(store.pendingEmail == "new@example.com")
    }

    @Test func aFailedRegistryWriteKeepsOnlyTheRegistryRetry() async {
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")
        changer.update { $0.writeError = URLError(.notConnectedToInternet) }
        let store = EmailChangeStore(changer: changer, marker: .isolated())
        await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")

        let written = await store.syncStoredEmailIfNeeded(
            userId: "user-1",
            storedEmail: "old@example.com",
            currentUsername: { "berke" }
        )

        #expect(written == "new@example.com")
        #expect(store.pendingEmail == nil)
        #expect(store.registryRetryEmail(for: "user-1") == "new@example.com")
        #expect(!store.isChangeRequested(by: "another-user"))
        changer.update { $0.writeError = nil }
        let retried = await store.syncStoredEmailIfNeeded(
            userId: "user-1", storedEmail: "new@example.com", currentUsername: { "berke" }
        )
        #expect(retried == "new@example.com")
        #expect(changer.writes == ["new@example.com"])
        #expect(!store.isChangeRequested(by: "user-1"))
    }

    @Test func aSecondRefreshReturnsWithoutRepeatingTheInFlightWrite() async {
        let gate = TestGate()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com", writeGate: gate)
        let store = EmailChangeStore(changer: changer, marker: .isolated())
        let first = Task {
            await store.syncStoredEmailIfNeeded(
                userId: "user-1", storedEmail: "old@example.com", currentUsername: { "berke" }
            )
        }
        await gate.waitUntilStarted()
        let duplicate = await store.syncStoredEmailIfNeeded(
            userId: "user-1", storedEmail: "new@example.com", currentUsername: { "berke" }
        )
        gate.open()
        _ = await first.value
        #expect(duplicate == nil)
        #expect(changer.reloadCount == 1)
        #expect(changer.writes == ["new@example.com"])
    }

    @Test func aWrongPasswordIsReportedAndSendsNothing() async {
        let changer = FakeProfileEmailChanger()
        changer.update { $0.reauthenticateError = Self.authError(.wrongPassword) }
        let store = EmailChangeStore(changer: changer, marker: .isolated())

        await store.requestChange(to: "new@example.com", password: "nope", currentEmail: "old@example.com")

        #expect(store.state == .failed(.wrongPassword))
        #expect(store.pendingEmail == nil)
        #expect(changer.sentTo.isEmpty)
    }

    @Test func anInvalidCredentialCountsAsAWrongPassword() async {
        let changer = FakeProfileEmailChanger()
        changer.update { $0.reauthenticateError = Self.authError(.invalidCredential) }
        let store = EmailChangeStore(changer: changer, marker: .isolated())

        await store.requestChange(to: "new@example.com", password: "nope", currentEmail: "old@example.com")

        #expect(store.state == .failed(.wrongPassword))
    }

    @Test func anEmailAnotherAccountUsesIsReported() async {
        let changer = FakeProfileEmailChanger()
        changer.update { $0.sendError = Self.authError(.emailAlreadyInUse) }
        let store = EmailChangeStore(changer: changer, marker: .isolated())

        await store.requestChange(to: "taken@example.com", password: "secret", currentEmail: "old@example.com")

        #expect(store.state == .failed(.emailAlreadyInUse))
        #expect(store.pendingEmail == nil)
    }

    @Test func aNetworkErrorIsReported() async {
        let changer = FakeProfileEmailChanger()
        changer.update { $0.sendError = Self.authError(.networkError) }
        let store = EmailChangeStore(changer: changer, marker: .isolated())

        await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")

        #expect(store.state == .failed(.network))
    }

    @Test func aURLErrorCountsAsANetworkError() async {
        let changer = FakeProfileEmailChanger()
        changer.update { $0.reauthenticateError = URLError(.notConnectedToInternet) }
        let store = EmailChangeStore(changer: changer, marker: .isolated())

        await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")

        #expect(store.state == .failed(.network))
    }

    @Test func theSameEmailInAnotherCaseIsRefusedBeforeAnyRequest() async {
        let changer = FakeProfileEmailChanger()
        let store = EmailChangeStore(changer: changer, marker: .isolated())

        await store.requestChange(to: "OLD@example.com", password: "secret", currentEmail: "old@example.com")

        #expect(store.state == .failed(.sameEmail))
        #expect(changer.sentTo.isEmpty)
    }

    @Test func aGuestHasNoEmailToChange() async {
        let changer = FakeProfileEmailChanger(authEmail: nil)
        let store = EmailChangeStore(changer: changer, marker: .isolated())

        await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "")

        #expect(store.state == .failed(.notAvailable))
    }

    @Test func resettingClearsThePendingEmailAndTheError() async {
        let changer = FakeProfileEmailChanger()
        let store = EmailChangeStore(changer: changer, marker: .isolated())
        await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")

        store.reset()

        #expect(store.pendingEmail == nil)
        #expect(store.state == .idle)
    }
}
