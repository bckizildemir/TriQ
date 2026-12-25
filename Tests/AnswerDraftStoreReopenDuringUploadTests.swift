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

/// Holds one persist call so a later merge can finish first.
private actor GatedAnswerPersister: AnswerPersisting {
    private let holdCall: Int
    private let gate: UploadHoldGate
    private let inner = FakeAnswerPersister()
    private var callCount = 0

    init(holdCall: Int, gate: UploadHoldGate) {
        self.holdCall = holdCall
        self.gate = gate
    }

    func save(_ answer: NormalizedAnswer, for questionId: String) async throws {
        callCount += 1
        if callCount == holdCall {
            await gate.pause()
        }
        try await inner.save(answer, for: questionId)
    }

    var saved: [NormalizedAnswer] {
        get async { await inner.saved }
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

    /// The second save's persist can start with a nil URL, then the first upload can merge its
    /// URL, then the held persist can land last. The photo must still be the last write.
    @Test func heldTextSaveDoesNotOverwriteAPhotoURLThatMergedMeanwhile() async throws {
        let uploadGate = UploadHoldGate()
        let persistGate = UploadHoldGate()
        let persister = GatedAnswerPersister(holdCall: 2, gate: persistGate)
        let host = FakeAnswerHost()
        let store = AnswerDraftStore(
            persister: persister,
            images: GatedAnswerImageStore(gate: uploadGate, urls: [0: uploadedURL])
        )

        let first = try #require(store.plan(
            for: .fixture(["Coffee", "", ""], images: [0: .pendingLocal(UIImage())]),
            baseline: .empty,
            questionId: questionId,
            in: host
        ))
        store.applyOptimistically(first, in: host)
        let firstFinish = Task { await store.finish(first, in: host) }
        await uploadGate.waitUntilPaused()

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
        let secondFinish = Task { await store.finish(second, in: host) }
        await persistGate.waitUntilPaused()

        await uploadGate.release()
        await firstFinish.value
        #expect(host.normalized(questionId)?.urls[0] == uploadedURL)

        await persistGate.release()
        await secondFinish.value

        let saved = await persister.saved
        #expect(saved.last?.urls[0] == uploadedURL)
        #expect(saved.last?.texts[0] == "Coffee beans")
        #expect(host.normalized(questionId)?.urls[0] == uploadedURL)
    }
}
