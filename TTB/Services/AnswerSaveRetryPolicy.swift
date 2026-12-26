import FirebaseFunctions
import Foundation

/// When and how `AnswerDraftStore` repeats an answer save that failed once (#228).
///
/// With `maxInstances: 1`, Cloud Run can answer the first `saveQuestionAnswers` call of a cold
/// start with HTTP 500 "The request was aborted after waiting too long for an available instance",
/// or with 429 and the same text once the instance cap is reached. A second attempt a moment later
/// succeeds, so the store tries once more before it rolls back.
struct AnswerSaveRetryPolicy: Sendable {
    /// How long the store waits before the second attempt. Tests pass `.zero`.
    let delay: Duration

    private let sleep: @Sendable (Duration) async throws -> Void

    /// `sleep` is what waits out `delay`. Tests replace it to hold the store inside the wait.
    init(
        delay: Duration,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.delay = delay
        self.sleep = sleep
    }

    /// The `saveQuestionAnswers` container starts in about 2.5 s at the median and 3.0 to 3.3 s at
    /// p95 (Cloud Monitoring `container/startup_latencies`, 30 days, #139). A shorter wait often
    /// lands before the instance is ready. 3 s covers most cold starts, and the optimistic answer
    /// stays on screen meanwhile.
    static let standard = AnswerSaveRetryPolicy(delay: .seconds(3))

    /// Waits out `delay`. Throws `CancellationError` when the task is cancelled meanwhile.
    func wait() async throws {
        try await sleep(delay)
    }

    /// Whether the failed attempt is one a second attempt can fix.
    ///
    /// Only the codes where the callable's body did not run, or ran inside a transaction that did
    /// not commit:
    /// - `unavailable` (HTTP 503, or status `UNAVAILABLE`): the service was not reachable.
    /// - `internal` (HTTP 500, and the SDK's fallback for any unknown status): Cloud Run's "no
    ///   available instance" 500 has no callable JSON body, so the SDK maps it to `internal`.
    /// - `resourceExhausted` (HTTP 429): Cloud Run answers 429 the same way when the instance cap
    ///   is reached. `saveQuestionAnswers` never throws `resource-exhausted` itself, so this code
    ///   cannot come from its own body.
    ///
    /// Repeating a save is also safe when an earlier run did commit: the server transaction
    /// replaces the user's answer and counts a completion once (`functions/questionMutations.js`).
    ///
    /// `deadlineExceeded` is left out: the request may have run to the end before the client gave
    /// up. Every other code is a refusal or a bad request that a repeat cannot change.
    func isRetryable(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == FunctionsErrorDomain else { return false }

        switch FunctionsErrorCode(rawValue: nsError.code) {
        case .unavailable, .internal, .resourceExhausted:
            return true
        default:
            return false
        }
    }

    /// Whether `error` says for certain that the server did not store the answer.
    ///
    /// Every other error leaves that open: the reply can get lost after the server has stored it.
    /// `unavailable` and `internal` are among those: a gateway can send them after the function has run.
    func isRefusal(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == FunctionsErrorDomain else { return false }

        switch FunctionsErrorCode(rawValue: nsError.code) {
        case .invalidArgument, .notFound, .alreadyExists, .permissionDenied, .resourceExhausted,
             .failedPrecondition, .outOfRange, .unimplemented, .unauthenticated:
            return true
        default:
            return false
        }
    }
}
