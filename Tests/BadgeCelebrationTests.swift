import Foundation
import Synchronization
import Testing
@testable import TTB

/// #264: a badge is celebrated once, and earned badges come first in Profile.
@MainActor
struct BadgeCelebrationTests {
    private let seenBadges: SeenBadges
    private let userId = "user-1"

    init() throws {
        seenBadges = SeenBadges(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
    }

    private func makeModel(earned: [String], for userId: String = "user-1") async -> BadgeModel {
        let store = ListingBadgeStore(ids: ["first_answer", "five_answers", "ten_answers", "twentyfive_answers"])
        let model = BadgeModel(store: store, seenBadges: seenBadges)
        await model.applyUserDocument(["unlockedBadges": earned], userId: userId)
        return model
    }

    @Test func earnedBadgesComeFirstAndBothGroupsKeepTheirOrder() async {
        let model = await makeModel(earned: ["twentyfive_answers", "five_answers"])

        #expect(model.badges.map(\.id) == ["five_answers", "twentyfive_answers", "first_answer", "ten_answers"])
    }

    @Test func aNewBadgeIsCelebratedOnce() async {
        let model = await makeModel(earned: ["first_answer"])
        #expect(model.newBadges.map(\.id) == ["first_answer"])

        model.celebrateNew()

        #expect(model.newBadges.isEmpty)
        #expect(await makeModel(earned: ["first_answer"]).newBadges.isEmpty)
    }

    @Test func theNextBadgeIsCelebratedToo() async {
        await makeModel(earned: ["first_answer"]).celebrateNew()

        let model = await makeModel(earned: ["first_answer", "five_answers"])

        #expect(model.newBadges.map(\.id) == ["five_answers"])
    }

    @Test func twoBadgesAtOnceShareOneToastThatNamesBoth() async throws {
        let earned = ["first_answer", "five_answers"]
        let model = await makeModel(earned: earned)
        let toastCenter = ToastCenter()

        toastCenter.celebrateNewBadges(of: model)

        let toast = try #require(toastCenter.currentToast)
        #expect(toast.title == (AppLocalization.prefersEnglish ? "Badge Unlocked!" : "Rozet Kazandın!"))
        let subtitle = try #require(toast.subtitle)
        let newest = try #require(subtitle.range(of: "five_answers"))
        let older = try #require(subtitle.range(of: "first_answer"))
        #expect(newest.lowerBound < older.lowerBound)
        #expect(model.newBadges.isEmpty)
        #expect(await makeModel(earned: earned).newBadges.isEmpty)
    }

    @Test func manyBadgesAtOnceNameTheNewestAndCountTheRest() async throws {
        let model = await makeModel(earned: ["first_answer", "five_answers", "ten_answers", "twentyfive_answers"])
        let toastCenter = ToastCenter()

        toastCenter.celebrateNewBadges(of: model)

        #expect(
            toastCenter.currentToast?.subtitle
                == (AppLocalization.prefersEnglish ? "twentyfive_answers and 3 more" : "twentyfive_answers ve 3 rozet daha")
        )
        #expect(model.newBadges.isEmpty)
    }

    @Test func aBadgeWaitsForTheToastThatIsUp() async throws {
        let model = await makeModel(earned: ["first_answer"])
        let toastCenter = ToastCenter()
        toastCenter.showError("Not saved")

        toastCenter.celebrateNewBadges(of: model)
        #expect(toastCenter.currentToast?.title == "Not saved")
        #expect(model.newBadges.map(\.id) == ["first_answer"])

        toastCenter.dismiss()
        toastCenter.celebrateNewBadges(of: model)
        #expect(toastCenter.currentToast?.accessibilityIdentifier == "badge-unlock-toast")
        #expect(model.newBadges.isEmpty)
    }

    @Test func noNewBadgeRaisesNoToast() async {
        let model = await makeModel(earned: [])
        let toastCenter = ToastCenter()

        toastCenter.celebrateNewBadges(of: model)

        #expect(toastCenter.currentToast == nil)
    }

    @Test func anotherAccountOnTheSameDeviceGetsItsOwnCelebration() async {
        await makeModel(earned: ["first_answer"]).celebrateNew()

        let model = await makeModel(earned: ["first_answer"], for: "user-2")

        #expect(model.newBadges.map(\.id) == ["first_answer"])
    }

    @Test(arguments: [[], ["a_badge_the_server_removed"]])
    func nothingIsCelebratedWithoutABadgeToShow(earned: [String]) async {
        #expect(await makeModel(earned: earned).newBadges.isEmpty)
    }

    @Test func aBadgeEarnedWhileTheCelebrationOpensGetsItsOwn() async {
        let model = await makeModel(earned: ["first_answer"])
        let first = model.newBadges
        await model.applyUserDocument(["unlockedBadges": ["first_answer", "five_answers"]], userId: userId)

        model.celebrationAppeared(for: first)

        #expect(model.newBadges.map(\.id) == ["five_answers"])
    }

    @Test func theNextAccountStartsWithoutTheBadgesOfTheOneBefore() async {
        let model = await makeModel(earned: ["first_answer"])

        model.clearBadges(unlessOf: userId)
        #expect(model.badges.isEmpty == false)

        model.clearBadges(unlessOf: "another-user")
        #expect(model.badges.isEmpty)
        #expect(model.unlockedBadges.isEmpty)
        #expect(model.newBadges.isEmpty)
    }

    /// Account A's document can still be loading when account B opens Profile.
    @Test(.timeLimit(.minutes(1)))
    func anEarlierDocumentThatLoadsLateChangesNothing() async {
        let store = FirstFetchWaitsBadgeStore()
        let model = BadgeModel(store: store, seenBadges: seenBadges)
        let late = Task { await model.applyUserDocument(["unlockedBadges": ["first_answer"]], userId: "user-a") }
        await store.gate.waitUntilStarted()
        await model.applyUserDocument([:], userId: "user-b")

        store.gate.open()
        await late.value

        #expect(model.newBadges.isEmpty)
        #expect(model.unlockedBadges.isEmpty)
        #expect(model.badges.count { !$0.isLocked } == 0)
    }
}

private extension BadgeModel {
    func celebrateNew() {
        celebrationAppeared(for: newBadges)
    }
}

/// Holds the first fetch at `gate`; later ones answer at once.
private final class FirstFetchWaitsBadgeStore: BadgeStoring {
    let gate = TestGate()
    private let fetches = Mutex(0)
    private let list = ListingBadgeStore(ids: ["first_answer"])

    func getBadgeDefinitionDocuments() async throws -> [(id: String, data: [String: Any])] {
        let isFirst = fetches.withLock { count in
            count += 1
            return count == 1
        }
        if isFirst { await gate.pass() }
        return try await list.getBadgeDefinitionDocuments()
    }

    func observeUserDocument(
        userId: String,
        onChange: @escaping (Result<[String: Any]?, Error>) -> Void
    ) -> BadgeUserListening {
        NoListening()
    }
}
