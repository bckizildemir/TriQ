import Foundation
import Testing
@testable import TTB

@MainActor
struct AppDeepLinkRouterTests {
    private let questionURL = URL(string: "https://triq.web.app/q/question-1")!
    private let otherQuestionURL = URL(string: "https://triq.web.app/q/question-2")!
    private let listURL = URL(string: "https://triq.web.app/l/list-code")!

    /// The new public address plus the two hosts that links shared before the move still use.
    nonisolated private static let acceptedHosts = [
        "triq.web.app",
        "ttbp-9d652.web.app",
        "ttbp-9d652.firebaseapp.com",
    ]

    @Test(arguments: acceptedHosts)
    func questionLinkOpensOnEveryAcceptedHost(host: String) throws {
        let router = AppDeepLinkRouter()

        router.handle(try #require(URL(string: "https://\(host)/q/question-1")))

        #expect(router.sharedQuestion?.questionId == "question-1")
    }

    @Test(arguments: acceptedHosts)
    func listLinkOpensOnEveryAcceptedHost(host: String) throws {
        let router = AppDeepLinkRouter()

        router.handle(try #require(URL(string: "https://\(host)/share/lists/list-code")))

        #expect(router.sharedQuestionList?.shareCode == "list-code")
    }

    @Test func linkOnAnotherHostIsIgnored() throws {
        let router = AppDeepLinkRouter()

        router.handle(try #require(URL(string: "https://example.com/q/question-1")))

        #expect(router.sharedQuestion == nil)
        #expect(router.sharedQuestionList == nil)
    }

    @Test func questionLinkThenListLinkKeepsTheQuestionOpen() {
        let router = AppDeepLinkRouter()

        router.handle(questionURL)
        router.handle(listURL)

        #expect(router.sharedQuestion?.questionId == "question-1")
        #expect(router.sharedQuestionList == nil)
    }

    @Test func listLinkThenQuestionLinkKeepsTheListOpen() {
        let router = AppDeepLinkRouter()

        router.handle(listURL)
        router.handle(questionURL)

        #expect(router.sharedQuestionList?.shareCode == "list-code")
        #expect(router.sharedQuestion == nil)
    }

    @Test func secondQuestionLinkWaitsWhileOneIsOpen() {
        let router = AppDeepLinkRouter()

        router.handle(questionURL)
        router.handle(otherQuestionURL)

        #expect(router.sharedQuestion?.questionId == "question-1")
    }

    @Test func pendingLinkShowsWhenTheOpenOneCloses() {
        let router = AppDeepLinkRouter()
        router.handle(questionURL)
        router.handle(listURL)

        router.sharedQuestion = nil

        #expect(router.sharedQuestion == nil)
        #expect(router.sharedQuestionList?.shareCode == "list-code")
    }

    @Test func latestPendingLinkWins() {
        let router = AppDeepLinkRouter()
        router.handle(questionURL)
        router.handle(listURL)
        router.handle(otherQuestionURL)

        router.sharedQuestion = nil

        #expect(router.sharedQuestion?.questionId == "question-2")
        #expect(router.sharedQuestionList == nil)
    }

    @Test func sameQuestionLinkWhileOpenIsIgnoredAndDoesNotHoldTheRouter() {
        let router = AppDeepLinkRouter()
        let thirdURL = URL(string: "https://triq.web.app/q/question-3")!

        router.handle(questionURL)
        router.handle(questionURL)
        router.sharedQuestion = nil

        #expect(router.sharedQuestion == nil)
        #expect(router.sharedQuestionList == nil)

        router.handle(thirdURL)

        #expect(router.sharedQuestion?.questionId == "question-3")
    }

    @Test func sameListLinkWhileOpenIsIgnored() {
        let router = AppDeepLinkRouter()

        router.handle(listURL)
        router.handle(listURL)
        router.sharedQuestionList = nil

        #expect(router.sharedQuestion == nil)
        #expect(router.sharedQuestionList == nil)
    }

    @Test func linkShowsAtOnceWhenNothingIsOpen() {
        let router = AppDeepLinkRouter()

        router.handle(listURL)
        router.sharedQuestionList = nil
        router.handle(questionURL)

        #expect(router.sharedQuestion?.questionId == "question-1")
    }

    // MARK: - Onboarding hold (#279)

    @Test func listLinkDuringOnboardingIsHeldNotPresented() {
        let router = AppDeepLinkRouter()
        router.isOnboardingActive = true

        router.handle(listURL)

        #expect(router.sharedQuestionList == nil)
        #expect(router.heldQuestionList?.shareCode == "list-code")
    }

    @Test func heldListLinkPresentsWhenOnboardingEnds() {
        let router = AppDeepLinkRouter()
        router.isOnboardingActive = true
        router.handle(listURL)

        router.isOnboardingActive = false

        #expect(router.sharedQuestionList?.shareCode == "list-code")
        #expect(router.heldQuestionList == nil)
    }

    @Test func listSheetAlreadyOpenWhenOnboardingStartsIsHeldAndComesBack() {
        let router = AppDeepLinkRouter()
        router.handle(listURL)

        router.isOnboardingActive = true

        #expect(router.sharedQuestionList == nil)
        #expect(router.heldQuestionList?.shareCode == "list-code")

        router.isOnboardingActive = false

        #expect(router.sharedQuestionList?.shareCode == "list-code")
    }

    @Test func latestListLinkWinsWhileHeld() throws {
        let router = AppDeepLinkRouter()
        router.isOnboardingActive = true

        router.handle(listURL)
        router.handle(try #require(URL(string: "https://triq.web.app/l/other-code")))
        router.isOnboardingActive = false

        #expect(router.sharedQuestionList?.shareCode == "other-code")
    }

    @Test func listLinkAfterOnboardingShowsAtOnce() {
        let router = AppDeepLinkRouter()
        router.isOnboardingActive = true
        router.isOnboardingActive = false

        router.handle(listURL)

        #expect(router.sharedQuestionList?.shareCode == "list-code")
        #expect(router.heldQuestionList == nil)
    }

    @Test func questionLinkIsNotHeldDuringOnboarding() {
        let router = AppDeepLinkRouter()
        router.isOnboardingActive = true

        router.handle(questionURL)

        #expect(router.sharedQuestion?.questionId == "question-1")
    }

    @Test func endingOnboardingWithNothingHeldPresentsNothing() {
        let router = AppDeepLinkRouter()
        router.isOnboardingActive = true

        router.isOnboardingActive = false

        #expect(router.sharedQuestionList == nil)
    }
}
