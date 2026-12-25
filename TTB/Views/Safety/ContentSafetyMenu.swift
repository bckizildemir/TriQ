import SwiftUI

/// The "more" menu of a question. It shows nothing when there is nothing of another person to report.
struct ContentSafetyMenu: View {
    let question: Question
    /// The answers of other people the screen shows next to this question.
    var shownAnswers: [String] = []

    @EnvironmentObject private var authModel: AuthModel
    @State private var reportRequest: ReportRequest?

    private var options: ContentSafetyOptions {
        ContentSafetyOptions(
            question: question,
            shownAnswers: shownAnswers,
            currentUserID: authModel.currentUserId
        )
    }

    var body: some View {
        let options = options

        if !options.isEmpty {
            Menu {
                if !options.reportableAnswers.isEmpty {
                    Menu {
                        ForEach(options.reportableAnswers, id: \.self) { answer in
                            Button(answer) {
                                reportAnswer(answer)
                            }
                        }
                    } label: {
                        Label(String(localized: .reportAnswerTitle), systemImage: "text.bubble")
                    }
                }

                if options.canReportQuestion {
                    Button(String(localized: .reportQuestionTitle), systemImage: "flag", action: reportQuestion)
                }
            } label: {
                Label(String(localized: .safetyMenuTitle), systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.gray)
                    // A 44 pt target inside the 30 pt high action capsule.
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
                    .padding(.vertical, -7)
            }
            .accessibilityIdentifier("question-safety-menu-\(question.id)")
            .sheet(item: $reportRequest, content: ContentReportSheet.init)
        }
    }

    private func reportAnswer(_ answer: String) {
        reportRequest = ReportRequest(content: .answer(questionID: question.id, text: answer), shownText: answer)
    }

    private func reportQuestion() {
        reportRequest = ReportRequest(content: .question(id: question.id), shownText: question.text)
    }
}
