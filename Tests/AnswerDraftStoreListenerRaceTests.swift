import Foundation
import Testing
import UIKit
@testable import TTB

/// Runs a test's action at the moment an upload is in flight: after the text save committed, before
/// the image-URL save. That is where the user-answers listener can land a snapshot.
@MainActor
private final class UploadHook {
    var action: () -> Void = {}

    func fire() {
        action()
    }
}

/// Wraps ``FakeAnswerImageStore`` and fires the hook as each upload starts.
private struct HookedImageStore: AnswerImageStoring {
    let inner = FakeAnswerImageStore(urls: [0: "https://example.com/zero.jpg"])
    let hook: UploadHook

    func upload(_ upload: AnswerImageUpload, questionId: String) async -> AnswerImageUploadOutcome {
        await hook.fire()
        return await inner.upload(upload, questionId: questionId)
    }

    func deleteAnswerImage(questionId: String, slotIndex: Int) async throws {
        try await inner.deleteAnswerImage(questionId: questionId, slotIndex: slotIndex)
    }
}

/// Wraps ``FakeAnswerPersister`` and fires the hook after the save that carries image URLs.
private struct HookedPersister: AnswerPersisting {
    let inner: FakeAnswerPersister
    let hook: UploadHook

    func save(_ answer: NormalizedAnswer, for questionId: String) async throws {
        try await inner.save(answer, for: questionId)
        if answer.urls.contains(where: { $0 != nil }) {
            await hook.fire()
        }
    }
}

/// #234: the user-answers listener replaces the whole cache with what the server holds. When that
/// lands while a save is in flight, the image URLs must still be saved and the photo must stay.
@MainActor
struct AnswerDraftStoreListenerRaceTests {
    private let questionId = "q-1"
    private let zeroURL = "https://example.com/zero.jpg"
    private let hook = UploadHook()

    private func store(persister: FakeAnswerPersister) -> AnswerDraftStore {
        AnswerDraftStore(
            persister: persister,
            images: HookedImageStore(hook: hook),
            cacheSeeder: FakeAnswerImageCacheSeeder(),
            retryPolicy: AnswerSaveRetryPolicy(delay: .zero)
        )
    }

    private func plan(
        _ subject: AnswerDraftStore,
        in host: FakeAnswerHost,
        draft: AnswerDraft,
        baseline: NormalizedAnswer = .empty
    ) throws -> AnswerSavePlan {
        let plan = try #require(
            subject.plan(for: draft, baseline: baseline, questionId: questionId, in: host)
        )
        subject.applyOptimistically(plan, in: host)
        return plan
    }

    private var photoDraft: AnswerDraft {
        .fixture(["One", "", ""], images: [0: .pendingLocal(UIImage())])
    }

    // MARK: - A snapshot is not a newer save

    /// A snapshot that was cut before this save committed (typically the one another question's save
    /// triggers) puts the old server state back into the cache, so the cache no longer reads as this
    /// save's optimistic answer.
    @Test(arguments: [false, true])
    func aStaleSnapshotDuringTheUploadStillGetsTheImageURLsSaved(hadAnAnswer: Bool) async throws {
        let existing = UserAnswer.fixture(questionId: questionId, answers: ["Old", "", ""])
        let host = FakeAnswerHost(stored: hadAnAnswer ? [questionId: existing] : [:])
        let persister = FakeAnswerPersister()
        let subject = store(persister: persister)
        let plan = try plan(
            subject,
            in: host,
            draft: photoDraft,
            baseline: hadAnAnswer ? NormalizedAnswer(existing) : .empty
        )
        hook.action = { host.restore(hadAnAnswer ? existing : nil, for: questionId) }

        await subject.finish(plan, in: host)

        #expect(await persister.saveCount == 2, "the text, then the URLs")
        #expect(await persister.saved.last?.urls == [zeroURL, nil, nil])
        #expect(host.normalized(questionId)?.urls == [zeroURL, nil, nil], "the photo stays after a relaunch")
        #expect(host.normalized(questionId)?.texts == ["One", "", ""])
        #expect(host.pendingSlots(questionId).isEmpty)
        #expect(host.reported.isEmpty)
    }

    /// The snapshot of this save's own text commit: the text, no URLs yet. It reads the same as the
    /// optimistic answer, so this worked before the fix; it pins that it keeps working.
    @Test
    func aSnapshotWithTheTextButNoURLsStillGetsTheImageURLsSaved() async throws {
        let host = FakeAnswerHost()
        let persister = FakeAnswerPersister()
        let subject = store(persister: persister)
        let plan = try plan(subject, in: host, draft: photoDraft)
        hook.action = { host.cache(plan.optimistic, for: questionId) }

        await subject.finish(plan, in: host)

        #expect(await persister.saved.last?.urls == [zeroURL, nil, nil])
        #expect(host.normalized(questionId)?.urls == [zeroURL, nil, nil])
        #expect(host.pendingSlots(questionId).isEmpty)
    }

    /// A snapshot may also land while the URL save is in flight, so the cache is not the settled
    /// answer when the save returns. The held image must still go, and the photo must not disappear
    /// from the card in the gap before the next snapshot carries the URL.
    @Test
    func aStaleSnapshotDuringTheURLSaveStillReleasesTheHeldImageAndKeepsThePhoto() async throws {
        let host = FakeAnswerHost()
        let persister = FakeAnswerPersister()
        let subject = AnswerDraftStore(
            persister: HookedPersister(inner: persister, hook: hook),
            images: FakeAnswerImageStore(urls: [0: zeroURL]),
            cacheSeeder: FakeAnswerImageCacheSeeder(),
            retryPolicy: AnswerSaveRetryPolicy(delay: .zero)
        )
        let plan = try plan(subject, in: host, draft: photoDraft)
        hook.action = { host.restore(nil, for: questionId) }

        await subject.finish(plan, in: host)

        #expect(await persister.saveCount == 2)
        #expect(host.pendingSlots(questionId).isEmpty, "the held image is not leaked")
        #expect(host.normalized(questionId)?.urls == [zeroURL, nil, nil], "the card keeps the photo")
    }

    // MARK: - A newer save is

    @Test
    func aNewerSaveOfTheSameQuestionMakesTheOlderSkipItsURLSave() async throws {
        let host = FakeAnswerHost()
        let persister = FakeAnswerPersister()
        let subject = store(persister: persister)
        let older = try plan(subject, in: host, draft: photoDraft)
        let newerImage = UIImage()
        hook.action = {
            // The user saves again with a new photo in the same slot, which lives at the same Storage path.
            _ = try? self.plan(
                subject,
                in: host,
                draft: .fixture(["Newer", "", ""], images: [0: .pendingLocal(newerImage)])
            )
        }

        await subject.finish(older, in: host)

        #expect(await persister.saveCount == 1, "only the older save's text; its URLs would resurrect it")
        #expect(host.normalized(questionId)?.texts == ["Newer", "", ""])
        #expect(host.normalized(questionId)?.urls == [nil, nil, nil])
        #expect(host.pendingImages[questionId]?[0] === newerImage, "the newer save's held image stays")
    }

    // MARK: - The rollback

    /// A snapshot replaced the cache, then the text save failed. Nothing of this save is cached any
    /// more to undo, but the images it held would stay on the card for a save that never happened.
    @Test
    func aTextSaveFailureAfterAStaleSnapshotStillDropsTheHeldImages() async throws {
        let host = FakeAnswerHost()
        let persister = FakeAnswerPersister(failingCalls: [1])
        let subject = store(persister: persister)
        let plan = try plan(subject, in: host, draft: photoDraft)
        host.restore(nil, for: questionId)

        await subject.finish(plan, in: host)

        #expect(host.pendingSlots(questionId).isEmpty)
        #expect(host.reported == [.textSaveFailed])
        #expect(host.normalized(questionId) == nil, "the snapshot's state is not overwritten by a stale restore")
    }
}
