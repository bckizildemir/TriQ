import FirebaseAuth
import Foundation
import Synchronization
import Testing
@testable import TTB

/// A stand-in for the Firebase calls behind "change email".
private final class FakeProfileEmailChanger: ProfileEmailChanging, Sendable {
    struct State {
        var authEmail: String?
        var reauthenticateError: (any Error)?
        var sendError: (any Error)?
        var writeError: (any Error)?
        var sentTo: [String] = []
        var writes: [String] = []
    }

    private let state: Mutex<State>

    init(authEmail: String? = "old@example.com") {
        state = Mutex(State(authEmail: authEmail))
    }

    var sentTo: [String] { state.withLock { $0.sentTo } }
    var writes: [String] { state.withLock { $0.writes } }

    func update(_ change: (inout State) -> Void) {
        state.withLock { change(&$0) }
    }

    func authEmail() -> String? {
        state.withLock { $0.authEmail }
    }

    func reloadedAuthEmail() async throws -> String? {
        state.withLock { $0.authEmail }
    }

    func reauthenticate(password: String) async throws {
        if let error = state.withLock({ $0.reauthenticateError }) { throw error }
    }

    func sendVerification(beforeUpdatingEmail newEmail: String) async throws {
        if let error = state.withLock({ $0.sendError }) { throw error }
        state.withLock { $0.sentTo.append(newEmail) }
    }

    func writeStoredEmail(username: String, email: String) async throws {
        if let error = state.withLock({ $0.writeError }) { throw error }
        state.withLock { $0.writes.append(email) }
    }
}

/// #262: the stored email must stay the one Firebase Auth has, or username sign-in breaks.
@MainActor
struct EmailChangeStoreTests {
    private static func authError(_ code: AuthErrorCode) -> NSError {
        NSError(domain: AuthErrors.domain, code: code.rawValue)
    }

    @Test func aPendingChangeWritesNothingToTheStoredEmail() async {
        let changer = FakeProfileEmailChanger()
        let store = EmailChangeStore(changer: changer)

        await store.requestChange(to: " new@example.com ", password: "secret", currentEmail: "old@example.com")

        #expect(store.pendingEmail == "new@example.com")
        #expect(store.state == .idle)
        #expect(changer.sentTo == ["new@example.com"])
        #expect(changer.writes.isEmpty)
    }

    @Test func aSyncWritesTheAuthEmailAndClearsThePendingOne() async {
        let changer = FakeProfileEmailChanger()
        let store = EmailChangeStore(changer: changer)
        await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")
        changer.update { $0.authEmail = "new@example.com" }

        let written = await store.syncStoredEmailIfNeeded(storedEmail: "old@example.com", username: "berke")

        #expect(written == "new@example.com")
        #expect(changer.writes == ["new@example.com"])
        #expect(store.pendingEmail == nil)
    }

    @Test func aSyncWhileAuthStillHasTheOldEmailWritesNothingAndKeepsThePendingOne() async {
        let changer = FakeProfileEmailChanger()
        let store = EmailChangeStore(changer: changer)
        await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")

        let written = await store.syncStoredEmailIfNeeded(storedEmail: "old@example.com", username: "berke")

        #expect(written == nil)
        #expect(changer.writes.isEmpty)
        #expect(store.pendingEmail == "new@example.com")
    }

    @Test func aFailedSyncWriteKeepsThePendingEmailForTheNextLoad() async {
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")
        changer.update { $0.writeError = URLError(.notConnectedToInternet) }
        let store = EmailChangeStore(changer: changer)
        await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")

        let written = await store.syncStoredEmailIfNeeded(storedEmail: "old@example.com", username: "berke")

        #expect(written == nil)
        #expect(store.pendingEmail == "new@example.com")
    }

    @Test func aWrongPasswordIsReportedAndSendsNothing() async {
        let changer = FakeProfileEmailChanger()
        changer.update { $0.reauthenticateError = Self.authError(.wrongPassword) }
        let store = EmailChangeStore(changer: changer)

        await store.requestChange(to: "new@example.com", password: "nope", currentEmail: "old@example.com")

        #expect(store.state == .failed(.wrongPassword))
        #expect(store.pendingEmail == nil)
        #expect(changer.sentTo.isEmpty)
    }

    @Test func anInvalidCredentialCountsAsAWrongPassword() async {
        let changer = FakeProfileEmailChanger()
        changer.update { $0.reauthenticateError = Self.authError(.invalidCredential) }
        let store = EmailChangeStore(changer: changer)

        await store.requestChange(to: "new@example.com", password: "nope", currentEmail: "old@example.com")

        #expect(store.state == .failed(.wrongPassword))
    }

    @Test func anEmailAnotherAccountUsesIsReported() async {
        let changer = FakeProfileEmailChanger()
        changer.update { $0.sendError = Self.authError(.emailAlreadyInUse) }
        let store = EmailChangeStore(changer: changer)

        await store.requestChange(to: "taken@example.com", password: "secret", currentEmail: "old@example.com")

        #expect(store.state == .failed(.emailAlreadyInUse))
        #expect(store.pendingEmail == nil)
    }

    @Test func aNetworkErrorIsReported() async {
        let changer = FakeProfileEmailChanger()
        changer.update { $0.sendError = Self.authError(.networkError) }
        let store = EmailChangeStore(changer: changer)

        await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")

        #expect(store.state == .failed(.network))
    }

    @Test func aURLErrorCountsAsANetworkError() async {
        let changer = FakeProfileEmailChanger()
        changer.update { $0.reauthenticateError = URLError(.notConnectedToInternet) }
        let store = EmailChangeStore(changer: changer)

        await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")

        #expect(store.state == .failed(.network))
    }

    @Test func theSameEmailInAnotherCaseIsRefusedBeforeAnyRequest() async {
        let changer = FakeProfileEmailChanger()
        let store = EmailChangeStore(changer: changer)

        await store.requestChange(to: "OLD@example.com", password: "secret", currentEmail: "old@example.com")

        #expect(store.state == .failed(.sameEmail))
        #expect(changer.sentTo.isEmpty)
    }

    @Test func aGuestHasNoEmailToChange() async {
        let changer = FakeProfileEmailChanger(authEmail: nil)
        let store = EmailChangeStore(changer: changer)

        await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "")

        #expect(store.state == .failed(.notAvailable))
    }

    @Test func resettingClearsThePendingEmailAndTheError() async {
        let changer = FakeProfileEmailChanger()
        let store = EmailChangeStore(changer: changer)
        await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")

        store.reset()

        #expect(store.pendingEmail == nil)
        #expect(store.state == .idle)
    }
}
