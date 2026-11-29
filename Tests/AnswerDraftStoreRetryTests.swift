import FirebaseFunctions
import Foundation
import Testing
@testable import TTB

/// The answer save retries once when the first attempt failed before the function body could run
/// (#228: Cloud Run answered 500 "no available instance" to a fresh guest's first save).
@MainActor
struct AnswerDraftStoreRetryTests {
    private let questionId = "q-1"

    private static func functionsError(_ code: FunctionsErrorCode) -> NSError {
        NSError(domain: FunctionsErrorDomain, code: code.rawValue)
    }

    // `FunctionsErrorCode` is not `Sendable`, so parameterized tests pass its raw values.
    private nonisolated static let retryableCodes = [FunctionsErrorCode.unavailable, .internal].map(\.rawValue)
    private nonisolated static let otherCodes = [
        FunctionsErrorCode.deadlineExceeded, .invalidArgument, .permissionDenied,
        .unauthenticated, .resourceExhausted, .notFound,
    ].map(\.rawValue)

    private func store(persister: FakeAnswerPersister) -> AnswerDraftStore {
        AnswerDraftStore(
            persister: persister,
            images: FakeAnswerImageStore(),
            retryPolicy: AnswerSaveRetryPolicy(delay: .zero)
        )
    }

    private func plan(
        _ subject: AnswerDraftStore,
        in host: FakeAnswerHost,
        baseline: NormalizedAnswer = .empty
    ) throws -> AnswerSavePlan {
        let plan = try #require(
            subject.plan(for: .fixture(["One", "", ""]), baseline: baseline, questionId: questionId, in: host)
        )
        subject.applyOptimistically(plan, in: host)
        return plan
    }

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
    func aCancelledSaveDoesNotRetry() async throws {
        let persister = FakeAnswerPersister(failingCalls: [1], failure: Self.functionsError(.unavailable))
        let host = FakeAnswerHost()
        let subject = store(persister: persister)
        let plan = try plan(subject, in: host)

        let task = Task { await subject.finish(plan, in: host) }
        task.cancel()
        await task.value

        #expect(await persister.saveCount == 1)
        #expect(host.reported == [.textSaveFailed])
    }

    @Test
    func aNewerEditDuringTheRetryDelaySkipsTheRetry() async throws {
        let persister = FakeAnswerPersister(failingCalls: [1], failure: Self.functionsError(.unavailable))
        let host = FakeAnswerHost()
        let subject = AnswerDraftStore(
            persister: persister,
            images: FakeAnswerImageStore(),
            retryPolicy: AnswerSaveRetryPolicy(delay: .milliseconds(200))
        )
        let plan = try plan(subject, in: host)

        let task = Task { await subject.finish(plan, in: host) }
        // The first attempt fails, then the store waits. The newer edit lands in that wait.
        while await persister.saveCount == 0 { await Task.yield() }
        host.cache(
            NormalizedAnswer(texts: ["Newer", "", ""], urls: [nil, nil, nil], attributions: [nil, nil, nil]),
            for: questionId
        )
        await task.value

        #expect(await persister.saveCount == 1, "resending the old answer could overwrite the newer one")
        #expect(host.stored[questionId]?.answers == ["Newer", "", ""])
    }
}
