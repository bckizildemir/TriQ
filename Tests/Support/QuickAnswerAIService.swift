@testable import TTB

/// Answers quick suggestions with a fixed list and records what each request asked to leave out.
actor QuickAnswerAIService: AIServiceProtocol {
    private let answers: [String]
    private(set) var excluded: [[String]] = []

    init(answers: [String]) {
        self.answers = answers
    }

    func suggestQuickAnswers(
        for question: String,
        category: String,
        excluding: [String],
        languageName: String?,
        limit: Int
    ) async throws -> [String] {
        excluded.append(excluding)
        return Array(answers.prefix(limit))
    }

    func askQuestion(_ question: String, category: AICategory) async throws -> [String] { [] }
    func suggestAnswers(for question: String) async throws -> [String] { [] }
    func generateQuestionPrompt(from idea: String, category: String) async throws -> String { idea }
    func generateQuestionVariations(from topic: String, count: Int) async throws -> [String] { [] }
    func generateTrioQuestionSuggestions(
        from topic: String,
        count: Int,
        excluding: [String],
        availableCategoryIDs: [String]
    ) async throws -> TrioQuestionSuggestionResult {
        throw AIServiceError.emptyResponse
    }
}
