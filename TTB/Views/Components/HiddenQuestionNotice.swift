import SwiftUI

/// Takes the place of an open question whose author the reader may not see: blocked, or not known
/// yet because the block list is still on its way.
struct HiddenQuestionNotice: View {
    /// The reader's answer is still in the editor behind this notice.
    let hasUnsavedAnswer: Bool
    /// False while a save from here holds the notice over a question that shows again.
    var isQuestionHidden = true
    var isSaving = false
    /// Set after a save from here failed.
    var onRetrySave: (() -> Void)?
    /// Set after a failed save once the question shows again.
    var onBackToEditor: (() -> Void)?

    @Environment(ContentSafetyStore.self) private var contentSafety: ContentSafetyStore?

    var body: some View {
        VStack(spacing: 16) {
            if !isQuestionHidden {
                EmptyView()
            } else if contentSafety?.needsRetry == true {
                BlockListRetryNotice()
            } else if contentSafety?.isBlockListPending == true {
                ProgressView(String(localized: "common.loading"))
            } else {
                // A question of a blocked person looks like one that is gone.
                ContentUnavailableView(
                    String(localized: "sharedQuestion.notFound.title"),
                    systemImage: "questionmark.circle",
                    description: Text(String(localized: "sharedQuestion.notFound.description"))
                )
                .fixedSize(horizontal: false, vertical: true)
            }

            if hasUnsavedAnswer {
                Text(.questionHiddenUnsavedAnswer)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }

            if isSaving {
                ProgressView()
                    .accessibilityLabel(String(localized: "common.loading"))
            } else if hasUnsavedAnswer, let onRetrySave {
                Button(String(localized: "common.retry"), action: onRetrySave)
                    .buttonStyle(.bordered)
            }

            if !isSaving, let onBackToEditor {
                Button(String(localized: .questionHiddenBackToAnswer), action: onBackToEditor)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.theme.background)
    }
}

#Preview {
    HiddenQuestionNotice(hasUnsavedAnswer: true)
        .environment(ContentSafetyStore())
}
