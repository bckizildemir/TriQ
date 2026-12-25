import Foundation
import Testing
@testable import TTB

@MainActor
struct AppDeepLinkRouterTests {
    /// The unit tests run a Debug build, so the default router opens the staging site's links.
    private let questionURL = URL(string: "https://\(AppWebHost.current)/q/question-1")!
    private let otherQuestionURL = URL(string: "https://\(AppWebHost.current)/q/question-2")!
    private let listURL = URL(string: "https://\(AppWebHost.current)/l/list-code")!

    /// A Release build opens the public address plus the two hosts that links shared before the move use.
    nonisolated private static let productionHosts = [
        "triq.web.app",
        "ttbp-9d652.web.app",
        "ttbp-9d652.firebaseapp.com",
    ]

    @Test(arguments: productionHosts)
    func questionLinkOpensOnEveryAcceptedHost(host: String) throws {
        let router = AppDeepLinkRouter(environment: .production, opensListLinks: true)

        router.handle(try #require(URL(string: "https://\(host)/q/question-1")))

        #expect(router.sharedQuestion?.questionId == "question-1")
    }

    @Test(arguments: productionHosts)
    func listLinkOpensOnEveryAcceptedHost(host: String) throws {
        let router = AppDeepLinkRouter(environment: .production, opensListLinks: true)

        router.handle(try #require(URL(string: "https://\(host)/share/lists/list-code")))

        #expect(router.sharedQuestionList?.shareCode == "list-code")
    }

    @Test func linkOnAnotherHostIsIgnored() throws {
        let router = AppDeepLinkRouter(opensListLinks: true)

        router.handle(try #require(URL(string: "https://example.com/q/question-1")))

        #expect(router.sharedQuestion == nil)
        #expect(router.sharedQuestionList == nil)
    }

    @Test func questionLinkThenListLinkKeepsTheQuestionOpen() {
        let router = AppDeepLinkRouter(opensListLinks: true)

        router.handle(questionURL)
        router.handle(listURL)

        #expect(router.sharedQuestion?.questionId == "question-1")
        #expect(router.sharedQuestionList == nil)
    }

    @Test func listLinkThenQuestionLinkKeepsTheListOpen() {
        let router = AppDeepLinkRouter(opensListLinks: true)

        router.handle(listURL)
        router.handle(questionURL)

        #expect(router.sharedQuestionList?.shareCode == "list-code")
        #expect(router.sharedQuestion == nil)
    }

    @Test func secondQuestionLinkWaitsWhileOneIsOpen() {
        let router = AppDeepLinkRouter(opensListLinks: true)

        router.handle(questionURL)
        router.handle(otherQuestionURL)

        #expect(router.sharedQuestion?.questionId == "question-1")
    }

    @Test func pendingLinkShowsWhenTheOpenOneCloses() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.handle(questionURL)
        router.handle(listURL)

        router.sharedQuestion = nil

        #expect(router.sharedQuestion == nil)
        #expect(router.sharedQuestionList?.shareCode == "list-code")
    }

    @Test func latestPendingLinkWins() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.handle(questionURL)
        router.handle(listURL)
        router.handle(otherQuestionURL)

        router.sharedQuestion = nil

        #expect(router.sharedQuestion?.questionId == "question-2")
        #expect(router.sharedQuestionList == nil)
    }

    @Test func sameQuestionLinkWhileOpenIsIgnoredAndDoesNotHoldTheRouter() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        let thirdURL = URL(string: "https://\(AppWebHost.current)/q/question-3")!

        router.handle(questionURL)
        router.handle(questionURL)
        router.sharedQuestion = nil

        #expect(router.sharedQuestion == nil)
        #expect(router.sharedQuestionList == nil)

        router.handle(thirdURL)

        #expect(router.sharedQuestion?.questionId == "question-3")
    }

    @Test func sameListLinkWhileOpenIsIgnored() {
        let router = AppDeepLinkRouter(opensListLinks: true)

        router.handle(listURL)
        router.handle(listURL)
        router.sharedQuestionList = nil

        #expect(router.sharedQuestion == nil)
        #expect(router.sharedQuestionList == nil)
    }

    @Test func linkShowsAtOnceWhenNothingIsOpen() {
        let router = AppDeepLinkRouter(opensListLinks: true)

        router.handle(listURL)
        router.sharedQuestionList = nil
        router.handle(questionURL)

        #expect(router.sharedQuestion?.questionId == "question-1")
    }

    // MARK: - Onboarding hold (#279)

    @Test func listLinkDuringOnboardingIsHeldNotPresented() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.onboardingPhase = .running

        router.handle(listURL)

        #expect(router.sharedQuestionList == nil)
        #expect(router.heldQuestionList?.shareCode == "list-code")
    }

    @Test func heldListLinkPresentsWhenOnboardingEnds() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.onboardingPhase = .running
        router.handle(listURL)

        router.onboardingPhase = .idle

        #expect(router.sharedQuestionList?.shareCode == "list-code")
        #expect(router.heldQuestionList == nil)
    }

    @Test func listSheetAlreadyOpenWhenOnboardingStartsIsHeldAndComesBack() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.handle(listURL)

        router.onboardingPhase = .running

        #expect(router.sharedQuestionList == nil)
        #expect(router.heldQuestionList?.shareCode == "list-code")

        router.onboardingPhase = .idle

        #expect(router.sharedQuestionList?.shareCode == "list-code")
    }

    @Test func latestListLinkWinsWhileHeld() throws {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.onboardingPhase = .running

        router.handle(listURL)
        router.handle(try #require(URL(string: "https://\(AppWebHost.current)/l/other-code")))
        router.onboardingPhase = .idle

        #expect(router.sharedQuestionList?.shareCode == "other-code")
    }

    @Test func listLinkAfterOnboardingShowsAtOnce() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.onboardingPhase = .running
        router.onboardingPhase = .idle

        router.handle(listURL)

        #expect(router.sharedQuestionList?.shareCode == "list-code")
        #expect(router.heldQuestionList == nil)
    }

    @Test func questionLinkIsNotHeldDuringOnboarding() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.onboardingPhase = .running

        router.handle(questionURL)

        #expect(router.sharedQuestion?.questionId == "question-1")
    }

    @Test func openListSheetStaysWhileOnboardingStateOnlyLoads() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.handle(listURL)

        router.onboardingPhase = .loading

        #expect(router.sharedQuestionList?.shareCode == "list-code")
        #expect(router.heldQuestionList == nil)

        router.onboardingPhase = .idle

        #expect(router.sharedQuestionList?.shareCode == "list-code")
    }

    @Test func openListSheetIsHeldOnceLoadingTurnsIntoOnboarding() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.handle(listURL)
        router.onboardingPhase = .loading

        router.onboardingPhase = .running

        #expect(router.sharedQuestionList == nil)
        #expect(router.heldQuestionList?.shareCode == "list-code")
    }

    @Test func listLinkWhileLoadingIsHeldThenOpens() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.onboardingPhase = .loading

        router.handle(listURL)

        #expect(router.sharedQuestionList == nil)

        router.onboardingPhase = .idle

        #expect(router.sharedQuestionList?.shareCode == "list-code")
    }

    @Test func listParkedBehindOpenQuestionIsHeldWhenTheQuestionCloses() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.onboardingPhase = .running
        router.handle(questionURL)
        router.handle(listURL)

        router.sharedQuestion = nil

        #expect(router.sharedQuestionList == nil)
        #expect(router.heldQuestionList?.shareCode == "list-code")

        router.onboardingPhase = .idle

        #expect(router.sharedQuestionList?.shareCode == "list-code")
    }

    @Test func onboardingEndingWhileAQuestionIsOpenParksTheListUntilItCloses() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.onboardingPhase = .running
        router.handle(listURL)
        router.handle(questionURL)

        router.onboardingPhase = .idle

        #expect(router.sharedQuestion?.questionId == "question-1")
        #expect(router.sharedQuestionList == nil)

        router.sharedQuestion = nil

        #expect(router.sharedQuestionList?.shareCode == "list-code")
    }

    @Test func newerLinkWinsOverTheHeldList() throws {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.onboardingPhase = .running
        router.handle(listURL)
        router.handle(questionURL)
        router.handle(try #require(URL(string: "https://\(AppWebHost.current)/l/newer-code")))

        router.onboardingPhase = .idle
        router.sharedQuestion = nil

        #expect(router.sharedQuestionList?.shareCode == "newer-code")
    }

    @Test func closingAQuestionDuringOnboardingKeepsTheHold() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.onboardingPhase = .running

        router.handle(questionURL)
        router.sharedQuestion = nil
        router.handle(listURL)

        #expect(router.sharedQuestionList == nil)
        #expect(router.heldQuestionList?.shareCode == "list-code")
    }

    @Test func endingOnboardingWithNothingHeldPresentsNothing() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.onboardingPhase = .running

        router.onboardingPhase = .idle

        #expect(router.sharedQuestionList == nil)
    }

    // MARK: - Consent prompt hand-off (#279)

    @Test func heldListLinkStaysHeldWhileTheConsentPromptSettles() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.onboardingPhase = .running
        router.handle(listURL)

        // Onboarding ended, but the main screen still raises its consent prompt.
        router.onboardingPhase = .settling

        #expect(router.sharedQuestionList == nil)
        #expect(router.heldQuestionList?.shareCode == "list-code")

        router.onboardingPhase = .idle

        #expect(router.sharedQuestionList?.shareCode == "list-code")
        #expect(router.heldQuestionList == nil)
    }

    @Test func listLinkArrivingWhileTheConsentPromptSettlesIsHeldThenOpens() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.onboardingPhase = .settling

        router.handle(listURL)

        #expect(router.sharedQuestionList == nil)
        #expect(router.heldQuestionList?.shareCode == "list-code")

        router.onboardingPhase = .idle

        #expect(router.sharedQuestionList?.shareCode == "list-code")
    }

    @Test func openListSheetStaysWhileTheConsentPromptSettles() {
        // A guest links an account with the list sheet open: not onboarding, so the sheet stays.
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.handle(listURL)
        router.onboardingPhase = .loading

        router.onboardingPhase = .settling

        #expect(router.sharedQuestionList?.shareCode == "list-code")
        #expect(router.heldQuestionList == nil)

        router.onboardingPhase = .idle

        #expect(router.sharedQuestionList?.shareCode == "list-code")
    }

    @Test func questionLinkIsNotHeldWhileTheConsentPromptSettles() {
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.onboardingPhase = .settling

        router.handle(questionURL)

        #expect(router.sharedQuestion?.questionId == "question-1")
    }

    @Test func releasingTheHeldListIsNotConsumedWhileAnotherLinkIsOpen() {
        // The release must not lose the link when something else is on screen at that moment.
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.onboardingPhase = .settling
        router.handle(listURL)
        router.handle(questionURL)

        router.onboardingPhase = .idle

        #expect(router.sharedQuestion?.questionId == "question-1")
        #expect(router.sharedQuestionList == nil)

        router.sharedQuestion = nil

        #expect(router.sharedQuestionList?.shareCode == "list-code")
    }

    @Test func releasedListLinkStaysOnTheRouterUntilTheSheetClearsIt() {
        // Releasing hands the link to the presenter; only the presenter's `clear` (after the sheet
        // really showed) removes it, so a refused presentation can retry.
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.onboardingPhase = .settling
        router.handle(listURL)
        router.onboardingPhase = .idle

        #expect(router.sharedQuestionList?.shareCode == "list-code")

        router.handle(listURL)

        #expect(router.sharedQuestionList?.shareCode == "list-code")
        #expect(router.heldQuestionList == nil)
    }

    // MARK: - Phase from the root's facts

    private typealias Phase = AppDeepLinkRouter.OnboardingPhase

    private func phase(
        loading: Bool = false,
        onboarding: Bool = false,
        needsConsent: Bool,
        promptOnScreen: Bool
    ) -> Phase {
        Phase(
            isLoading: loading,
            shouldShowOnboarding: onboarding,
            needsConsentDecision: needsConsent,
            isConsentPromptOnScreen: promptOnScreen
        )
    }

    @Test func phaseFollowsLoadingThenOnboardingThenConsentThenIdle() {
        #expect(phase(loading: true, needsConsent: true, promptOnScreen: false) == .loading)
        #expect(phase(onboarding: true, needsConsent: true, promptOnScreen: false) == .running)
        #expect(phase(needsConsent: true, promptOnScreen: false) == .settling)
        #expect(phase(needsConsent: false, promptOnScreen: false) == .idle)
    }

    @Test func phaseStaysSettlingWhileAnAnsweredPromptIsStillLeavingTheScreen() {
        // The answer lowers `needsConsentDecision` at once; the prompt is on screen until UIKit
        // has finished dismissing it.
        #expect(phase(needsConsent: false, promptOnScreen: true) == .settling)
    }

    @Test func onboardingAndLoadingOutrankAPromptStillOnScreen() {
        #expect(phase(loading: true, needsConsent: false, promptOnScreen: true) == .loading)
        #expect(phase(onboarding: true, needsConsent: false, promptOnScreen: true) == .running)
    }

    @Test func heldListOpensOnlyAfterTheAnsweredPromptHasLeft() {
        // The view-level sequence of #279 after Skip: the consent prompt shows, the user answers,
        // UIKit dismisses it, and only then may the held invite present.
        let router = AppDeepLinkRouter(opensListLinks: true)
        router.onboardingPhase = phase(onboarding: true, needsConsent: true, promptOnScreen: false)
        router.handle(listURL)

        router.onboardingPhase = phase(needsConsent: true, promptOnScreen: false)
        router.onboardingPhase = phase(needsConsent: true, promptOnScreen: true)

        // Answered: `needsDecision` is false, the prompt is still being dismissed.
        router.onboardingPhase = phase(needsConsent: false, promptOnScreen: true)

        #expect(router.sharedQuestionList == nil)
        #expect(router.heldQuestionList?.shareCode == "list-code")

        // The sheet's `onDismiss` ran.
        router.onboardingPhase = phase(needsConsent: false, promptOnScreen: false)

        #expect(router.sharedQuestionList?.shareCode == "list-code")
        #expect(router.heldQuestionList == nil)
    }

    // MARK: - Staging and production stay apart (docs/adr/0014)

    @Test(arguments: productionHosts)
    func aStagingBuildIgnoresProductionLinks(host: String) throws {
        let router = AppDeepLinkRouter(environment: .staging, opensListLinks: true)

        router.handle(try #require(URL(string: "https://\(host)/q/question-1")))
        router.handle(try #require(URL(string: "https://\(host)/share/lists/list-code")))

        #expect(router.sharedQuestion == nil)
        #expect(router.sharedQuestionList == nil)
    }

    @Test func aStagingBuildOpensStagingLinks() throws {
        let router = AppDeepLinkRouter(environment: .staging, opensListLinks: true)

        router.handle(try #require(URL(string: "https://\(AppWebHost.stagingHost)/share/lists/list-code")))

        #expect(router.sharedQuestionList?.shareCode == "list-code")
    }

    @Test func aProductionBuildIgnoresStagingLinks() throws {
        let router = AppDeepLinkRouter(environment: .production, opensListLinks: true)

        router.handle(try #require(URL(string: "https://\(AppWebHost.stagingHost)/q/question-1")))

        #expect(router.sharedQuestion == nil)
    }

    // MARK: - List sharing is off in the app

    @Test(arguments: ["share/lists/list-code", "l/list-code"])
    func listLinkOpensNothingInTheApp(path: String) throws {
        let router = AppDeepLinkRouter()

        router.handle(try #require(URL(string: "https://\(AppWebHost.current)/\(path)")))

        #expect(router.sharedQuestionList == nil)
    }

    @Test func listLinkDuringOnboardingIsNotKeptForLaterInTheApp() {
        let router = AppDeepLinkRouter()
        router.onboardingPhase = .running

        router.handle(listURL)

        #expect(router.heldQuestionList == nil)
    }

    @Test func listLinkDoesNotHoldBackTheNextQuestionLinkInTheApp() {
        let router = AppDeepLinkRouter()

        router.handle(listURL)
        router.handle(questionURL)

        #expect(router.sharedQuestion?.questionId == "question-1")
    }
}
