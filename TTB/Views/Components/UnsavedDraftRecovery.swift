import SwiftUI

/// Hands the open editor the draft of a failed save, on opening or while it is open.
///
/// It takes the draft out of the model, so saving or dropping it is decided in this editor alone.
struct UnsavedDraftRecovery: ViewModifier {
    @ObservedObject var model: QuestionModel
    let questionId: String
    let isEditing: Bool
    let onRecover: (AnswerDraft) -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: model.unsavedDraft(for: questionId) != nil, initial: true) { _, hasDraft in
                guard hasDraft, isEditing, let kept = model.unsavedDraft(for: questionId) else { return }
                onRecover(kept)
                model.keepUnsavedDraft(nil, for: questionId)
            }
    }
}
