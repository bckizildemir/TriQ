import Foundation
import FirebaseFirestore
import FirebaseFunctions
import os

actor FavoriteService {
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.ttb.app",
        category: "FavoriteService")
    
    /// Fetches `Firestore` on demand. The provider is stored, the Firebase object is not: every
    /// method calls it where it needs the object. A test injects a provider that fails.
    private let firestore: @Sendable () -> Firestore

    init(firestore: @escaping @Sendable () -> Firestore = { Firestore.firestore() }) {
        self.firestore = firestore
    }

    enum FavoriteError: LocalizedError {
        case invalidUserId
        case documentNotFound
        case transactionFailed
        case unknown(Error)

        var errorDescription: String? {
            switch self {
            case .invalidUserId:
                return "Favorite update requires a signed-in user."
            case .documentNotFound:
                return "Question not found."
            case .transactionFailed:
                return "Favorite update failed."
            case .unknown(let error):
                return error.localizedDescription
            }
        }
    }
    
    /// Returns a `sending` registration so the caller can hand it to a `Sendable` handle. That only
    /// holds because `Firestore` is fetched here: a registration built from a stored `Firestore`
    /// would join the actor's region and could not leave it.
    ///
    /// Returns `nil` for an empty `userId`: no listener is attached, because a listener on the
    /// whole `questions` collection would read, and bill, every document in it.
    func setupFavoritesListener(
        userId: String,
        completion: @escaping @MainActor @Sendable (Result<[Question], Error>) -> Void
    ) -> sending ListenerRegistration? {
        guard Self.acceptsListener(for: userId, reportingTo: completion) else { return nil }

        return firestore().collection("questions")
            .whereField("favoriteUserIds", arrayContains: userId)
            .addSnapshotListener { snapshot, error in
                Self.deliverSnapshot(
                    documents: snapshot?.documents.map { (id: $0.documentID, data: $0.data()) },
                    error: error,
                    to: completion
                )
            }
    }

    /// Decides whether `userId` may attach a favorites listener. For an empty `userId` it reports
    /// `FavoriteError.invalidUserId` on the main actor and returns `false`; the caller then
    /// attaches nothing.
    ///
    /// Kept out of the Firebase path so a test can check the rejection without Firebase.
    static func acceptsListener(
        for userId: String,
        reportingTo completion: @escaping @MainActor @Sendable (Result<[Question], Error>) -> Void
    ) -> Bool {
        guard userId.isEmpty else { return true }

        Task { @MainActor in completion(.failure(FavoriteError.invalidUserId)) }
        return false
    }

    /// Maps one snapshot callback to the store's result and delivers it on the main actor.
    ///
    /// Kept out of the Firebase closure so a test can run the exact path a live snapshot takes;
    /// `FakeFavoriteService` calls the store directly and never exercises it.
    static func deliverSnapshot(
        documents: [(id: String, data: [String: Any])]?,
        error: Error?,
        to completion: @escaping @MainActor @Sendable (Result<[Question], Error>) -> Void
    ) {
        SnapshotDelivery.deliver(
            documents: documents,
            error: error,
            mapError: { FavoriteError.unknown($0) },
            decode: { Question.fromFirestore($0.data, id: $0.id) },
            to: completion
        )
    }
    
    func toggleFavorite(
        questionId: String,
        userId: String,
        currentFavoriteState: Bool? = nil
    ) async throws -> Bool {
        guard !userId.isEmpty else {
            throw FavoriteError.invalidUserId
        }

        let result = try await CallableRefusal.namingAccountDeletion {
            try await Functions.europeWest1.httpsCallable("toggleQuestionFavorite").call([
                "questionId": questionId
            ])
        }
        guard let data = result.data as? [String: Any] else {
            throw FavoriteError.transactionFailed
        }

        do {
            let isFavorite = try FavoriteToggleResponse.resolve(
                data: data,
                currentFavoriteState: currentFavoriteState
            )
            logger.debug("toggleQuestionFavorite returned isFavorite=\(isFavorite) for question \(questionId)")
            return isFavorite
        } catch FavoriteToggleResponseError.invalidPayload {
            logger.error("toggleQuestionFavorite missing isFavorite for question \(questionId)")
            throw FavoriteError.transactionFailed
        }
    }

    func addFavorites(questionIds: [String]) async throws -> Set<String> {
        guard !questionIds.isEmpty else { return [] }

        // A client write to `favoriteUserIds` is rejected by firestore.rules, which lets a
        // non-admin update only `creatorUsername` on a question. The callable is the only path.
        let result = try await CallableRefusal.namingAccountDeletion {
            try await Functions.europeWest1.httpsCallable("addQuestionFavorites").call([
                "questionIds": questionIds
            ])
        }
        guard let data = result.data as? [String: Any] else {
            throw FavoriteError.transactionFailed
        }
        do {
            return try FavoriteMigrationResponse.unavailableQuestionIDs(
                from: data,
                requestedQuestionIDs: questionIds
            )
        } catch FavoriteMigrationResponseError.invalidPayload {
            logger.error("addQuestionFavorites returned an invalid migration response")
            throw FavoriteError.transactionFailed
        }
    }
}

// MARK: - FavoriteServicing

/// The live adapter at the favorites seam. Method-for-method with the actor's own surface — the
/// renaming exists so the protocol reads as a capability rather than as this class's history.
extension FavoriteService: FavoriteServicing {
    func favoritesListener(
        userId: String,
        onChange: @escaping @MainActor @Sendable (Result<[Question], Error>) -> Void
    ) -> FavoriteListenerHandle {
        FirestoreListenerHandle(
            registration: setupFavoritesListener(userId: userId, completion: onChange)
        )
    }

    func toggle(questionId: String, userId: String, currentState: Bool?) async throws -> Bool {
        try await toggleFavorite(
            questionId: questionId,
            userId: userId,
            currentFavoriteState: currentState
        )
    }

    /// The same callable as the toggle, told which state and which account it is for.
    func remove(questionId: String, userId: String) async throws {
        guard !userId.isEmpty else { throw FavoriteError.invalidUserId }
        _ = try await CallableRefusal.namingAccountDeletion {
            try await Functions.europeWest1.httpsCallable("toggleQuestionFavorite").call([
                "questionId": questionId,
                "userId": userId,
                "isFavorite": false
            ] as [String: any Sendable])
        }
    }
}
