import FirebaseFirestore
import FirebaseFunctions
import Foundation

extension FirestoreListenerHandle: BlockedPeopleListenerHandle {}

/// The live adapter for reports and blocks. Reports and blocks go through callables, because
/// `firestore.rules` rejects a client write; the owner may read and delete their own blocks.
struct ContentSafetyService: ContentSafetyServicing {
    func blockedPeopleListener(
        userId: String,
        onChange: @escaping @MainActor @Sendable (Result<BlockedPeopleSnapshot, Error>) -> Void
    ) async -> any BlockedPeopleListenerHandle {
        FirestoreListenerHandle(
            registration: Firestore.firestore()
                .collection("users").document(userId).collection("blockedUsers")
                .addSnapshotListener(includeMetadataChanges: true) { snapshot, error in
                    Self.deliverBlockedPeople(
                        documents: snapshot?.documents.map { (id: $0.documentID, data: $0.data()) },
                        isConfirmed: snapshot.map {
                            !$0.metadata.isFromCache && !$0.metadata.hasPendingWrites
                        } ?? false,
                        error: error,
                        to: onChange
                    )
                }
        )
    }

    func submitReport(_ content: ReportedContent, reason: ContentReportReason) async throws {
        try await call("submitContentReport", payload: Self.reportPayload(for: content, reason: reason))
    }

    func block(_ target: BlockTarget) async throws {
        try await call("blockUser", payload: Self.blockPayload(for: target))
    }

    func unblock(personID: String, userId: String) async throws {
        do {
            try await Firestore.firestore()
                .collection("users").document(userId)
                .collection("blockedUsers").document(personID)
                .delete()
        } catch {
            throw Self.mapError(error)
        }
    }

    private func call(_ functionName: String, payload: [String: String]) async throws {
        do {
            _ = try await Functions.europeWest1.httpsCallable(functionName).call(payload)
        } catch {
            throw Self.mapError(error)
        }
    }

    // MARK: - Mapping, kept out of the Firebase calls so tests reach it

    static func reportPayload(for content: ReportedContent, reason: ContentReportReason) -> [String: String] {
        var payload = switch content {
        case .question(let id):
            ["kind": "question", "questionId": id]
        case .answer(let questionID, let text):
            ["kind": "answer", "questionId": questionID, "answer": text]
        case .share(let share):
            sharePayload(for: share).merging(["kind": "share"]) { current, _ in current }
        }
        payload["reason"] = reason.rawValue
        return payload
    }

    static func blockPayload(for target: BlockTarget) -> [String: String] {
        switch target {
        case .questionAuthor(let questionID): ["questionId": questionID]
        case .shareOwner(let share): sharePayload(for: share)
        }
    }

    private static func sharePayload(for share: SharedListReference) -> [String: String] {
        switch share {
        case .accepted(let id): ["shareId": id]
        case .preview(let code): ["shareCode": code]
        }
    }

    static func mapError(_ error: Error) -> ContentSafetyError {
        let nsError = error as NSError
        if let refusal = CallableRefusal(nsError) {
            return .refused(refusal)
        }
        guard nsError.domain == FunctionsErrorDomain else { return .failed }

        switch FunctionsErrorCode(rawValue: nsError.code) {
        case .notFound: return .contentUnavailable
        case .failedPrecondition: return .notAllowed
        default: return .failed
        }
    }

    /// A block document without a readable date still counts: dropping it would show the blocked
    /// person's questions again.
    static func deliverBlockedPeople(
        documents: [(id: String, data: [String: Any])]?,
        isConfirmed: Bool,
        error: Error?,
        to completion: @escaping @MainActor @Sendable (Result<BlockedPeopleSnapshot, Error>) -> Void
    ) {
        SnapshotDelivery.deliver(
            documents: documents,
            error: error,
            mapError: { mapError($0) },
            decode: { document in
                BlockedPerson(
                    id: document.id,
                    displayName: document.data["displayName"] as? String,
                    blockedAt: (document.data["blockedAt"] as? Timestamp)?.dateValue()
                )
            },
            to: { result in
                completion(result.map { BlockedPeopleSnapshot(people: $0, isConfirmed: isConfirmed) })
            }
        )
    }
}
