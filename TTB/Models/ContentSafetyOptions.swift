import Foundation

/// What a user may report about one question on screen. Empty means the "more" menu stays hidden.
struct ContentSafetyOptions: Equatable {
    let canReportQuestion: Bool
    /// The stored texts, because the server finds a reported answer by its exact text.
    let reportableAnswers: [String]

    /// - Parameter shownAnswers: The answers on screen, trimmed or not. One that nobody wrote, such as
    ///   an AI suggestion, is not offered.
    init(question: Question, shownAnswers: [String], currentUserID: String?) {
        guard let currentUserID else {
            canReportQuestion = false
            reportableAnswers = []
            return
        }

        canReportQuestion = question.isUserCreated && question.createdBy != currentUserID

        let storedAnswers = Set(question.answerStats.values.flatMap(\.keys)).sorted()
        var found: [String] = []
        for shown in shownAnswers {
            let match = storedAnswers.first { $0 == shown }
                ?? storedAnswers.first { Self.trimmed($0) == Self.trimmed(shown) }
            if let match, !found.contains(match) {
                found.append(match)
            }
        }
        reportableAnswers = found
    }

    var isEmpty: Bool {
        !canReportQuestion && reportableAnswers.isEmpty
    }

    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
