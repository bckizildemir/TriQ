import Foundation

/// The quick answers a question card offers.
struct QuickAnswerSuggestions: Equatable {
    let answers: [String]
    /// True when at least one of the shown answers came from the AI.
    let includesAI: Bool

    static let limit = 5

    /// Fills up the suggestions on the device with the AI's. The request holds no answer: the ones on
    /// screen can be other people's words, also in the reader's own slots after a tap on one. Repeats
    /// are dropped here instead.
    static func addingAI(
        to localCandidates: [String],
        ownAnswers: [String],
        question: Question,
        languageName: String?,
        service: any AIServiceProtocol
    ) async throws -> QuickAnswerSuggestions {
        let aiCandidates = try await service.suggestQuickAnswers(
            for: question.text,
            category: question.category,
            excluding: [],
            languageName: languageName,
            limit: limit
        )
        let answers = QuickAnswerSuggestionResolver.merge(
            localCandidates: localCandidates,
            aiCandidates: aiCandidates,
            excluding: ownAnswers,
            limit: limit
        )
        return QuickAnswerSuggestions(answers: answers, includesAI: answers.count > localCandidates.count)
    }
}
