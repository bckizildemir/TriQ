import Testing
@testable import TTB

/// What the "more" menu of a question offers to report.
struct ContentSafetyOptionsTests {
    @Test func anotherPersonsQuestionCanBeReported() {
        #expect(options(for: question(createdBy: "author")).canReportQuestion)
    }

    @Test func theUsersOwnQuestionCannotBeReported() {
        #expect(options(for: question(createdBy: "reader")).canReportQuestion == false)
    }

    @Test func aQuestionOfTheAppCannotBeReported() {
        let seeded = question(source: .seeded, createdBy: "admin")

        #expect(options(for: seeded).canReportQuestion == false)
        #expect(options(for: seeded).isEmpty)
    }

    /// The server finds an answer by its stored text, and the screen shows it trimmed.
    @Test func aShownAnswerIsReportedWithItsStoredText() {
        let stored = question(source: .seeded, answerStats: ["0": [" Pizza ": 3, "Soup": 1]])

        #expect(options(for: stored, shownAnswers: ["Pizza"]).reportableAnswers == [" Pizza "])
    }

    @Test func aSuggestionNobodyWroteCannotBeReported() {
        let stored = question(source: .seeded, answerStats: ["0": ["Soup": 1]])

        #expect(options(for: stored, shownAnswers: ["From the AI"]).isEmpty)
    }

    @Test func anAnswerShownTwiceIsOfferedOnce() {
        let stored = question(source: .seeded, answerStats: ["0": ["Soup": 1], "2": ["Soup": 4]])

        #expect(options(for: stored, shownAnswers: ["Soup", "Soup"]).reportableAnswers == ["Soup"])
    }

    @Test func theAuthorOfAnotherPersonsQuestionCanBeBlocked() {
        #expect(options(for: question(createdBy: "author")).canBlockAuthor)
    }

    @Test(arguments: ["reader", nil])
    func nobodyIsBlockedForAnOwnOrAuthorlessQuestion(createdBy: String?) {
        #expect(options(for: question(createdBy: createdBy)).canBlockAuthor == false)
    }

    @Test func theAdminBehindAQuestionOfTheAppCannotBeBlocked() {
        #expect(options(for: question(source: .seeded, createdBy: "admin")).canBlockAuthor == false)
    }

    @Test func nothingIsOfferedWithoutASignedInUser() {
        let full = question(createdBy: "author", answerStats: ["0": ["Soup": 1]])

        #expect(ContentSafetyOptions(question: full, shownAnswers: ["Soup"], currentUserID: nil).isEmpty)
    }

    private func options(for question: Question, shownAnswers: [String] = []) -> ContentSafetyOptions {
        ContentSafetyOptions(question: question, shownAnswers: shownAnswers, currentUserID: "reader")
    }

    private func question(
        source: QuestionSource = .userCreated,
        createdBy: String? = nil,
        answerStats: [String: [String: Int]] = [:]
    ) -> Question {
        Question(
            id: "q", text: "Which three?", category: "Daily",
            source: source, createdBy: createdBy, answerStats: answerStats
        )
    }
}
