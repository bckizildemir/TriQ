import Observation

/// The save that starts from the notice over a hidden question's editor. The notice stays until the
/// save ended and the editor closed, or the reader went back to it on purpose: the question can become
/// visible again meanwhile, and an edit or a second save then would race the running one.
@MainActor
@Observable
final class BehindNoticeSave {
    enum State: Equatable {
        case idle
        case saving
        case failed
    }

    private(set) var state: State = .idle

    func showsNotice(isQuestionHidden: Bool) -> Bool {
        isQuestionHidden || state != .idle
    }

    /// Returns whether the editor may close: the save is confirmed and the editor still holds what
    /// was submitted. A call while a save runs does nothing.
    func run(
        _ submitted: AnswerDraft,
        current: () -> AnswerDraft,
        save: () async -> Bool
    ) async -> Bool {
        guard state != .saving else { return false }
        state = .saving
        guard await save() else {
            state = .failed
            return false
        }
        state = .idle
        return current() == submitted
    }

    /// The reader goes back to the editor after a failed save.
    func keepEditing() {
        guard state == .failed else { return }
        state = .idle
    }
}
