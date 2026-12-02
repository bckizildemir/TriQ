import Foundation
import Testing
@testable import TTB

/// A second sheet for the same list must find the owner's live link instead of making another share
/// (#288). Anything that makes the old link say something else needs a new share. A link that carries
/// the owner's answers is the exception: its answers are a snapshot, so only the sheet that made it
/// keeps it.
@MainActor
struct QuestionListShareReuseTests {
    private let list = QuestionList(
        id: "list-1",
        ownerId: "owner",
        name: "Friends",
        questionIds: ["q1", "q2"],
        visibility: "private",
        createdAt: Date(timeIntervalSince1970: 0),
        updatedAt: Date(timeIntervalSince1970: 0)
    )

    private func share(
        id: String = "share-1",
        sourceListId: String = "list-1",
        questionIds: [String] = ["q1", "q2"],
        includeOwnerAnswers: Bool = false,
        shareCode: String? = "code-1",
        recipientCap: Int = QuestionListShare.defaultRecipientCap,
        acceptedRecipientCount: Int = 0,
        status: QuestionListShareStatus = .active,
        isLinkEnabled: Bool = true
    ) -> QuestionListShare {
        QuestionListShare(
            id: id,
            ownerId: "owner",
            ownerDisplayName: "Owner",
            sourceListId: sourceListId,
            listName: "Friends",
            questionIds: questionIds,
            includeOwnerAnswers: includeOwnerAnswers,
            ownerAnswerSnapshots: [:],
            shareCode: shareCode,
            recipientCap: recipientCap,
            acceptedRecipientCount: acceptedRecipientCount,
            status: status,
            isLinkEnabled: isLinkEnabled,
            createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: 0)
        )
    }

    private func reusable(_ shares: [QuestionListShare], includeOwnerAnswers: Bool = false) -> QuestionListShare? {
        QuestionListShare.reusableShare(in: shares, for: list, includeOwnerAnswers: includeOwnerAnswers)
    }

    @Test func aLiveLinkOfTheSameListAndOptionsIsReused() {
        #expect(reusable([share()])?.id == "share-1")
    }

    @Test func aLinkWithAnswersIsNotReusedAcrossSheets() {
        // The same options on both sides, and still no reuse: the answers in that link are old.
        #expect(reusable([share(includeOwnerAnswers: true)], includeOwnerAnswers: true) == nil)
    }

    @Test func aChangedAnswerOptionMeansANewShare() {
        #expect(reusable([share(includeOwnerAnswers: true)], includeOwnerAnswers: false) == nil)
        #expect(reusable([share(includeOwnerAnswers: false)], includeOwnerAnswers: true) == nil)
    }

    @Test func aShareOfAnotherListIsNotReused() {
        #expect(reusable([share(sourceListId: "list-2")]) == nil)
    }

    @Test(arguments: [["q1"], ["q1", "q2", "q3"], ["q2", "q1"]])
    func aShareOfOtherQuestionsIsNotReused(questionIds: [String]) {
        #expect(reusable([share(questionIds: questionIds)]) == nil)
    }

    @Test func aChangedRecipientLimitMeansANewShare() {
        #expect(reusable([share(recipientCap: QuestionListShare.defaultRecipientCap + 5)]) == nil)
    }

    @Test(arguments: [
        QuestionListShareStatus.revoked, .accepted, .left, .unknown,
    ])
    func aShareThatIsNotActiveIsNotReused(status: QuestionListShareStatus) {
        #expect(reusable([share(status: status)]) == nil)
    }

    @Test func aLinkSwitchedOffIsNotReused() {
        #expect(reusable([share(isLinkEnabled: false)]) == nil)
    }

    @Test func aFullShareIsNotReused() {
        #expect(reusable([share(acceptedRecipientCount: QuestionListShare.defaultRecipientCap)]) == nil)
    }

    @Test(arguments: [nil, ""] as [String?])
    func aShareWithoutACodeIsNotReused(shareCode: String?) {
        #expect(reusable([share(shareCode: shareCode)]) == nil)
    }

    @Test func theFirstMatchWinsAndASkippedShareDoesNotBlockLaterOnes() {
        let shares = [
            share(id: "off", isLinkEnabled: false),
            share(id: "live", shareCode: "code-live"),
        ]
        #expect(reusable(shares)?.id == "live")
    }

    @Test func theReusedShareAnswersLikeACreation() throws {
        let reused = try #require(reusable([share()])?.creationResult)
        #expect(reused.shareId == "share-1")
        #expect(reused.shareCode == "code-1")
        #expect(reused.shareURL.absoluteString == "https://triq.web.app/share/lists/code-1")
    }

    // MARK: Store, shares the listener delivered

    @Test func aSecondSheetReusesTheOwnersLoadedShare() async {
        let store = SharedQuestionListStore(localOwnedShares: [share()])

        let reused = await store.reusableOwnedShare(for: list, includeOwnerAnswers: false)

        #expect(reused?.shareId == "share-1")
        #expect(store.ownedShares.count == 1)
    }

    @Test func answersOnMeansNoReuseAcrossSheets() async {
        let store = SharedQuestionListStore(localOwnedShares: [share(includeOwnerAnswers: true)])

        let reused = await store.reusableOwnedShare(for: list, includeOwnerAnswers: true)

        #expect(reused == nil)
    }

    @Test func changedOptionsInTheStoreMeanNoReuse() async {
        let store = SharedQuestionListStore(localOwnedShares: [share(includeOwnerAnswers: false)])

        let reused = await store.reusableOwnedShare(for: list, includeOwnerAnswers: true)

        #expect(reused == nil)
    }

    @Test func sharesThatNeverLoadFallBackToCreating() async {
        let store = liveStoreWithoutListener()

        let reused = await store.reusableOwnedShare(
            for: list,
            includeOwnerAnswers: false,
            waitingUpTo: .milliseconds(100)
        )

        #expect(!store.hasLoadedOwnedShares)
        #expect(reused == nil)
    }

    // MARK: Store, a share made a moment ago

    /// A live store (it would register a listener) that never gets a listener answer, as in the
    /// moment between a create and the listener's next snapshot.
    private func liveStoreWithoutListener() -> SharedQuestionListStore {
        SharedQuestionListStore(
            service: InMemoryQuestionListShareService(),
            userId: "",
            observesAuth: false,
            startsListeners: true
        )
    }

    @Test func aSheetOpenedBeforeTheListenerAnswersReusesTheShareJustCreated() async throws {
        let store = liveStoreWithoutListener()
        let created = try await store.createShare(for: list, includeOwnerAnswers: false)

        let reused = await store.reusableOwnedShare(
            for: list,
            includeOwnerAnswers: false,
            waitingUpTo: .milliseconds(50)
        )

        #expect(reused == created)
        // Remembered, not published: the hub shows only what the listener delivers.
        #expect(store.ownedShares.isEmpty)
    }

    @Test func aShareWithAnswersJustCreatedIsNotReusedByAnotherSheet() async throws {
        let store = liveStoreWithoutListener()
        _ = try await store.createShare(for: list, includeOwnerAnswers: true)

        let reused = await store.reusableOwnedShare(
            for: list,
            includeOwnerAnswers: true,
            waitingUpTo: .milliseconds(50)
        )

        #expect(reused == nil)
    }

    @Test func aShareJustCreatedWithOtherOptionsIsNotReused() async throws {
        let store = liveStoreWithoutListener()
        _ = try await store.createShare(for: list, includeOwnerAnswers: false)
        let otherList = QuestionList(
            id: "list-1",
            ownerId: "owner",
            name: "Friends",
            questionIds: ["q1"],
            visibility: "private",
            createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: 0)
        )

        let reused = await store.reusableOwnedShare(
            for: otherList,
            includeOwnerAnswers: false,
            waitingUpTo: .milliseconds(50)
        )

        #expect(reused == nil)
    }

    @Test func onceTheListenerDeliversTheRealShareItsStateDecides() async throws {
        let store = liveStoreWithoutListener()
        let created = try await store.createShare(for: list, includeOwnerAnswers: false)
        // The owner revoked it, and the listener delivered that.
        store.applyOwnedSharesSnapshotForTesting([share(id: created.shareId, status: .revoked)])

        let reused = await store.reusableOwnedShare(for: list, includeOwnerAnswers: false)

        #expect(reused == nil)
    }
}
