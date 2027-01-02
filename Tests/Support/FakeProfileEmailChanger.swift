import Foundation
import Synchronization
@testable import TTB

/// Lets a test stop a fake at one step, change state, then let it go on. `pass()` reports that the
/// step began and waits for `open()`; both signals are buffered, so their order does not matter.
struct TestGate: Sendable {
    private let started: AsyncStream<Void>
    private let startedSignal: AsyncStream<Void>.Continuation
    private let release: AsyncStream<Void>
    private let releaseSignal: AsyncStream<Void>.Continuation

    init() {
        (started, startedSignal) = AsyncStream.makeStream()
        (release, releaseSignal) = AsyncStream.makeStream()
    }

    func pass() async {
        startedSignal.yield()
        for await _ in release { return }
    }

    func waitUntilStarted() async {
        for await _ in started { return }
    }

    func open() {
        releaseSignal.yield()
    }
}

extension EmailChangeMarker {
    static func isolated() -> EmailChangeMarker {
        guard let defaults = UserDefaults(suiteName: UUID().uuidString) else {
            preconditionFailure("No defaults for a new suite name")
        }
        return EmailChangeMarker(defaults: defaults)
    }

    /// A marker on a named suite, so a second one reads what the first one stored.
    static func stored(in suiteName: String) -> EmailChangeMarker {
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            preconditionFailure("No defaults for suite \(suiteName)")
        }
        return EmailChangeMarker(defaults: defaults)
    }
}

/// A stand-in for the Firebase calls behind "change email".
final class FakeProfileEmailChanger: ProfileEmailChanging, Sendable {
    struct Write: Equatable {
        var userId: String
        var username: String
        var email: String
    }

    struct State {
        var authEmail: String?
        var reauthenticateError: (any Error)?
        var sendError: (any Error)?
        var writeError: (any Error)?
        var sentTo: [String] = []
        var writeRecords: [Write] = []
        var reloadCount = 0
    }

    private let state: Mutex<State>
    private let signedInUserId: String
    private let reloadGate: TestGate?
    private let reauthenticateGate: TestGate?
    private let sendGate: TestGate?
    private let writeGate: TestGate?

    init(
        authEmail: String? = "old@example.com",
        signedInUserId: String = "user-1",
        reloadGate: TestGate? = nil,
        reauthenticateGate: TestGate? = nil,
        sendGate: TestGate? = nil,
        writeGate: TestGate? = nil
    ) {
        state = Mutex(State(authEmail: authEmail))
        self.signedInUserId = signedInUserId
        self.reloadGate = reloadGate
        self.reauthenticateGate = reauthenticateGate
        self.sendGate = sendGate
        self.writeGate = writeGate
    }

    var sentTo: [String] { state.withLock { $0.sentTo } }
    var writeRecords: [Write] { state.withLock { $0.writeRecords } }
    var reloadCount: Int { state.withLock { $0.reloadCount } }
    var writes: [String] { writeRecords.map(\.email) }

    func update(_ change: (inout State) -> Void) {
        state.withLock { change(&$0) }
    }

    func authEmail() -> String? {
        state.withLock { $0.authEmail }
    }

    func reloadedAuthEmail(forUserId userId: String) async throws -> String? {
        await reloadGate?.pass()
        state.withLock { $0.reloadCount += 1 }
        return state.withLock { $0.authEmail }
    }

    func reauthenticate(password: String) async throws -> String {
        await reauthenticateGate?.pass()
        if let error = state.withLock({ $0.reauthenticateError }) { throw error }
        return signedInUserId
    }

    func sendVerification(beforeUpdatingEmail newEmail: String, forUserId userId: String) async throws {
        await sendGate?.pass()
        if let error = state.withLock({ $0.sendError }) { throw error }
        state.withLock { $0.sentTo.append(newEmail) }
    }

    func writeStoredEmail(userId: String, username: String, email: String) async throws {
        await writeGate?.pass()
        if let error = state.withLock({ $0.writeError }) { throw error }
        state.withLock { $0.writeRecords.append(Write(userId: userId, username: username, email: email)) }
    }
}

/// Records each claim from Edit Profile and fails it when `error` is set. With a `gate`, the claim
/// waits there, so a test can look at the model while a save is in flight.
final class FakeProfileUsernameClaimer: ProfileUsernameClaiming, Sendable {
    struct Claim: Equatable {
        var username: String
        var email: String?
    }

    private let claimRecords = Mutex<[Claim]>([])
    private let error: (any Error)?
    private let gate: TestGate?

    init(error: (any Error)? = nil, gate: TestGate? = nil) {
        self.error = error
        self.gate = gate
    }

    var claims: [Claim] { claimRecords.withLock { $0 } }

    func claimUsername(_ username: String, email: String?) async throws {
        claimRecords.withLock { $0.append(Claim(username: username, email: email)) }
        await gate?.pass()
        if let error { throw error }
    }
}
