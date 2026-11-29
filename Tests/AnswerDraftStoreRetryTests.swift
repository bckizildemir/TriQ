import FirebaseFunctions
import Foundation
import Testing
import UIKit
@testable import TTB

/// Holds the store inside its retry wait, so a test can act at exactly that moment.
///
/// The store's wait is replaced by ``pause()``: it reports that the store is waiting and does not
/// return until the test calls ``release()``. It returns normally even when the task was cancelled,
/// which is what lets a test pin the check the store makes after the wait.
private actor RetryWaitGate {
    private(set) var wasEntered = false
    private var isReleased = false
    private var enteredWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    /// Called by the store, in place of its sleep.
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

/// The answer save retries once when the first attempt failed before the function body could run
/// (#228: Cloud Run answered 500 "no available instance" to a fresh guest's first save).
@MainActor
struct AnswerDraftStoreRetryTests {
    private let questionId = "q-1"

    private static func functionsError(_ code: FunctionsErrorCode) -> NSError {
        NSError(domain: FunctionsErrorDomain, code: code.rawValue)
    }

    // `FunctionsErrorCode` is not `Sendable`, so parameterized tests pass its raw values.
    private nonisolated static let retryableCodes = [
        FunctionsErrorCode.unavailable, .internal, .resourceExhausted,
    ].map(\.rawValue)
    private nonisolated static let otherCodes = [
        FunctionsErrorCode.deadlineExceeded, .invalidArgument, .permissionDenied,
        .unauthenticated, .notFound,
    ].map(\.rawValue)

    private func store(
        persister: FakeAnswerPersister,
        images: FakeAnswerImageStore = FakeAnswerImageStore(),
        policy: AnswerSaveRetryPolicy = AnswerSaveRetryPolicy(delay: .zero)
    ) -> AnswerDraftStore {
        AnswerDraftStore(persister: persister, images: images, retryPolicy: policy)
    }

    private func gatedPolicy(_ gate: RetryWaitGate) -> AnswerSaveRetryPolicy {
        AnswerSaveRetryPolicy(delay: .zero, sleep: { _ in await gate.pause() })
    }

    private func plan(
        _ subject: AnswerDraftStore,
        in host: FakeAnswerHost,
        draft: AnswerDraft = .fixture(["One", "", ""]),
        baseline: NormalizedAnswer = .empty
    ) throws -> AnswerSavePlan {
        let plan = try #require(
            subject.plan(for: draft, baseline: baseline, questionId: questionId, in: host)
        )
        subject.applyOptimistically(plan, in: host)
        return plan
    }

    private let newerAnswer = NormalizedAnswer(
        texts: ["Newer", "", ""],
        urls: [nil, nil, nil],
        attributions: [nil, nil, nil]
    )

    // MARK: - The wait

    @Test
    func standardPolicyWaitsThreeSeconds() {
        #expect(AnswerSaveRetryPolicy.standard.delay == .seconds(3))
    }

    // MARK: - What is retried

    @Test(arguments: retryableCodes)
    func retryableFailureThenSuccessKeepsTheAnswerAndReportsNothing(rawCode: Int) async throws {
        let persister = FakeAnswerPersister(
            failingCalls: [1],
            failure: NSError(domain: FunctionsErrorDomain, code: rawCode)
        )
        let host = FakeAnswerHost()
        let subject = store(persister: persister)
        let plan = try plan(subject, in: host)

        await subject.finish(plan, in: host)

        #expect(await persister.saveCount == 2)
        #expect(await persister.saved.count == 1)
        #expect(host.reported.isEmpty)
        #expect(host.normalized(questionId)?.texts == ["One", "", ""])
    }

    @Test
    func bothAttemptsFailingRollsBackOnceAndReportsOnce() async throws {
        let existing = UserAnswer.fixture(questionId: questionId, answers: ["Old", "", ""])
        let persister = FakeAnswerPersister(
            failingCalls: [1, 2],
            failure: Self.functionsError(.unavailable)
        )
        let host = FakeAnswerHost(stored: [questionId: existing])
        let subject = store(persister: persister)
        let plan = try plan(subject, in: host, baseline: NormalizedAnswer(existing))
        // Distinguish the optimistic write from the rollback: only the optimistic one is "One".
        #expect(host.normalized(questionId)?.texts == ["One", "", ""])
        let cacheWritesBefore = host.cacheWrites

        await subject.finish(plan, in: host)

        #expect(await persister.saveCount == 2)
        #expect(host.reported == [.textSaveFailed])
        #expect(host.stored[questionId]?.answers == ["Old", "", ""])
        #expect(host.cacheWrites == cacheWritesBefore, "the rollback restores; it does not write the cache again")
    }

    @Test(arguments: otherCodes)
    func otherFunctionsErrorsAreNotRetried(rawCode: Int) async throws {
        let persister = FakeAnswerPersister(
            failingCalls: [1],
            failure: NSError(domain: FunctionsErrorDomain, code: rawCode)
        )
        let host = FakeAnswerHost()
        let subject = store(persister: persister)
        let plan = try plan(subject, in: host)

        await subject.finish(plan, in: host)

        #expect(await persister.saveCount == 1)
        #expect(host.reported == [.textSaveFailed])
        #expect(host.stored[questionId] == nil)
    }

    @Test
    func aNonFunctionsErrorIsNotRetried() async throws {
        let persister = FakeAnswerPersister(failingCalls: [1])
        let host = FakeAnswerHost()
        let subject = store(persister: persister)
        let plan = try plan(subject, in: host)

        await subject.finish(plan, in: host)

        #expect(await persister.saveCount == 1)
        #expect(host.reported == [.textSaveFailed])
    }

    @Test
    func theImageURLSaveIsRetriedToo() async throws {
        let persister = FakeAnswerPersister(failingCalls: [2], failure: Self.functionsError(.unavailable))
        let images = FakeAnswerImageStore(urls: [0: "https://example.com/zero.jpg"])
        let host = FakeAnswerHost()
        let subject = store(persister: persister, images: images)
        let plan = try plan(
            subject,
            in: host,
            draft: .fixture(["One", "", ""], images: [0: .pendingLocal(UIImage())])
        )

        await subject.finish(plan, in: host)

        #expect(await persister.saveCount == 3, "text, the failed URL save, then its retry")
        #expect(await persister.saved.last?.urls == ["https://example.com/zero.jpg", nil, nil])
        #expect(host.reported.isEmpty)
        #expect(host.normalized(questionId)?.urls == ["https://example.com/zero.jpg", nil, nil])
        #expect(await images.deletedSlots.isEmpty, "the upload is kept: its URL did get stored")
    }

    // MARK: - What stops the retry

    @Test(.timeLimit(.minutes(1)))
    func aCacheReplacementThatIsNotANewerSaveDoesNotStopTheRetry() async throws {
        let persister = FakeAnswerPersister(failingCalls: [1], failure: Self.functionsError(.internal))
        let gate = RetryWaitGate()
        let host = FakeAnswerHost()
        let subject = store(persister: persister, policy: gatedPolicy(gate))
        let plan = try plan(subject, in: host)

        let task = Task { await subject.finish(plan, in: host) }
        await gate.waitUntilPaused()
        // What the user-answers listener does when another question's save commits: it replaces the
        // cache with what the server holds. No newer save of this question has started.
        host.cache(newerAnswer, for: questionId)
        await gate.release()
        await task.value

        #expect(await persister.saveCount == 2)
        #expect(host.reported.isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func aNewerSaveOfTheSameQuestionStopsTheRetry() async throws {
        let persister = FakeAnswerPersister(failingCalls: [1], failure: Self.functionsError(.internal))
        let gate = RetryWaitGate()
        let host = FakeAnswerHost()
        let subject = store(persister: persister, policy: gatedPolicy(gate))
        let plan = try plan(subject, in: host)

        let task = Task { await subject.finish(plan, in: host) }
        await gate.waitUntilPaused()
        _ = try self.plan(subject, in: host, draft: .fixture(["Newer", "", ""]))
        await gate.release()
        await task.value

        #expect(await persister.saveCount == 1, "resending the older answer could overwrite the newer one")
        #expect(host.stored[questionId]?.answers == ["Newer", "", ""])
        #expect(host.reported.isEmpty, "the newer save reports its own outcome")
    }

    @Test(.timeLimit(.minutes(1)))
    func theNewerSaveSucceedsWhileTheOlderOnesRetryIsSkipped() async throws {
        let persister = FakeAnswerPersister(failingCalls: [1], failure: Self.functionsError(.internal))
        let gate = RetryWaitGate()
        let host = FakeAnswerHost()
        let subject = store(persister: persister, policy: gatedPolicy(gate))
        let older = try plan(subject, in: host)

        let olderTask = Task { await subject.finish(older, in: host) }
        await gate.waitUntilPaused()
        let newer = try plan(subject, in: host, draft: .fixture(["Newer", "", ""]))
        await gate.release()
        await olderTask.value
        await subject.finish(newer, in: host)

        #expect(await persister.saveCount == 2, "the older save's one failed call, the newer save's one call")
        #expect(await persister.saved.map(\.texts) == [["Newer", "", ""]])
        #expect(host.reported.isEmpty)
        #expect(host.normalized(questionId)?.texts == ["Newer", "", ""])
    }

    @Test(.timeLimit(.minutes(1)))
    func aSupersededImageURLFailureLeavesTheNewerSavesCacheImagesAndFilesAlone() async throws {
        // Call 1 stores the older save's text, call 2 is its URL save and fails.
        let persister = FakeAnswerPersister(failingCalls: [2], failure: Self.functionsError(.internal))
        let images = FakeAnswerImageStore(urls: [0: "https://example.com/zero.jpg"])
        let gate = RetryWaitGate()
        let host = FakeAnswerHost()
        let subject = store(persister: persister, images: images, policy: gatedPolicy(gate))
        let older = try plan(
            subject,
            in: host,
            draft: .fixture(["One", "", ""], images: [0: .pendingLocal(UIImage())])
        )

        let olderTask = Task { await subject.finish(older, in: host) }
        await gate.waitUntilPaused()
        // The user saves again with a new photo in the same slot, which lives at the same Storage path.
        _ = try plan(
            subject,
            in: host,
            draft: .fixture(["Newer", "", ""], images: [0: .pendingLocal(UIImage())])
        )
        await gate.release()
        await olderTask.value

        #expect(await persister.saveCount == 2, "no retry for the superseded save")
        #expect(await images.deletedSlots.isEmpty, "slot 0 now holds the newer save's file")
        #expect(host.pendingSlots(questionId) == [0], "the newer save's held image stays")
        #expect(host.normalized(questionId)?.texts == ["Newer", "", ""])
        #expect(host.normalized(questionId)?.urls == [nil, nil, nil])
        #expect(host.reported.isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func aSaveOfAnotherQuestionDoesNotStopTheRetry() async throws {
        let persister = FakeAnswerPersister(failingCalls: [1], failure: Self.functionsError(.internal))
        let gate = RetryWaitGate()
        let host = FakeAnswerHost()
        let subject = store(persister: persister, policy: gatedPolicy(gate))
        let plan = try plan(subject, in: host)

        let task = Task { await subject.finish(plan, in: host) }
        await gate.waitUntilPaused()
        let other = try #require(
            subject.plan(for: .fixture(["Two", "", ""]), baseline: .empty, questionId: "q-2", in: host)
        )
        subject.applyOptimistically(other, in: host)
        await gate.release()
        await task.value

        #expect(await persister.saveCount == 2)
        #expect(host.reported.isEmpty)
    }

    @Test(.timeLimit(.minutes(1)))
    func cancellationDuringTheWaitStopsTheRetry() async throws {
        let persister = FakeAnswerPersister(failingCalls: [1], failure: Self.functionsError(.unavailable))
        let gate = RetryWaitGate()
        let host = FakeAnswerHost()
        let subject = store(persister: persister, policy: gatedPolicy(gate))
        let plan = try plan(subject, in: host)

        let task = Task { await subject.finish(plan, in: host) }
        await gate.waitUntilPaused()
        task.cancel()
        // The wait returns normally, so only the store's own check after it can stop the retry.
        await gate.release()
        await task.value

        #expect(await persister.saveCount == 1)
        #expect(host.reported == [.textSaveFailed])
    }

    @Test(.timeLimit(.minutes(1)))
    func aSaveCancelledBeforeItFailsDoesNotEvenWait() async throws {
        let persister = FakeAnswerPersister(failingCalls: [1], failure: Self.functionsError(.unavailable))
        let gate = RetryWaitGate()
        await gate.release()
        let host = FakeAnswerHost()
        let subject = store(persister: persister, policy: gatedPolicy(gate))
        let plan = try plan(subject, in: host)

        let task = Task { await subject.finish(plan, in: host) }
        task.cancel()
        await task.value

        #expect(await persister.saveCount == 1)
        #expect(await gate.wasEntered == false)
        #expect(host.reported == [.textSaveFailed])
    }
}
