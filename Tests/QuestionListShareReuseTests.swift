import Foundation
import Testing
@testable import TTB

/// A second sheet for the same list must find the owner's live link instead of making another share
/// (#288). Anything that makes the old link say something else needs a new share.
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
        includeOwnerAnswers: Bool = true,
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

    @Test func aLiveLinkOfTheSameListAndOptionsIsReused() {
        let reused = QuestionListShare.reusableShare(
            in: [share()],
            for: list,
            includeOwnerAnswers: true
        )
        #expect(reused?.id == "share-1")
    }

    @Test func aChangedAnswerOptionMeansANewShare() {
        #expect(QuestionListShare.reusableShare(in: [share()], for: list, includeOwnerAnswers: false) == nil)
    }

    @Test func aShareOfAnotherListIsNotReused() {
        #expect(
            QuestionListShare.reusableShare(
                in: [share(sourceListId: "list-2")],
                for: list,
                includeOwnerAnswers: true
            ) == nil
        )
    }

    @Test(arguments: [["q1"], ["q1", "q2", "q3"], ["q2", "q1"]])
    func aShareOfOtherQuestionsIsNotReused(questionIds: [String]) {
        #expect(
            QuestionListShare.reusableShare(
                in: [share(questionIds: questionIds)],
                for: list,
                includeOwnerAnswers: true
            ) == nil
        )
    }

    @Test func aChangedRecipientLimitMeansANewShare() {
        #expect(
            QuestionListShare.reusableShare(
                in: [share(recipientCap: QuestionListShare.defaultRecipientCap + 5)],
                for: list,
                includeOwnerAnswers: true
            ) == nil
        )
    }

    @Test(arguments: [
        QuestionListShareStatus.revoked, .accepted, .left, .unknown,
    ])
    func aShareThatIsNotActiveIsNotReused(status: QuestionListShareStatus) {
        #expect(
            QuestionListShare.reusableShare(
                in: [share(status: status)],
                for: list,
                includeOwnerAnswers: true
            ) == nil
        )
    }

    @Test func aLinkSwitchedOffIsNotReused() {
        #expect(
            QuestionListShare.reusableShare(
                in: [share(isLinkEnabled: false)],
                for: list,
                includeOwnerAnswers: true
            ) == nil
        )
    }

    @Test func aFullShareIsNotReused() {
        #expect(
            QuestionListShare.reusableShare(
                in: [share(acceptedRecipientCount: QuestionListShare.defaultRecipientCap)],
                for: list,
                includeOwnerAnswers: true
            ) == nil
        )
    }

    @Test(arguments: [nil, ""] as [String?])
    func aShareWithoutACodeIsNotReused(shareCode: String?) {
        #expect(
            QuestionListShare.reusableShare(
                in: [share(shareCode: shareCode)],
                for: list,
                includeOwnerAnswers: true
            ) == nil
        )
    }

    @Test func theFirstMatchWinsAndASkippedShareDoesNotBlockLaterOnes() {
        let shares = [
            share(id: "off", isLinkEnabled: false),
            share(id: "live", shareCode: "code-live"),
        ]
        let reused = QuestionListShare.reusableShare(in: shares, for: list, includeOwnerAnswers: true)
        #expect(reused?.id == "live")
    }

    @Test func theReusedShareAnswersLikeACreation() throws {
        let reused = try #require(
            QuestionListShare.reusableShare(in: [share()], for: list, includeOwnerAnswers: true)?.creationResult
        )
        #expect(reused.shareId == "share-1")
        #expect(reused.shareCode == "code-1")
        #expect(reused.shareURL.absoluteString == "https://triq.web.app/share/lists/code-1")
    }

    // MARK: Store

    @Test func aSecondSheetReusesTheOwnersLoadedShare() async {
        let store = SharedQuestionListStore(localOwnedShares: [share()])

        let reused = await store.reusableOwnedShare(for: list, includeOwnerAnswers: true)

        #expect(reused?.shareId == "share-1")
        #expect(store.ownedShares.count == 1)
    }

    @Test func changedOptionsInTheStoreMeanNoReuse() async {
        let store = SharedQuestionListStore(localOwnedShares: [share()])

        let reused = await store.reusableOwnedShare(for: list, includeOwnerAnswers: false)

        #expect(reused == nil)
    }

    @Test func sharesThatNeverLoadFallBackToCreating() async {
        // No user, so no listener ever delivers: the store cannot tell, and the caller creates.
        let store = SharedQuestionListStore(
            service: InMemoryQuestionListShareService(),
            userId: "",
            observesAuth: false
        )

        let reused = await store.reusableOwnedShare(
            for: list,
            includeOwnerAnswers: true,
            waitingUpTo: .milliseconds(100)
        )

        #expect(!store.hasLoadedOwnedShares)
        #expect(reused == nil)
    }
}
