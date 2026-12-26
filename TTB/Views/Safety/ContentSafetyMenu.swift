import SwiftUI

/// The "more" menu of a question. It shows nothing when there is nothing of another
/// person to report or block.
struct ContentSafetyMenu: View {
    let question: Question
    /// The answers of other people the screen shows next to this question.
    var shownAnswers: [String] = []
    /// The screen holds an answer that a block would hide. The alert then says to save it first.
    var hasUnsavedAnswer = false
    /// Runs when the reader chooses to block without saving, before the block starts.
    var onGiveUpAnswer: () -> Void = {}
    /// Runs after a block the server took, with true when the reader gave up the unsaved answer. The
    /// lists hide the question on their own.
    var onBlocked: (_ dropsAnswer: Bool) -> Void = { _ in }

    @EnvironmentObject private var authModel: AuthModel
    @EnvironmentObject private var favoriteStore: FavoriteStore
    @Environment(ContentSafetyStore.self) private var contentSafety: ContentSafetyStore?
    @EnvironmentObject private var questionModel: QuestionModel
    @Environment(\.answerDraftStore) private var answerDraftStore
    @Environment(\.toastCenter) private var toastCenter
    @State private var reportRequest: ReportRequest?
    @State private var isConfirmingBlock = false
    /// Decided at the tap on "Block": the answer on screen, or any other on this author's questions.
    @State private var asksAboutAnswer = false

    private var options: ContentSafetyOptions {
        ContentSafetyOptions(
            question: question,
            shownAnswers: shownAnswers,
            currentUserID: authModel.currentUserId
        )
    }

    private var authorHandle: String? {
        question.creatorAttributionUsername.map(UserHandleFormatter.handle)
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

                if options.canBlockAuthor {
                    Button(role: .destructive, action: confirmBlock) {
                        Label {
                            Text(authorHandle.map { .blockMenuNamed($0) } ?? .blockMenuUnnamed)
                        } icon: {
                            Image(systemName: "hand.raised")
                        }
                    }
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
            .alert(
                Text(authorHandle.map { .blockAlertTitleNamed($0) } ?? .blockAlertTitleUnnamed),
                isPresented: $isConfirmingBlock
            ) {
                if asksAboutAnswer {
                    Button(role: .destructive, action: dropAndBlock) {
                        Text(.blockAlertDropAndConfirm)
                    }
                } else {
                    Button(role: .destructive, action: blockOnly) {
                        Text(.blockAlertConfirm)
                    }
                }
                Button(String(localized: "common.cancel"), role: .cancel) {}
            } message: {
                Text(asksAboutAnswer ? .blockAlertMessageUnsaved : .blockAlertMessage)
            }
        }
    }

    private func reportAnswer(_ answer: String) {
        reportRequest = ReportRequest(content: .answer(questionID: question.id, text: answer), shownText: answer)
    }

    private func reportQuestion() {
        reportRequest = ReportRequest(content: .question(id: question.id), shownText: question.text)
    }

    private func confirmBlock() {
        let authorQuestionIDs = questionModel.questions
            .filter { $0.createdBy == question.createdBy }
            .map(\.id)
        asksAboutAnswer = hasUnsavedAnswer
            || answerDraftStore.hasUnsafeAnswer(for: authorQuestionIDs + [question.id], in: questionModel)
        isConfirmingBlock = true
    }

    private func blockOnly() {
        block { onBlocked(false) }
    }

    private func dropAndBlock() {
        onGiveUpAnswer()
        block { onBlocked(true) }
    }

    private func block(onSuccess: @escaping () -> Void) {
        guard let contentSafety, let blockerID = authModel.currentUserId, let authorID = question.createdBy else {
            return
        }
        let author = BlockedPerson(
            id: authorID, displayName: question.creatorAttributionUsername, blockedAt: .now
        )
        Task {
            do {
                try await contentSafety.block(.questionAuthor(questionID: question.id), author: author)
                // The toast and the screen belong to whoever blocked.
                guard authModel.currentUserId == blockerID else { return }
                toastCenter.showSuccess(
                    title: String(localized: .blockDone),
                    accessibilityIdentifier: "person-blocked-toast"
                )
                onSuccess()
                await favoriteStore.removeFavorites(writtenBy: authorID, for: blockerID)
            } catch {
                toastCenter.showError((error as? ContentSafetyError ?? .failed).message)
            }
        }
    }
}
