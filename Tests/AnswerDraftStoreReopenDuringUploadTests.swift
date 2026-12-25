import Foundation
import Testing
import UIKit
@testable import TTB

/// Holds the first upload until the test releases it, so a second save can start while the first
/// is still in flight — the reopen-during-upload window from issue #251.
private actor UploadHoldGate {
    private(set) var wasEntered = false
    private var isReleased = false
    private var enteredWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    func pause() async {
        wasEntered = true
        for waiter in enteredWaiters { waiter.resume() }
        enteredWaiters = []

        if isReleased { return }
        await withCheckedContinuation { releaseWaiters.append($0) }
    }

    func waitUntilPaused() async {
        if wasEntered { return }
        await withCheckedContinuation { enteredWaiters.append($0) }
    }

    func release() {
        isReleased = true
        for waiter in releaseWaiters { waiter.resume() }
        releaseWaiters = []
    }
}

private actor GatedAnswerImageStore: AnswerImageStoring {
    private let gate: UploadHoldGate
    private let inner: FakeAnswerImageStore

    init(gate: UploadHoldGate, urls: [Int: String]) {
        self.gate = gate
        self.inner = FakeAnswerImageStore(urls: urls)
    }

    func upload(_ upload: AnswerImageUpload, questionId: String) async -> AnswerImageUploadOutcome {
        await gate.pause()
        return await inner.upload(upload, questionId: questionId)
    }

    func deleteAnswerImage(questionId: String, slotIndex: Int) async throws {
        try await inner.deleteAnswerImage(questionId: questionId, slotIndex: slotIndex)
    }
}

/// Reopening the card while a photo upload is still running, then saving a text edit, must keep
/// the photo. The editor rebuilds from the optimistic cache, which has the text and no URL yet.
@MainActor
struct AnswerDraftStoreReopenDuringUploadTests {
    private let questionId = "q-1"
    private let uploadedURL = "https://example.com/slot-0.jpg"

    @Test func textOnlySaveAfterReopenDuringUploadKeepsThePhoto() async throws {
        let gate = UploadHoldGate()
        let persister = FakeAnswerPersister()
        let host = FakeAnswerHost()
        let store = AnswerDraftStore(
            persister: persister,
            images: GatedAnswerImageStore(gate: gate, urls: [0: uploadedURL])
        )

        let first = try #require(store.plan(
            for: .fixture(["Coffee", "", ""], images: [0: .pendingLocal(UIImage())]),
            baseline: .empty,
            questionId: questionId,
            in: host
        ))
        store.applyOptimistically(first, in: host)
        let firstFinish = Task { await store.finish(first, in: host) }
        await gate.waitUntilPaused()

        let opened = try #require(host.normalized(questionId))
        #expect(opened.urls[0] == nil)
        var reopened = AnswerDraft(opened)
        reopened[0].text = "Coffee beans"

        let second = try #require(store.plan(
            for: reopened,
            baseline: opened,
            questionId: questionId,
            in: host
        ))
        #expect(second.uploads.isEmpty)
        store.applyOptimistically(second, in: host)
        await store.finish(second, in: host)

        await gate.release()
        await firstFinish.value

        let saved = await persister.saved
        #expect(saved.last?.urls[0] == uploadedURL)
        #expect(host.normalized(questionId)?.urls[0] == uploadedURL)
        #expect(host.normalized(questionId)?.texts[0] == "Coffee beans")
    }

    @Test func uploadThatFinishesBeforeTheSecondTextSaveStillKeepsThePhoto() async throws {
        let gate = UploadHoldGate()
        let persister = FakeAnswerPersister()
        let host = FakeAnswerHost()
        let store = AnswerDraftStore(
            persister: persister,
            images: GatedAnswerImageStore(gate: gate, urls: [0: uploadedURL])
        )

        let first = try #require(store.plan(
            for: .fixture(["Coffee", "", ""], images: [0: .pendingLocal(UIImage())]),
            baseline: .empty,
            questionId: questionId,
            in: host
        ))
        store.applyOptimistically(first, in: host)
        let firstFinish = Task { await store.finish(first, in: host) }
        await gate.waitUntilPaused()

        let opened = try #require(host.normalized(questionId))
        var reopened = AnswerDraft(opened)
        reopened[0].text = "Coffee beans"
        let second = try #require(store.plan(
            for: reopened,
            baseline: opened,
            questionId: questionId,
            in: host
        ))
        store.applyOptimistically(second, in: host)

        await gate.release()
        await firstFinish.value
        await store.finish(second, in: host)

        #expect(host.normalized(questionId)?.urls[0] == uploadedURL)
        #expect(host.normalized(questionId)?.texts[0] == "Coffee beans")
        let saved = await persister.saved
        #expect(saved.last?.urls[0] == uploadedURL)
    }

    @Test func newerSaveThatUploadsTheSameSlotKeepsItsOwnPhoto() async throws {
        let gate = UploadHoldGate()
        let persister = FakeAnswerPersister()
        let host = FakeAnswerHost()
        let store = AnswerDraftStore(
            persister: persister,
            images: GatedAnswerImageStore(
                gate: gate,
                urls: [0: uploadedURL]
            )
        )
        let newerImage = UIImage()

        let first = try #require(store.plan(
            for: .fixture(["Coffee", "", ""], images: [0: .pendingLocal(UIImage())]),
            baseline: .empty,
            questionId: questionId,
            in: host
        ))
        store.applyOptimistically(first, in: host)
        let firstFinish = Task { await store.finish(first, in: host) }
        await gate.waitUntilPaused()

        let opened = try #require(host.normalized(questionId))
        let second = try #require(store.plan(
            for: .fixture(["Coffee", "", ""], images: [0: .pendingLocal(newerImage)]),
            baseline: opened,
            questionId: questionId,
            in: host
        ))
        store.applyOptimistically(second, in: host)

        await gate.release()
        await firstFinish.value

        #expect(host.pendingImages[questionId]?[0] === newerImage)
        #expect(host.normalized(questionId)?.urls[0] == nil)
        #expect(host.normalized(questionId)?.texts[0] == "Coffee")
    }

    /// The editor froze the empty slot when it opened. If the first upload then finishes, the
    /// cache holds the URL, but a later text-only save still carries the empty slot.
    @Test func textSaveAfterUploadFinishesWhileTheReopenedEditorIsOpenKeepsThePhoto() async throws {
        let gate = UploadHoldGate()
        let persister = FakeAnswerPersister()
        let host = FakeAnswerHost()
        let store = AnswerDraftStore(
            persister: persister,
            images: GatedAnswerImageStore(gate: gate, urls: [0: uploadedURL])
        )

        let first = try #require(store.plan(
            for: .fixture(["Coffee", "", ""], images: [0: .pendingLocal(UIImage())]),
            baseline: .empty,
            questionId: questionId,
            in: host
        ))
        store.applyOptimistically(first, in: host)
        let firstFinish = Task { await store.finish(first, in: host) }
        await gate.waitUntilPaused()

        let opened = try #require(host.normalized(questionId))
        #expect(opened.urls[0] == nil)

        await gate.release()
        await firstFinish.value
        #expect(host.normalized(questionId)?.urls[0] == uploadedURL)

        var reopened = AnswerDraft(opened)
        reopened[0].text = "Coffee beans"
        let second = try #require(store.plan(
            for: reopened,
            baseline: opened,
            questionId: questionId,
            in: host
        ))
        #expect(second.uploads.isEmpty)
        store.applyOptimistically(second, in: host)
        await store.finish(second, in: host)

        #expect(host.normalized(questionId)?.urls[0] == uploadedURL)
        #expect(host.normalized(questionId)?.texts[0] == "Coffee beans")
        let saved = await persister.saved
        #expect(saved.last?.urls[0] == uploadedURL)
    }
}
