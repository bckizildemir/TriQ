struct SharedQuestionListRowSummary {
    enum Direction {
        case sent
        case received
    }

    enum AnswerMode {
        case answersIncluded
        case questionsOnly
    }

    let questionCount: Int
    let senderHandle: String?
    let answerMode: AnswerMode

    init(share: QuestionListShare, direction: Direction) {
        answerMode = share.includeOwnerAnswers ? .answersIncluded : .questionsOnly
        questionCount = share.questionIds.count
        senderHandle = direction == .received ? UserHandleFormatter.handle(share.ownerDisplayName) : nil
    }
}
