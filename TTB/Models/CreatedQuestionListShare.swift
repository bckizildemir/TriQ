import Foundation

/// The share a sender's sheet already made. Every call to `createQuestionListShare` makes a NEW live
/// link (#288), so a second tap, or a retry after the system share sheet failed to show, must reuse
/// this one while it still describes what the sender is sharing.
struct CreatedQuestionListShare: Equatable {
    let result: QuestionListShareCreationResult
    let includesOwnerAnswers: Bool
    let questionIds: [String]

    /// The link is still the right one when the options and the list's questions are unchanged (the
    /// share is a snapshot of both) and the link has not been switched off or revoked meanwhile.
    /// `isLinkLive` is nil while the store has not delivered the share yet: the link is kept then.
    func isReusable(includeOwnerAnswers: Bool, questionIds: [String], isLinkLive: Bool?) -> Bool {
        includesOwnerAnswers == includeOwnerAnswers
            && self.questionIds == questionIds
            && isLinkLive != false
    }
}
