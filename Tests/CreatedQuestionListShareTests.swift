import Foundation
import Testing
@testable import TTB

/// A second tap on "Share link" must reuse the link already made (#288) unless it no longer
/// describes what the sender is sharing.
struct CreatedQuestionListShareTests {
    private let created = CreatedQuestionListShare(
        result: QuestionListShareCreationResult(
            shareId: "share-1",
            shareCode: "code",
            shareURL: URL(string: "https://triq.web.app/share/lists/code")!
        ),
        includesOwnerAnswers: true,
        questionIds: ["q1", "q2"]
    )

    @Test func sameOptionsAndQuestionsReuseTheLink() {
        #expect(created.isReusable(includeOwnerAnswers: true, questionIds: ["q1", "q2"], isLinkLive: true))
    }

    @Test func aShareNotYetDeliveredByTheStoreIsKept() {
        #expect(created.isReusable(includeOwnerAnswers: true, questionIds: ["q1", "q2"], isLinkLive: nil))
    }

    @Test func changedAnswerOptionNeedsANewLink() {
        #expect(!created.isReusable(includeOwnerAnswers: false, questionIds: ["q1", "q2"], isLinkLive: true))
    }

    @Test(arguments: [["q1"], ["q1", "q2", "q3"], ["q2", "q1"]])
    func changedQuestionsNeedANewLink(questionIds: [String]) {
        #expect(!created.isReusable(includeOwnerAnswers: true, questionIds: questionIds, isLinkLive: true))
    }

    @Test func aLinkSwitchedOffOrRevokedIsNotReused() {
        #expect(!created.isReusable(includeOwnerAnswers: true, questionIds: ["q1", "q2"], isLinkLive: false))
    }
}
