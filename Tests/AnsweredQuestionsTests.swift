import Foundation
import Testing
@testable import TTB

struct AnsweredQuestionsTests {
    private static let photo = "https://example.com/photo.jpg"

    @Test(arguments: [
        ["kahve", "", ""],
        ["", "", "yürüyüş"],
        ["kahve", "çay", ""],
        ["kahve", "çay", "yürüyüş"]
    ])
    func aQuestionWithAtLeastOneAnswerIsListed(texts: [String]) {
        let answers = ["q1": answer("q1", texts: texts)]

        #expect(answers.answeredQuestions(among: [question("q1"), question("q2")]).map(\.id) == ["q1"])
    }

    @Test func aPictureAloneIsAnAnswer() {
        let answers = ["q1": answer("q1", texts: ["", "", ""], images: [nil, Self.photo, nil])]

        #expect(answers.answeredQuestions(among: [question("q1")]).map(\.id) == ["q1"])
    }

    @Test func anEmptiedAnswerIsNotListed() {
        let answers = ["q1": answer("q1", texts: ["", "", ""]), "q2": answer("q2", texts: ["  ", "\n", ""], images: [" ", nil, nil])]

        #expect(answers.answeredQuestions(among: [question("q1"), question("q2")]).isEmpty)
    }

    @Test func theNewestAnswerComesFirst() {
        let answers = [
            "old": answer("old", texts: ["a", "b", "c"], at: 100),
            "new": answer("new", texts: ["a", "", ""], at: 200)
        ]

        #expect(answers.answeredQuestions(among: [question("old"), question("new")]).map(\.id) == ["new", "old"])
    }

    private func question(_ id: String) -> Question {
        Question(id: id, text: "Three good things today?", category: "Daily")
    }

    private func answer(
        _ id: String, texts: [String], images: [String?] = [nil, nil, nil], at seconds: TimeInterval = 0
    ) -> UserAnswer {
        UserAnswer(
            questionId: id, userId: "u1", answers: texts,
            answeredAt: Date(timeIntervalSince1970: seconds), imageURLs: images
        )
    }
}
