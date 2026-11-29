import Foundation
import Testing
import UIKit
@testable import TTB

/// What the fake image store returns for slot 0.
private let uploadedZeroURL = "https://example.com/zero.jpg"

/// Runs a test's action at the moment an upload is in flight: after the text save committed, before
/// the image-URL save. That is where the user-answers listener can land a snapshot.
@MainActor
private final class UploadHook {
    var action: () throws -> Void = {}

    func fire() throws {
        try action()
    }
}

/// Wraps ``FakeAnswerImageStore`` and fires the hook as each upload starts.
private struct HookedImageStore: AnswerImageStoring {
    let inner: FakeAnswerImageStore
    let hook: UploadHook
    let afterDelete: UploadHook

    func upload(_ upload: AnswerImageUpload, questionId: String) async -> AnswerImageUploadOutcome {
        do {
            try await hook.fire()
        } catch {
            Issue.record(error, "the hook failed")
        }
        return await inner.upload(upload, questionId: questionId)
    }

    func deleteAnswerImage(questionId: String, slotIndex: Int) async throws {
        try await inner.deleteAnswerImage(questionId: questionId, slotIndex: slotIndex)
        try await afterDelete.fire()
    }
}

/// Wraps ``FakeAnswerPersister`` and fires the hook after the save that carries image URLs, whether
/// that save succeeded or threw.
private struct HookedPersister: AnswerPersisting {
    let inner: FakeAnswerPersister
    let hook: UploadHook

    func save(_ answer: NormalizedAnswer, for questionId: String) async throws {
        let carriesURLs = answer.urls.contains { $0 != nil }
        do {
            try await inner.save(answer, for: questionId)
        } catch {
            if carriesURLs { try await hook.fire() }
            throw error
        }
        if carriesURLs { try await hook.fire() }
    }
}

/// #234: the user-answers listener replaces the whole cache with what the server holds. When that
/// lands while a save is in flight, the image URLs must still be saved and the photo must stay.
@MainActor
struct AnswerDraftStoreListenerRaceTests {
    private let questionId = "q-1"
    private let zeroURL = uploadedZeroURL
    private let hook = UploadHook()
    private let afterDelete = UploadHook()
    private let images = FakeAnswerImageStore(urls: [0: uploadedZeroURL])

    /// The hook fires as an upload starts; `afterDelete` fires after each file delete.
    private func store(persister: FakeAnswerPersister) -> AnswerDraftStore {
        AnswerDraftStore(
            persister: persister,
            images: HookedImageStore(inner: images, hook: hook, afterDelete: afterDelete),
            cacheSeeder: FakeAnswerImageCacheSeeder(),
            retryPolicy: AnswerSaveRetryPolicy(delay: .zero)
        )
    }

    /// The hook fires after the save that carries the image URLs.
    private func storeHookedAfterTheURLSave(persister: FakeAnswerPersister) -> AnswerDraftStore {
        AnswerDraftStore(
            persister: HookedPersister(inner: persister, hook: hook),
            images: images,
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
        let subject = storeHookedAfterTheURLSave(persister: persister)
        let plan = try plan(subject, in: host, draft: photoDraft)
        hook.action = { host.restore(nil, for: questionId) }

        await subject.finish(plan, in: host)

        #expect(await persister.saveCount == 2)
        #expect(host.pendingSlots(questionId).isEmpty, "the held image is not leaked")
        #expect(host.normalized(questionId)?.urls == [zeroURL, nil, nil], "the card keeps the photo")
    }

    /// The snapshot of the URL save's own commit: the server's result, here with the text trimmed the
    /// way `capAnswerLength` does. It already holds the URLs, so it is what the card keeps.
    @Test
    func aSnapshotThatAlreadyHoldsTheURLsIsNotOverwrittenByTheSettledAnswer() async throws {
        let host = FakeAnswerHost()
        let persister = FakeAnswerPersister()
        let subject = storeHookedAfterTheURLSave(persister: persister)
        let plan = try plan(subject, in: host, draft: photoDraft)
        let serverResult = NormalizedAnswer(
            texts: ["On", "", ""],
            urls: [zeroURL, nil, nil],
            attributions: [nil, nil, nil]
        )
        hook.action = { host.cache(serverResult, for: questionId) }

        await subject.finish(plan, in: host)

        #expect(host.normalized(questionId) == serverResult, "the server's result wins")
        #expect(host.pendingSlots(questionId).isEmpty)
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
            _ = try self.plan(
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

    // MARK: - A save does not outlive its session

    /// Sign-out clears the cache. The upload then finishes, and nothing of the signed-out user's
    /// answer may be written: not to the server (it would go to whoever signs in next), not to the cache.
    @Test
    func signingOutDuringTheUploadWritesNothingMore() async throws {
        let host = FakeAnswerHost()
        let persister = FakeAnswerPersister()
        let subject = store(persister: persister)
        let plan = try plan(subject, in: host, draft: photoDraft)
        hook.action = { host.endSession() }
        let cacheWritesAtSignOut = host.cacheWrites

        await subject.finish(plan, in: host)

        #expect(await persister.saveCount == 1, "the text save only; no URL save after the sign-out")
        #expect(host.cacheWrites == cacheWritesAtSignOut)
        #expect(host.stored.isEmpty)
        #expect(host.pendingImages.isEmpty)
        #expect(host.reported.isEmpty)
    }

    /// The next user is signed in and has an answer of their own for the same question.
    @Test
    func switchingAccountDuringTheUploadLeavesTheNextUsersAnswerAlone() async throws {
        let host = FakeAnswerHost()
        let persister = FakeAnswerPersister()
        let subject = store(persister: persister)
        let plan = try plan(subject, in: host, draft: photoDraft)
        let theirs = UserAnswer.fixture(
            questionId: questionId,
            answers: ["Theirs", "", ""],
            userId: "user-b"
        )
        hook.action = {
            host.currentUserID = "user-b"
            host.endSession()
            host.restore(theirs, for: questionId)
        }
        let cacheWritesAtSwitch = host.cacheWrites

        await subject.finish(plan, in: host)

        #expect(await persister.saveCount == 1, "nothing is persisted after the switch")
        #expect(host.cacheWrites == cacheWritesAtSwitch)
        #expect(host.stored[questionId]?.answers == ["Theirs", "", ""])
        #expect(host.stored[questionId]?.userId == "user-b")
        #expect(host.pendingImages.isEmpty)
        #expect(host.reported.isEmpty)
    }

    /// Firebase has switched user, and the model has not heard yet, so the epoch is unchanged. A
    /// write now would go out as the new user.
    @Test
    func aUserSwitchTheModelHasNotHeardOfYetPersistsNothing() async throws {
        let host = FakeAnswerHost()
        let persister = FakeAnswerPersister()
        let subject = store(persister: persister)
        let plan = try plan(subject, in: host, draft: photoDraft)
        host.currentUserID = "user-b"

        await subject.finish(plan, in: host)

        #expect(await persister.saveCount == 0, "not even the text save")
        #expect(host.reported.isEmpty)
        #expect(await images.uploadedSlots.isEmpty)
    }

    /// Removing two photos deletes two files; the sign-out between the deletes stops the second.
    @Test
    func signingOutBetweenTwoDeletesStopsTheSecond() async throws {
        let existing = UserAnswer.fixture(
            questionId: questionId,
            answers: ["One", "Two", ""],
            imageURLs: ["https://example.com/a.jpg", "https://example.com/b.jpg", nil]
        )
        let host = FakeAnswerHost(stored: [questionId: existing])
        let persister = FakeAnswerPersister()
        let subject = store(persister: persister)
        let plan = try plan(
            subject,
            in: host,
            draft: .fixture(["One", "Two", ""]),
            baseline: NormalizedAnswer(existing)
        )
        afterDelete.action = { host.endSession() }

        await subject.finish(plan, in: host)

        #expect(await images.deletedSlots == [0], "slot 1 is left for the next session to act on")
    }

    @Test
    func signingOutDuringTheURLSaveThatFailsReportsAndDeletesNothing() async throws {
        let host = FakeAnswerHost()
        let persister = FakeAnswerPersister(failingCalls: [2])
        let subject = storeHookedAfterTheURLSave(persister: persister)
        let plan = try plan(subject, in: host, draft: photoDraft)
        var cacheWritesAtSignOut = 0
        hook.action = {
            host.endSession()
            cacheWritesAtSignOut = host.cacheWrites
        }

        await subject.finish(plan, in: host)

        #expect(host.cacheWrites == cacheWritesAtSignOut)
        #expect(host.stored.isEmpty)
        #expect(host.reported.isEmpty, "an error for a signed-out user's save")
        #expect(await images.deletedSlots.isEmpty)
    }

    @Test
    func signingOutDuringTheURLSaveThatSucceedsCachesAndReportsNothing() async throws {
        let host = FakeAnswerHost()
        let persister = FakeAnswerPersister()
        let subject = storeHookedAfterTheURLSave(persister: persister)
        let plan = try plan(subject, in: host, draft: photoDraft)
        var cacheWritesAtSignOut = 0
        hook.action = {
            host.endSession()
            cacheWritesAtSignOut = host.cacheWrites
        }

        await subject.finish(plan, in: host)

        #expect(host.cacheWrites == cacheWritesAtSignOut, "the settled answer is not put back")
        #expect(host.stored.isEmpty)
        #expect(host.reported.isEmpty)
    }

    /// A text save that fails after the sign-out must not restore the signed-out user's previous
    /// answer into the cleared cache, nor report to the next user.
    @Test
    func aTextSaveFailingAfterSignOutRestoresAndReportsNothing() async throws {
        let existing = UserAnswer.fixture(questionId: questionId, answers: ["Old", "", ""])
        let host = FakeAnswerHost(stored: [questionId: existing])
        let persister = FakeAnswerPersister(failingCalls: [1])
        let subject = store(persister: persister)
        let plan = try plan(subject, in: host, draft: .fixture(["New", "", ""]), baseline: NormalizedAnswer(existing))
        host.endSession()

        await subject.finish(plan, in: host)

        #expect(host.stored.isEmpty)
        #expect(host.reported.isEmpty)
    }
}
