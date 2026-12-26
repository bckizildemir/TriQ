import SwiftUI

/// Asks why a question or an answer is reported, and sends the report.
struct ContentReportSheet: View {
    let request: ReportRequest

    @Environment(\.dismiss) private var dismiss
    @Environment(\.toastCenter) private var toastCenter
    @Environment(ContentSafetyStore.self) private var contentSafety: ContentSafetyStore?
    @State private var reason: ContentReportReason?
    @State private var isSending = false
    @State private var isShowingError = false
    @State private var errorMessage = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(request.shownText)
                }

                Section {
                    Picker(selection: $reason) {
                        ForEach(ContentReportReason.allCases) { reason in
                            Text(reason.title).tag(Optional(reason))
                        }
                    } label: {
                        Text(.reportPrompt)
                    }
                    .pickerStyle(.inline)
                } footer: {
                    Text(isAnswer ? .reportAnswerFooter : .reportQuestionFooter)
                }
            }
            .disabled(isSending)
            .navigationTitle(Text(isAnswer ? .reportAnswerTitle : .reportQuestionTitle))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "common.cancel"), action: dismiss.callAsFunction)
                        .disabled(isSending)
                }

                ToolbarItem(placement: .confirmationAction) {
                    if isSending {
                        ProgressView()
                            .accessibilityLabel(String(localized: "common.loading"))
                    } else {
                        Button(action: send) {
                            Text(.reportSend)
                        }
                        .disabled(reason == nil)
                        .accessibilityIdentifier("content-report-send-button")
                    }
                }
            }
        }
        .interactiveDismissDisabled(isSending)
        .alert(String(localized: "common.error.title"), isPresented: $isShowingError) {
        } message: {
            Text(errorMessage)
        }
    }

    private var isAnswer: Bool {
        if case .answer = request.content { true } else { false }
    }

    private func send() {
        guard let reason, let contentSafety, !isSending else { return }
        isSending = true
        Task {
            defer { isSending = false }
            do {
                try await contentSafety.report(request.content, reason: reason)
                dismiss()
                toastCenter.showSuccess(
                    title: String(localized: .reportSent),
                    accessibilityIdentifier: "content-report-sent-toast"
                )
            } catch {
                errorMessage = (error as? ContentSafetyError ?? .failed).message
                isShowingError = true
            }
        }
    }
}

#Preview {
    ContentReportSheet(
        request: ReportRequest(content: .answer(questionID: "q", text: "Pizza"), shownText: "Pizza")
    )
}
