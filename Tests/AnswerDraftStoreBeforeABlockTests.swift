import Testing
import UIKit
@testable import TTB

/// A block hides a person's questions, so the answers on them have to be safe first.
@MainActor
struct AnswerDraftStoreBeforeABlockTests {
    private let host = FakeAnswerHost()
    private let draft = AnswerDraft.fixture(["One", "", ""])

    private func store(failingCalls: Set<Int> = [], failingSlots: Set<Int> = []) -> AnswerDraftStore {
        AnswerDraftStore(
            persister: FakeAnswerPersister(failingCalls: failingCalls),
            images: FakeAnswerImageStore(failingSlots: failingSlots)
        )
    }

    @Test func aRunningSaveAndAFailedOneAreUnsafeAndAStoredOneIsNot() async throws {
        let subject = store(failingCalls: [1])
        #expect(!subject.hasUnsafeAnswer(for: ["q-1"], in: host))

        let failing = try #require(subject.plan(for: draft, baseline: .empty, questionId: "q-1", in: host))
        subject.applyOptimistically(failing, in: host)
        #expect(subject.hasUnsafeAnswer(for: ["q-0", "q-1"], in: host))
        #expect(!subject.hasUnsafeAnswer(for: ["q-0"], in: host))

        await subject.finish(failing, in: host)
        #expect(subject.hasUnsafeAnswer(for: ["q-1"], in: host))

        #expect(await subject.saveConfirmed(draft, baseline: .empty, for: "q-1", in: host))
        #expect(!subject.hasUnsafeAnswer(for: ["q-1"], in: host))
    }

    /// Neither question has to be in any list on screen.
    @Test func theAuthorOfARunningOrFailedAnswerIsKnownWithoutAnyList() async throws {
        let subject = store(failingCalls: [1])

        let save = Task {
            await subject.saveConfirmed(draft, baseline: .empty, for: "trio-1", authorID: "author", in: host)
        }
        while host.cacheWrites == 0 { await Task.yield() }
        #expect(subject.hasUnsafeAnswer(byAuthor: "author", in: host), "saving")
        #expect(!subject.hasUnsafeAnswer(byAuthor: "other", in: host))

        #expect(await save.value == false)
        #expect(subject.hasUnsafeAnswer(byAuthor: "author", in: host), "failed")

        #expect(await subject.saveConfirmed(draft, baseline: .empty, for: "trio-1", authorID: "author", in: host))
        #expect(!subject.hasUnsafeAnswer(byAuthor: "author", in: host))
    }

    @Test func aSaveThatFailsIsNotConfirmed() async {
        let subject = store(failingCalls: [1])

        #expect(await subject.saveConfirmed(draft, baseline: .empty, for: "q-1", in: host) == false)
        #expect(host.unsavedDrafts["q-1"] != nil)
    }

    @Test func aSaveWhosePhotoFailsIsNotConfirmed() async {
        let subject = store(failingSlots: [0])
        let withPhoto = AnswerDraft.fixture(["One", "", ""], images: [0: .pendingLocal(UIImage())])

        #expect(await subject.saveConfirmed(withPhoto, baseline: .empty, for: "q-1", in: host) == false)
    }

    @Test func aSaveWithNothingToChangeIsConfirmed() async {
        #expect(await store().saveConfirmed(AnswerDraft(.empty), baseline: .empty, for: "q-1", in: host))
    }
}
