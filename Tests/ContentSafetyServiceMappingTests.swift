import FirebaseFirestore
import FirebaseFunctions
import Foundation
import Testing
@testable import TTB

/// What the live adapter sends to `submitContentReport` and `blockUser` (functions/contentReports.js)
/// and how it reads what comes back, without Firebase.
@Suite(.timeLimit(.minutes(1)))
struct ContentSafetyServiceMappingTests {
    // MARK: - Payloads

    @Test func aQuestionReportNamesTheQuestionAndTheReason() {
        let payload = ContentSafetyService.reportPayload(for: .question(id: "q1"), reason: .spam)

        #expect(payload == ["kind": "question", "questionId": "q1", "reason": "spam"])
    }

    /// The server looks the answer up by its exact text, so spaces around it must survive.
    @Test func anAnswerReportKeepsTheAnswerTextUnchanged() {
        let payload = ContentSafetyService.reportPayload(
            for: .answer(questionID: "q1", text: " Rude  "),
            reason: .harassment
        )

        #expect(payload == [
            "kind": "answer", "questionId": "q1", "answer": " Rude  ", "reason": "harassment",
        ])
    }

    @Test func anAcceptedShareIsReportedByItsId() {
        let payload = ContentSafetyService.reportPayload(for: .share(.accepted(id: "s1")), reason: .other)

        #expect(payload == ["kind": "share", "shareId": "s1", "reason": "other"])
    }

    @Test func aSharePreviewIsReportedByItsCode() {
        let payload = ContentSafetyService.reportPayload(for: .share(.preview(code: "code-1")), reason: .hate)

        #expect(payload == ["kind": "share", "shareCode": "code-1", "reason": "hate"])
    }

    /// The literals are REPORT_REASONS in functions/contentReports.js.
    @Test func theReasonsAreTheOnesTheServerAccepts() {
        #expect(ContentReportReason.allCases.map(\.rawValue) == [
            "hate", "harassment", "sexual", "violence", "selfHarm", "spam", "other",
        ])
    }

    @Test func aBlockNamesTheContentAndNeverThePerson() {
        #expect(ContentSafetyService.blockPayload(for: .questionAuthor(questionID: "q1")) == ["questionId": "q1"])
        #expect(ContentSafetyService.blockPayload(for: .shareOwner(.accepted(id: "s1"))) == ["shareId": "s1"])
        #expect(ContentSafetyService.blockPayload(for: .shareOwner(.preview(code: "c1"))) == ["shareCode": "c1"])
    }

    // MARK: - Errors

    // Raw codes, because FunctionsErrorCode is not Sendable and test arguments must be.
    @Test(arguments: [
        (FunctionsErrorCode.notFound.rawValue, ContentSafetyError.contentUnavailable),
        (FunctionsErrorCode.failedPrecondition.rawValue, .notAllowed),
        (FunctionsErrorCode.internal.rawValue, .failed),
    ])
    func aServerErrorMapsToWhatTheScreenCanSay(code: Int, expected: ContentSafetyError) {
        let error = NSError(domain: FunctionsErrorDomain, code: code)

        #expect(ContentSafetyService.mapError(error) == expected)
    }

    @Test func theDailyLimitKeepsItsReason() {
        let error = NSError(
            domain: FunctionsErrorDomain,
            code: FunctionsErrorCode.resourceExhausted.rawValue,
            userInfo: [FunctionsErrorDetailsKey: ["reason": "daily-limit"]]
        )

        #expect(ContentSafetyService.mapError(error) == .refused(.dailyLimit))
    }

    /// The code 5 is `notFound` in the Functions domain and must not be read as that elsewhere.
    @Test func anErrorFromAnotherDomainIsAPlainFailure() {
        let error = NSError(domain: NSURLErrorDomain, code: FunctionsErrorCode.notFound.rawValue)

        #expect(ContentSafetyService.mapError(error) == .failed)
    }

    // MARK: - Snapshot

    @Test func blockDocumentsReachTheCallbackAsPeople() async throws {
        let blockedAt = Date(timeIntervalSince1970: 1_796_000_000)

        let result = await deliver(
            documents: [(id: "author", data: ["blockedAt": Timestamp(date: blockedAt)])],
            error: nil
        )

        #expect(try result.get().people == [BlockedPerson(id: "author", blockedAt: blockedAt)])
    }

    @Test func aBlockCarriesTheNameTheServerKept() async throws {
        let result = await deliver(documents: [(id: "author", data: ["displayName": "Deniz"])], error: nil)

        #expect(try result.get().people == [BlockedPerson(id: "author", displayName: "Deniz", blockedAt: nil)])
    }

    /// Dropping it would show the blocked person's questions again.
    @Test func aBlockWithoutADateStillCounts() async throws {
        let result = await deliver(documents: [(id: "author", data: [:])], error: nil)

        #expect(try result.get().people == [BlockedPerson(id: "author", blockedAt: nil)])
    }

    @Test func aMissingSnapshotReachesTheCallbackAsNobody() async throws {
        let result = await deliver(documents: nil, error: nil)

        #expect(try result.get().people.isEmpty)
    }

    @Test func aListenerErrorReachesTheCallbackAsAFailure() async {
        let result = await deliver(documents: nil, error: URLError(.notConnectedToInternet))

        #expect(throws: ContentSafetyError.failed) { try result.get() }
    }

    @Test(arguments: [true, false])
    func theCallbackLearnsWhetherTheServerConfirmedTheList(isConfirmed: Bool) async throws {
        let result = await deliver(documents: [], isConfirmed: isConfirmed, error: nil)

        #expect(try result.get().isConfirmed == isConfirmed)
    }

    private func deliver(
        documents: [(id: String, data: [String: Any])]?,
        isConfirmed: Bool = true,
        error: Error?
    ) async -> Result<BlockedPeopleSnapshot, Error> {
        await withCheckedContinuation { continuation in
            ContentSafetyService.deliverBlockedPeople(documents: documents, isConfirmed: isConfirmed, error: error) { result in
                MainActor.assertIsolated()
                continuation.resume(returning: result)
            }
        }
    }
}
