import Foundation
import Testing
@testable import TTB

struct SharedQuestionListRowSummaryTests {
    @Test(arguments: [SharedQuestionListRowSummary.Direction.sent, .received])
    func sameNameAndCountStillDistinguishAnswerModes(direction: SharedQuestionListRowSummary.Direction) {
        let withAnswers = SharedQuestionListRowSummary(share: share(includesAnswers: true), direction: direction)
        let questionsOnly = SharedQuestionListRowSummary(share: share(includesAnswers: false), direction: direction)

        #expect(withAnswers.answerMode == .answersIncluded)
        #expect(questionsOnly.answerMode == .questionsOnly)
        #expect(withAnswers.questionCount == 2)
        #expect(questionsOnly.questionCount == 2)
    }

    @Test
    func sentOmitsSenderAndReceivedKeepsFormattedHandle() {
        let sameShare = share(includesAnswers: true)
        #expect(SharedQuestionListRowSummary(share: sameShare, direction: .sent).senderHandle == nil)
        #expect(SharedQuestionListRowSummary(share: sameShare, direction: .received).senderHandle == "@ada")
    }

    private func share(includesAnswers: Bool) -> QuestionListShare {
        QuestionListShare(
            id: includesAnswers ? "with-answers" : "questions-only",
            ownerId: "owner",
            ownerDisplayName: "  ada  ",
            sourceListId: "list",
            listName: "Same list",
            questionIds: ["q1", "q2"],
            includeOwnerAnswers: includesAnswers,
            ownerAnswerSnapshots: [:],
            shareCode: nil,
            recipientCap: 25,
            acceptedRecipientCount: 0,
            status: .active,
            isLinkEnabled: true,
            createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: 0)
        )
    }
}
