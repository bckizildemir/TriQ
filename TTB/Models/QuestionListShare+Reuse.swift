import Foundation

extension QuestionListShare {
    /// The sender's own live link that already says what a new tap on "Share link" would create (#288).
    /// `createQuestionListShare` makes a new share on every call, so a second sheet for the same list
    /// must find the first sheet's link here instead of making another.
    ///
    /// A link is reused only when it is the same list, with the same questions (the share is a
    /// snapshot), the same answer option and the same recipient limit, and it can still take a new
    /// recipient: it is active, its link is on, it has a code and it is not full. Otherwise the caller
    /// creates a new share. `shares` is searched in order, so the newest first when the store's order
    /// is kept.
    ///
    /// A share that includes the owner's answers is never reused from another sheet: it holds the
    /// answers as they were when it was made, and the sheet promises the current ones. Only the sheet
    /// that made such a link keeps it (`CreatedQuestionListShare`).
    static func reusableShare(
        in shares: [QuestionListShare],
        for list: QuestionList,
        includeOwnerAnswers: Bool
    ) -> QuestionListShare? {
        guard !includeOwnerAnswers else { return nil }
        return shares.first { share in
            share.sourceListId == list.id
                && share.questionIds == list.questionIds
                && share.includeOwnerAnswers == includeOwnerAnswers
                && share.recipientCap == defaultRecipientCap
                && share.acceptsNewRecipients
                && share.shareURL != nil
        }
    }

    /// The share as the creation call would have answered, so the sheet treats both the same way.
    var creationResult: QuestionListShareCreationResult? {
        guard let shareCode, let shareURL else { return nil }
        return QuestionListShareCreationResult(shareId: id, shareCode: shareCode, shareURL: shareURL)
    }
}
