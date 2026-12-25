import Foundation
import Testing
@testable import TTB

/// What the permission sheet and the Profile switch change, seen from the check `AIService` runs.
@MainActor
final class AIConsentModelTests {
    private struct SignedInUser: CurrentUserIDProviding {
        let currentUserID: String?
    }

    private let suiteName = "AIConsentModelTests.\(UUID().uuidString)"
    private let store: AIConsentStore
    private let model: AIConsentModel

    init() {
        store = AIConsentStore(suiteName: suiteName)
        model = AIConsentModel(store: store)
    }

    deinit {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }

    private func gate(for userID: String) -> AIConsentGate {
        AIConsentGate(store: store, currentUser: SignedInUser(currentUserID: userID))
    }

    @Test func aNewUserHasNotAllowedAnything() {
        model.setUser("reader")

        #expect(model.isAllowed == false)
    }

    @Test func allowingOpensTheGateAndTakingItBackClosesIt() {
        model.setUser("reader")

        model.isAllowed = true
        #expect(throws: Never.self) { try gate(for: "reader").check() }

        model.isAllowed = false
        #expect(throws: AIServiceError.self) { try gate(for: "reader").check() }
        #expect(model.isAllowed == false)
    }

    @Test func eachUserKeepsTheirOwnAnswer() {
        model.setUser("reader")
        model.isAllowed = true

        model.setUser("second")
        #expect(model.isAllowed == false)
        #expect(throws: AIServiceError.self) { try gate(for: "second").check() }

        model.setUser("reader")
        #expect(model.isAllowed)
    }

    @Test func aYesWithoutAUserIsNotKept() {
        model.setUser(nil)
        model.isAllowed = true

        #expect(model.isAllowed == false)

        model.setUser("reader")
        #expect(model.isAllowed == false)
    }

    @Test func theSwitchShowsTheAnswerOfAnEarlierLaunch() {
        store.save(.granted, for: "reader")

        model.setUser("reader")

        #expect(model.isAllowed)
    }
}
