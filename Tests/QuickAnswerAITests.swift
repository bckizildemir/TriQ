import Foundation
import Testing
@testable import TTB

/// What a reader's permission covers. The writer of a community question gave none, and neither did
/// the people whose answers the card shows.
struct QuickAnswerAITests {
    @Test(arguments: [
        (QuestionSource.seeded, "admin", true),
        (.seeded, nil, true),
        (.userCreated, "reader", true),
        (.userCreated, "someone-else", false),
        (.userCreated, nil, false)
    ] as [(QuestionSource, String?, Bool)])
    func onlyTheAppsAndTheReadersOwnQuestionsMayGoToTheAI(
        source: QuestionSource,
        author: String?,
        expected: Bool
    ) {
        let question = Question(id: "q", text: "Lunch?", category: "Food", source: source, createdBy: author)

        #expect(question.mayGoToAI(readerID: "reader") == expected)
    }

    @Test func nobodyKnownMayNotSendAQuestionWithoutAnAuthor() {
        let question = Question(id: "q", text: "Lunch?", category: "Food", source: .userCreated, createdBy: nil)

        #expect(question.mayGoToAI(readerID: nil) == false)
    }

    /// A tapped suggestion sits in the reader's own slot, so the filled slots stay home as well.
    @Test func noAnswerLeavesTheDevice() async throws {
        let service = QuickAnswerAIService(answers: ["Pasta"])

        _ = try await suggestions(local: ["Soup"], own: ["Bread"], from: service)

        #expect(await service.excluded == [[]])
    }

    @Test func theDeviceDropsWhatIsAlreadyOnScreen() async throws {
        let service = QuickAnswerAIService(answers: ["soup", "BREAD", "Pasta", "Rice"])

        let result = try await suggestions(local: ["Soup"], own: ["Bread"], from: service)

        #expect(result == QuickAnswerSuggestions(answers: ["Soup", "Pasta", "Rice"], includesAI: true))
    }

    @Test func repeatedAnswersDoNotCountAsAIOnScreen() async throws {
        let service = QuickAnswerAIService(answers: ["soup"])

        let result = try await suggestions(local: ["Soup"], own: [], from: service)

        #expect(result == QuickAnswerSuggestions(answers: ["Soup"], includesAI: false))
    }

    private func suggestions(
        local: [String],
        own: [String],
        from service: QuickAnswerAIService
    ) async throws -> QuickAnswerSuggestions {
        try await QuickAnswerSuggestions.addingAI(
            to: local,
            ownAnswers: own,
            question: Question(id: "q", text: "Lunch?", category: "Food"),
            languageName: nil,
            service: service
        )
    }
}
