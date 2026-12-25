import Foundation
import Observation

/// Owns reports, blocks and the list of blocked people, for guests and accounts alike.
///
/// The Firestore snapshot is the only source of the list: a block or an unblock changes it when the
/// snapshot arrives, so the list never claims a block the server refused.
@MainActor
@Observable
final class ContentSafetyStore {
    enum ListState: Equatable {
        case signedOut
        case loading
        case loaded
        /// The listener ended. `blockedPeople` keeps the last known list; `retry()` listens again.
        case failed
    }

    /// Newest block first.
    private(set) var blockedPeople: [BlockedPerson] = []
    private(set) var listState: ListState = .signedOut
    /// True from the start of a user until their list first arrives or fails.
    private(set) var isBlockListPending = false

    @ObservationIgnored private let service: any ContentSafetyServicing
    @ObservationIgnored private var userID: String?
    @ObservationIgnored private var listener: (any BlockedPeopleListenerHandle)?
    /// Counts listener starts, so a late callback or registration of an earlier one is ignored,
    /// also when it belongs to the same user.
    @ObservationIgnored private var listenerGeneration = 0

    init(service: any ContentSafetyServicing = ContentSafetyService()) {
        self.service = service
    }

    isolated deinit {
        listener?.cancel()
    }

    // MARK: - User

    /// Points the store at the signed-in user, guest or account. `nil` or an empty id signs out.
    func setUser(_ newUserID: String?) async {
        let newUserID = newUserID.flatMap { $0.isEmpty ? nil : $0 }
        guard newUserID != userID else { return }

        userID = newUserID
        blockedPeople = []
        isBlockListPending = newUserID != nil
        await restartListener()
    }

    /// Listens again after a failure. The known blocks stay in place meanwhile.
    func retry() async {
        guard listState == .failed else { return }
        await restartListener()
    }

    private func restartListener() async {
        listener?.cancel()
        listener = nil
        listenerGeneration += 1
        let generation = listenerGeneration

        guard let userID else {
            listState = .signedOut
            return
        }

        listState = .loading
        let handle = await service.blockedPeopleListener(userId: userID) { [weak self] result in
            self?.apply(result, generation: generation)
        }
        guard generation == listenerGeneration else {
            handle.cancel()
            return
        }
        listener = handle
    }

    private func apply(_ result: Result<[BlockedPerson], Error>, generation: Int) {
        guard generation == listenerGeneration else { return }

        isBlockListPending = false
        switch result {
        case .success(let people):
            blockedPeople = people.sorted {
                ($0.blockedAt ?? .distantPast) > ($1.blockedAt ?? .distantPast)
            }
            listState = .loaded
        case .failure:
            listState = .failed
        }
    }

    // MARK: - Reads

    /// Drops the questions a blocked person wrote. A seeded question always stays: it belongs to the
    /// app, also when `createdBy` holds the admin who added it. While the block list is pending, every
    /// question of another person waits, so a blocked person's never shows for a moment.
    func visible(_ questions: [Question]) -> [Question] {
        guard isBlockListPending || !blockedPeople.isEmpty else { return questions }
        let blockedIDs = Set(blockedPeople.map(\.id))
        return questions.filter { question in
            guard question.isUserCreated, let authorID = question.createdBy else { return true }
            if isBlockListPending { return authorID == userID }
            return !blockedIDs.contains(authorID)
        }
    }

    // MARK: - Writes

    /// Each write throws `ContentSafetyError`.
    func report(_ content: ReportedContent, reason: ContentReportReason) async throws {
        _ = try signedInUserID()
        try await service.submitReport(content, reason: reason)
    }

    func block(_ target: BlockTarget) async throws {
        _ = try signedInUserID()
        try await service.block(target)
    }

    func unblock(_ person: BlockedPerson) async throws {
        try await service.unblock(personID: person.id, userId: signedInUserID())
    }

    private func signedInUserID() throws -> String {
        guard let userID else { throw ContentSafetyError.notSignedIn }
        return userID
    }
}
