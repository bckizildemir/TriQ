import Testing
import UIKit
@testable import TTB

/// The editor closes before the save finishes, so a failed save must hand the typed answer back:
/// the rollback alone leaves the user nothing to try again with.
@MainActor
struct AnswerDraftStoreUnsavedDraftTests {
    private let questionId = "q-1"

    private func plan(
        _ draft: AnswerDraft,
        with subject: AnswerDraftStore,
        in host: FakeAnswerHost
    ) throws -> AnswerSavePlan {
        let plan = try #require(
            subject.plan(for: draft, baseline: .empty, questionId: questionId, in: host)
        )
        subject.applyOptimistically(plan, in: host)
        return plan
    }

    private func store(failingCalls: Set<Int> = []) -> AnswerDraftStore {
        AnswerDraftStore(
            persister: FakeAnswerPersister(failingCalls: failingCalls),
            images: FakeAnswerImageStore()
        )
    }

    @Test func failedSaveKeepsTheTypedTextAndThePickedImage() async throws {
        let host = FakeAnswerHost()
        let subject = store(failingCalls: [1])
        let image = UIImage()
        let draft = AnswerDraft.fixture(["One", "Two", ""], images: [0: .pendingLocal(image)])

        await subject.finish(try plan(draft, with: subject, in: host), in: host)

        #expect(host.stored[questionId] == nil, "the card must still not show an unsaved answer")
        let kept = try #require(host.unsavedDrafts[questionId])
        #expect(kept.normalized().texts == ["One", "Two", ""])
        #expect(kept[0].image.pendingLocalImage === image)
    }

    @Test func newSaveReplacesTheKeptDraft() async throws {
        let host = FakeAnswerHost()
        let subject = store(failingCalls: [1])
        await subject.finish(try plan(.fixture(["One", "", ""]), with: subject, in: host), in: host)
        try #require(host.unsavedDrafts[questionId] != nil)

        await subject.finish(try plan(.fixture(["Two", "", ""]), with: subject, in: host), in: host)

        #expect(host.unsavedDrafts[questionId] == nil)
        #expect(host.normalized(questionId)?.texts == ["Two", "", ""])
    }

    @Test func olderFailedSaveDoesNotBringBackAReplacedDraft() async throws {
        let host = FakeAnswerHost()
        let subject = store(failingCalls: [1])
        let older = try plan(.fixture(["One", "", ""]), with: subject, in: host)
        _ = try plan(.fixture(["Two", "", ""]), with: subject, in: host)

        await subject.finish(older, in: host)

        #expect(host.unsavedDrafts[questionId] == nil)
    }

    @Test func failureAfterASignOutKeepsNothingForTheNextUser() async throws {
        let host = FakeAnswerHost()
        let subject = store(failingCalls: [1])
        let plan = try plan(.fixture(["One", "", ""]), with: subject, in: host)
        host.endSession()

        await subject.finish(plan, in: host)

        #expect(host.unsavedDrafts.isEmpty)
    }

    @Test func reopenedEditorGetsBackThePickedImageAndKeepsNewerText() {
        let image = UIImage()
        let kept = AnswerDraft.fixture(["One", "Two", ""], images: [0: .pendingLocal(image)])
        // Reopened while the save ran: the optimistic text, no image, and one edit since.
        let opened = kept.normalized()
        var editing = AnswerDraft(opened)
        editing[1].text = "Two edited"

        let recovered = editing.recovering(kept, openedWith: opened)

        #expect(recovered.normalized().texts == ["One", "Two edited", ""])
        #expect(recovered[0].image.pendingLocalImage === image)
    }

    /// A snapshot can put the stored answer back while the save runs, so the reopened editor may
    /// show the old photos.
    @Test func reopenedEditorGetsBackAReplacedAndARemovedImage() {
        let image = UIImage()
        let kept = AnswerDraft.fixture(["One", "Two", ""], images: [0: .pendingLocal(image)])
        let opened = NormalizedAnswer(
            texts: ["One", "Two", ""],
            urls: ["https://example.com/0.jpg", "https://example.com/1.jpg", nil],
            attributions: [nil, nil, nil]
        )

        let recovered = AnswerDraft(opened).recovering(kept, openedWith: opened)

        #expect(recovered[0].image.pendingLocalImage === image)
        #expect(!recovered[1].image.isPresent)
    }

    @Test func questionModelForgetsKeptDraftsWithTheSession() {
        let model = QuestionModel(localQuestions: [])
        model.keepUnsavedDraft(.fixture(["One", "", ""]), for: questionId)
        #expect(model.unsavedDraft(for: questionId)?.normalized().texts == ["One", "", ""])

        model.clearRemoteState()

        #expect(model.unsavedDraft(for: questionId) == nil)
    }
}
