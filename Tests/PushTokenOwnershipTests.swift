import Foundation
import Testing
@testable import TTB

/// An FCM token registered under one account must stop working before the phone registers for
/// another, or both accounts' pushes reach the same phone.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PushTokenOwnershipTests {
    @MainActor
    private final class TokenResetter {
        private(set) var resets = 0
        var error: (any Error)?
        var gate: TestGate?

        func reset() async throws {
            resets += 1
            await gate?.pass()
            if let error { throw error }
        }
    }

    private let defaults: UserDefaults
    private let resetter = TokenResetter()

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "push-token-\(UUID().uuidString)"))
        defaults.set(PushTokenOwnership.noOwner, forKey: PushTokenOwnership.ownerKey)
    }

    private func makeOwnership() -> PushTokenOwnership {
        PushTokenOwnership(defaults: defaults, resetToken: resetter.reset)
    }

    @Test func theSameAccountKeepsItsToken() async {
        let ownership = makeOwnership()

        #expect(await ownership.claim(for: "a"))
        #expect(await ownership.claim(for: "a"))

        #expect(resetter.resets == 0)
    }

    @Test func anotherAccountGetsAFreshToken() async {
        let ownership = makeOwnership()
        _ = await ownership.claim(for: "a")

        #expect(await ownership.claim(for: "b"))

        #expect(resetter.resets == 1)
    }

    /// The previous user may have signed out in an earlier launch, so the owner is stored.
    @Test func theOwnerIsRememberedAcrossLaunches() async {
        _ = await makeOwnership().claim(for: "a")

        #expect(await makeOwnership().claim(for: "b"))

        #expect(resetter.resets == 1)
    }

    /// After an app update no owner is stored, and the token may still be registered under an
    /// account that used this phone before.
    @Test func aTokenOfUnknownOriginIsReplacedOnce() async {
        defaults.removeObject(forKey: PushTokenOwnership.ownerKey)
        let ownership = makeOwnership()

        #expect(await ownership.claim(for: "b"))
        #expect(await ownership.claim(for: "b"))

        #expect(resetter.resets == 1)
    }

    @Test func aSignedOutPhoneReplacesATokenOfUnknownOriginOnce() async {
        defaults.removeObject(forKey: PushTokenOwnership.ownerKey)
        let ownership = makeOwnership()

        await ownership.release()
        await ownership.release()

        #expect(resetter.resets == 1)
    }

    @Test func aSignOutEndsTheTokenOnce() async {
        let ownership = makeOwnership()
        _ = await ownership.claim(for: "a")

        await ownership.release()
        await ownership.release()
        #expect(await ownership.claim(for: "b"))

        #expect(resetter.resets == 1)
    }

    /// Offline: registering the old token for the new account is the bug, so wait for a later try.
    @Test func aFailedResetBlocksTheNewAccountUntilARetryWorks() async {
        let ownership = makeOwnership()
        _ = await ownership.claim(for: "a")
        resetter.error = URLError(.notConnectedToInternet)
        await ownership.release()

        #expect(await ownership.claim(for: "b") == false)
        resetter.error = nil
        #expect(await ownership.claim(for: "b"))

        #expect(resetter.resets == 3)
    }

    /// The app syncs from several places at once. A second reset would end the token the first
    /// caller just registered.
    @Test func callsAtTheSameTimeResetTheTokenOnce() async {
        let ownership = makeOwnership()
        _ = await ownership.claim(for: "a")
        let gate = TestGate()
        resetter.gate = gate

        let first = Task { await ownership.claim(for: "b") }
        await gate.waitUntilStarted()
        let second = Task { await ownership.claim(for: "b") }
        // Let the second call run up to its wait while the first is still replacing the token.
        for _ in 0..<10 { await Task.yield() }
        gate.open()

        #expect(await first.value)
        #expect(await second.value)
        #expect(resetter.resets == 1)
    }
}
