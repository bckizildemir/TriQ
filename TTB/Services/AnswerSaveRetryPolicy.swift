import FirebaseFunctions
import Foundation

/// When and how `AnswerDraftStore` repeats an answer save that failed once (#228).
///
/// With `maxInstances: 1`, Cloud Run can answer the first `saveQuestionAnswers` call of a cold
/// start with HTTP 500 "The request was aborted after waiting too long for an available instance".
/// A second attempt a moment later succeeds, so the store tries once more before it rolls back.
struct AnswerSaveRetryPolicy: Sendable {
    /// How long the store waits before the second attempt. Tests pass `.zero`.
    let delay: Duration

    static let standard = AnswerSaveRetryPolicy(delay: .seconds(1.5))

    /// Whether the failed attempt is one a second attempt can fix.
    ///
    /// Only the two codes where the callable's body did not run, or ran inside a transaction that
    /// did not commit:
    /// - `unavailable` (HTTP 503, or status `UNAVAILABLE`): the service was not reachable.
    /// - `internal` (HTTP 500, and the SDK's fallback for any unknown status): Cloud Run's "no
    ///   available instance" 500 has no callable JSON body, so the SDK maps it to `internal`.
    ///
    /// `deadlineExceeded` is left out: the request may have run to the end before the client gave
    /// up. Every other code is a refusal or a bad request that a repeat cannot change.
    func isRetryable(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == FunctionsErrorDomain else { return false }

        switch FunctionsErrorCode(rawValue: nsError.code) {
        case .unavailable, .internal:
            return true
        default:
            return false
        }
    }
}
