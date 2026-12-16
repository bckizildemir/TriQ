import FirebaseAuth
import FirebaseFirestore
import FirebaseFunctions
import Foundation
import os

actor QuestionListShareService {
    private static let listenerLogger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.ttb.app",
        category: "QuestionListShareService")

    enum ShareError: LocalizedError {
        case invalidResponse
        case missingUser
        case ownerCannotAccept
        case shareNotAcceptingRecipients
        case localShareUnavailable

        var errorDescription: String? {
            switch self {
            case .invalidResponse:
                return String(localized: "listShare.error.invalidResponse")
            case .missingUser:
                return String(localized: "listShare.error.missingUser")
            case .ownerCannotAccept:
                return String(localized: "listShare.error.ownerCannotAccept")
            case .shareNotAcceptingRecipients:
                return String(localized: "listShare.error.notAccepting")
            case .localShareUnavailable:
                return String(localized: "listShare.error.localUnavailable")
            }
        }
    }

    static func userFacingMessage(for error: Error) -> String {
        if let shareError = error as? ShareError,
           let description = shareError.errorDescription {
            return description
        }

        let nsError = error as NSError
        let searchableMessage = [
            nsError.localizedDescription,
            nsError.localizedFailureReason,
            nsError.localizedRecoverySuggestion,
        ]
        .compactMap { $0 }
        .joined(separator: " ")
        .lowercased()

        if searchableMessage.contains("owners cannot accept") {
            return String(localized: "listShare.error.ownLink")
        }

        if searchableMessage.contains("local shared list fixture is unavailable") {
            return String(localized: "listShare.error.localUnavailable")
        }

        // The App Check token could not be fetched or was refused: nothing the person did.
        if searchableMessage.contains("app check")
            || searchableMessage.contains("appcheck")
            || searchableMessage.contains("app attest")
            || nsError.domain.lowercased().contains("appcheck") {
            return String(localized: "listShare.error.appCheck")
        }

        if searchableMessage.contains("permanent account")
            || searchableMessage.contains("permission-denied")
            || searchableMessage.contains("permission denied") {
            return String(localized: "Sign in with a permanent account to accept shared question lists.")
        }

        if searchableMessage.contains("authentication is required")
            || searchableMessage.contains("unauthenticated") {
            return String(localized: "listShare.error.signIn")
        }

        if searchableMessage.contains("recipient limit")
            || searchableMessage.contains("resource-exhausted")
            || searchableMessage.contains("resource exhausted") {
            return String(localized: "listShare.error.limit")
        }

        if searchableMessage.contains("not accepting recipients")
            || searchableMessage.contains("not-found")
            || searchableMessage.contains("not found")
            || searchableMessage.contains("failed-precondition")
            || searchableMessage.contains("failed precondition") {
            return String(localized: "listShare.error.noLongerAccepting")
        }

        // Offline, or the server could not be reached in time (URL loading, Firestore and callable
        // errors all word this differently).
        if nsError.domain == NSURLErrorDomain
            || searchableMessage.contains("unavailable")
            || searchableMessage.contains("deadline-exceeded")
            || searchableMessage.contains("deadline exceeded")
            || searchableMessage.contains("offline")
            || searchableMessage.contains("network") {
            return String(localized: "listShare.error.network")
        }

        // Anything else is a raw server or SDK sentence in English: show a plain one instead.
        return String(localized: "listShare.error.generic")
    }

    /// Builds the registration from a `Firestore` fetched here, not from actor state, so it can leave
    /// the actor as `sending` (see `FirestoreListenerHandle`).
    func setupOwnedSharesListener(
        userId: String,
        completion: @escaping @MainActor @Sendable (Result<[QuestionListShare], Error>) -> Void
    ) -> sending ListenerRegistration {
        Firestore.firestore().collection("questionListShares")
            .whereField("ownerId", isEqualTo: userId)
            .order(by: "updatedAt", descending: true)
            .addSnapshotListener { snapshot, error in
                Self.deliverOwnedShares(
                    documents: snapshot?.documents.map { (id: $0.documentID, data: $0.data()) },
                    error: error,
                    to: completion
                )
            }
    }

    func setupAcceptedRecipientsListener(
        userId: String,
        completion: @escaping @MainActor @Sendable (Result<[QuestionListShareRecipient], Error>) -> Void
    ) -> sending ListenerRegistration {
        Firestore.firestore().collectionGroup("recipients")
            .whereField("recipientId", isEqualTo: userId)
            .whereField("status", isEqualTo: QuestionListShareStatus.accepted.rawValue)
            .order(by: "updatedAt", descending: true)
            .addSnapshotListener { snapshot, error in
                Self.deliverAcceptedRecipients(
                    documents: snapshot?.documents.map {
                        (id: $0.documentID, path: $0.reference.path, data: $0.data())
                    },
                    error: error,
                    to: completion
                )
            }
    }

    /// Maps one owned-shares snapshot callback to the store's result and delivers it on the main
    /// actor. Kept out of the Firebase closure so a test can run the path a live snapshot takes.
    static func deliverOwnedShares(
        documents: [(id: String, data: [String: Any])]?,
        error: Error?,
        to completion: @escaping @MainActor @Sendable (Result<[QuestionListShare], Error>) -> Void
    ) {
        SnapshotDelivery.deliver(
            documents: documents,
            error: error,
            onError: { listenerLogger.error("Owned question list shares listener failed: \($0.localizedDescription)") },
            decode: { QuestionListShare.fromFirestore($0.data, id: $0.id) },
            to: completion
        )
    }

    /// The id of the share that owns a recipient document, read from its path
    /// (`questionListShares/<shareId>/recipients/<id>`). Nil when the path has no parent document.
    static func shareId(fromRecipientPath path: String) -> String? {
        let components = path.split(separator: "/")
        guard components.count >= 4 else { return nil }
        return String(components[components.count - 3])
    }

    /// Same as `deliverOwnedShares` for the accepted-recipient snapshot. The share id comes from
    /// the recipient document's path; a document whose path has no parent share is dropped.
    static func deliverAcceptedRecipients(
        documents: [(id: String, path: String, data: [String: Any])]?,
        error: Error?,
        to completion: @escaping @MainActor @Sendable (Result<[QuestionListShareRecipient], Error>) -> Void
    ) {
        SnapshotDelivery.deliver(
            documents: documents,
            error: error,
            onError: { listenerLogger.error("Accepted question list shares listener failed: \($0.localizedDescription)") },
            decode: { document in
                guard let shareId = Self.shareId(fromRecipientPath: document.path) else { return nil }
                return QuestionListShareRecipient.fromFirestore(document.data, id: document.id, shareId: shareId)
            },
            to: completion
        )
    }

    func fetchShare(shareId: String) async throws -> QuestionListShare {
        let snapshot = try await Firestore.firestore().collection("questionListShares").document(shareId).getDocument()
        guard let data = snapshot.data(),
              let share = QuestionListShare.fromFirestore(data, id: snapshot.documentID)
        else {
            throw ShareError.invalidResponse
        }
        return share
    }

    func fetchRecipients(shareId: String) async throws -> [QuestionListShareRecipient] {
        let snapshot = try await Firestore.firestore().collection("questionListShares")
            .document(shareId)
            .collection("recipients")
            .getDocuments()

        return snapshot.documents.compactMap { document in
            QuestionListShareRecipient.fromFirestore(
                document.data(),
                id: document.documentID,
                shareId: shareId
            )
        }
    }

    func fetchAcceptedShare(shareId: String, recipientId: String) async throws -> AcceptedQuestionListShare {
        async let share = fetchShare(shareId: shareId)
        async let recipient = fetchRecipient(shareId: shareId, recipientId: recipientId)
        return try await AcceptedQuestionListShare(share: share, recipient: recipient)
    }

    func fetchRecipient(shareId: String, recipientId: String) async throws -> QuestionListShareRecipient {
        let snapshot = try await Firestore.firestore().collection("questionListShares")
            .document(shareId)
            .collection("recipients")
            .document(recipientId)
            .getDocument()
        guard let data = snapshot.data(),
              let recipient = QuestionListShareRecipient.fromFirestore(
                data,
                id: snapshot.documentID,
                shareId: shareId
              )
        else {
            throw ShareError.invalidResponse
        }
        return recipient
    }

    func createShare(listId: String, includeOwnerAnswers: Bool) async throws -> QuestionListShareCreationResult {
        let result = try await Functions.europeWest1.httpsCallable("createQuestionListShare").call([
            "listId": listId,
            "includeOwnerAnswers": includeOwnerAnswers,
        ])
        return try Self.creationResult(from: result.data)
    }

    func previewShare(shareCode: String) async throws -> QuestionListSharePreview {
        let result = try await Functions.europeWest1.httpsCallable("previewQuestionListShare").call([
            "shareCode": shareCode,
        ])
        guard let data = result.data as? [String: Any],
              let shareId = data["shareId"] as? String,
              let shareCode = data["shareCode"] as? String,
              let listName = data["listName"] as? String,
              let ownerDisplayName = data["ownerDisplayName"] as? String,
              let questionCount = data["questionCount"] as? Int,
              let includeOwnerAnswers = data["includeOwnerAnswers"] as? Bool,
              let recipientCap = data["recipientCap"] as? Int,
              let acceptedRecipientCount = data["acceptedRecipientCount"] as? Int,
              let isAccepted = data["isAccepted"] as? Bool
        else {
            throw ShareError.invalidResponse
        }

        return QuestionListSharePreview(
            shareId: shareId,
            shareCode: shareCode,
            // The server writes English defaults for a missing name; show the localized ones.
            listName: ShareFallbackNames.listName(from: listName),
            ownerDisplayName: ShareFallbackNames.userName(from: ownerDisplayName),
            questionCount: questionCount,
            includeOwnerAnswers: includeOwnerAnswers,
            recipientCap: recipientCap,
            acceptedRecipientCount: acceptedRecipientCount,
            isAccepted: isAccepted
        )
    }

    // Ignores `actingAs`: Firebase Auth alone determines who's accepting server-side.
    @discardableResult
    func acceptShare(shareCode: String, actingAs _: String) async throws -> String {
        let result = try await Functions.europeWest1.httpsCallable("acceptQuestionListShare").call([
            "shareCode": shareCode,
        ])
        guard let data = result.data as? [String: Any],
              let shareId = data["shareId"] as? String
        else {
            throw ShareError.invalidResponse
        }
        return shareId
    }

    func disableShare(shareId: String) async throws {
        _ = try await Functions.europeWest1.httpsCallable("disableQuestionListShare").call([
            "shareId": shareId,
        ])
    }

    func regenerateLink(shareId: String) async throws -> QuestionListShareCreationResult {
        let result = try await Functions.europeWest1.httpsCallable("regenerateQuestionListShareLink").call([
            "shareId": shareId,
        ])
        return try Self.creationResult(from: result.data)
    }

    func revokeShare(shareId: String) async throws {
        _ = try await Functions.europeWest1.httpsCallable("revokeQuestionListShare").call([
            "shareId": shareId,
        ])
    }

    func leaveShare(shareId: String) async throws {
        _ = try await Functions.europeWest1.httpsCallable("leaveQuestionListShare").call([
            "shareId": shareId,
        ])
    }

    func sendReply(shareId: String) async throws {
        _ = try await Functions.europeWest1.httpsCallable("sendQuestionListShareReply").call([
            "shareId": shareId,
        ])
    }

    func markReplySeen(shareId: String, recipientId: String) async throws {
        _ = try await Functions.europeWest1.httpsCallable("markQuestionListShareReplySeen").call([
            "shareId": shareId,
            "recipientId": recipientId,
        ])
    }

    private static func creationResult(from value: Any) throws -> QuestionListShareCreationResult {
        guard let data = value as? [String: Any],
              let shareId = data["shareId"] as? String,
              let shareCode = data["shareCode"] as? String,
              let shareURLString = data["shareURL"] as? String,
              let shareURL = URL(string: shareURLString)
        else {
            throw ShareError.invalidResponse
        }

        return QuestionListShareCreationResult(
            shareId: shareId,
            shareCode: shareCode,
            shareURL: shareURL
        )
    }
}

// MARK: - QuestionListShareServicing

/// The live adapter at the question-list-share seam. Method-for-method with the actor's own
/// surface, except the two listener setups, which are renamed so the protocol never has to name
/// `ListenerRegistration`.
extension QuestionListShareService: QuestionListShareServicing {
    func ownedSharesListener(
        userId: String,
        completion: @escaping @MainActor @Sendable (Result<[QuestionListShare], Error>) -> Void
    ) -> QuestionListShareListenerHandle {
        FirestoreQuestionListShareListenerHandle(
            handle: FirestoreListenerHandle(registration: setupOwnedSharesListener(userId: userId, completion: completion))
        )
    }

    func acceptedRecipientsListener(
        userId: String,
        completion: @escaping @MainActor @Sendable (Result<[QuestionListShareRecipient], Error>) -> Void
    ) -> QuestionListShareListenerHandle {
        FirestoreQuestionListShareListenerHandle(
            handle: FirestoreListenerHandle(registration: setupAcceptedRecipientsListener(userId: userId, completion: completion))
        )
    }
}

private struct FirestoreQuestionListShareListenerHandle: QuestionListShareListenerHandle {
    let handle: FirestoreListenerHandle

    func remove() {
        handle.cancel()
    }
}
