import Foundation
import Observation

/// Owns reports, blocks and the list of blocked people, for guests and accounts alike.
///
/// Only a list the server confirmed counts. A cached one can miss a block made on another phone, and
/// an unblock the server has not taken yet can still be refused.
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
    /// True from the start of a user until the server confirms their list, also after a failure.
    /// Without a connection, the list confirmed last on this device ends it too.
    private(set) var isBlockListPending = false

    /// Blocks of this session that no confirmed list has shown yet. A list that left the server before
    /// the block must not bring the person back.
    @ObservationIgnored private var freshBlocks: [BlockedPerson] = []
    @ObservationIgnored private let service: any ContentSafetyServicing
    @ObservationIgnored private let storage: BlockedPeopleStorage
    /// Returns when the server had long enough to answer.
    @ObservationIgnored private let waitForServer: @Sendable () async throws -> Void
    @ObservationIgnored private var serverWait: Task<Void, Never>?
    @ObservationIgnored private var userID: String?
    @ObservationIgnored private var listener: (any BlockedPeopleListenerHandle)?
    /// Counts listener starts, so a late callback or registration of an earlier one is ignored,
    /// also when it belongs to the same user.
    @ObservationIgnored private var listenerGeneration = 0

    init(
        service: any ContentSafetyServicing = ContentSafetyService(),
        storage: BlockedPeopleStorage = BlockedPeopleStorage(),
        waitForServer: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(5)) }
    ) {
        self.service = service
        self.storage = storage
        self.waitForServer = waitForServer
    }

    isolated deinit {
        serverWait?.cancel()
        listener?.cancel()
    }

    // MARK: - User

    /// Points the store at the signed-in user, guest or account. `nil` or an empty id signs out.
    func setUser(_ newUserID: String?) async {
        let newUserID = newUserID.flatMap { $0.isEmpty ? nil : $0 }
        guard newUserID != userID else { return }

        // The next person on this phone must not find the names.
        if let userID {
            storage.remove(for: userID)
        }
        userID = newUserID
        blockedPeople = []
        freshBlocks = []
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
        serverWait?.cancel()
        listenerGeneration += 1
        let generation = listenerGeneration

        guard let userID else {
            listState = .signedOut
            return
        }

        listState = .loading
        startServerWait(generation: generation)
        let handle = await service.blockedPeopleListener(userId: userID) { [weak self] result in
            self?.apply(result, generation: generation)
        }
        guard generation == listenerGeneration else {
            handle.cancel()
            return
        }
        listener = handle
    }

    private func apply(_ result: Result<BlockedPeopleSnapshot, Error>, generation: Int) {
        guard generation == listenerGeneration else { return }

        switch result {
        case .success(let snapshot):
            guard snapshot.isConfirmed else { return }
            freshBlocks.removeAll { fresh in snapshot.people.contains { $0.id == fresh.id } }
            show(snapshot.people + freshBlocks)
            listState = .loaded
            saveConfirmedList()
        case .failure:
            listState = .failed
            useLastConfirmedList()
        }
    }

    /// Offline, Firestore neither confirms a list nor fails.
    private func startServerWait(generation: Int) {
        guard isBlockListPending else { return }
        serverWait = Task { [weak self, waitForServer] in
            guard (try? await waitForServer()) != nil else { return }
            self?.serverWaitEnded(generation: generation)
        }
    }

    /// The listener stays: a list that arrives later still counts.
    private func serverWaitEnded(generation: Int) {
        guard generation == listenerGeneration, isBlockListPending else { return }
        useLastConfirmedList()
        if isBlockListPending {
            listState = .failed
        }
    }

    private func useLastConfirmedList() {
        guard isBlockListPending, let userID, let people = storage.people(for: userID) else { return }
        show(people)
    }

    private func show(_ people: [BlockedPerson]) {
        blockedPeople = people.sorted {
            ($0.blockedAt ?? .distantPast) > ($1.blockedAt ?? .distantPast)
        }
        isBlockListPending = false
    }

    private func saveConfirmedList() {
        guard let userID else { return }
        storage.save(blockedPeople, for: userID)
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

    /// True when other people's questions stay hidden because the list did not load.
    var needsRetry: Bool {
        isBlockListPending && listState == .failed
    }

    // MARK: - Writes

    /// Each write throws `ContentSafetyError`.
    func report(_ content: ReportedContent, reason: ContentReportReason) async throws {
        _ = try signedInUserID()
        try await service.submitReport(content, reason: reason)
    }

    ///
    /// - Parameter author: The person on screen, hidden as soon as the server took the block.
    func block(_ target: BlockTarget, author: BlockedPerson? = nil) async throws {
        let blockerID = try signedInUserID()
        try await service.block(target)
        guard userID == blockerID else { return }

        if let author {
            freshBlocks.removeAll { $0.id == author.id }
            freshBlocks.append(author)
            changeKnownList(blockedPeople.filter { $0.id != author.id } + [author])
        }
        await retry()
    }

    func unblock(_ person: BlockedPerson) async throws {
        let blockerID = try signedInUserID()
        try await service.unblock(personID: person.id, userId: blockerID)
        guard userID == blockerID else { return }

        freshBlocks.removeAll { $0.id == person.id }
        changeKnownList(blockedPeople.filter { $0.id != person.id })
        await retry()
    }

    /// Applies a write the server took. Without a known list there is nothing to change: everyone
    /// else is hidden until one arrives.
    private func changeKnownList(_ people: [BlockedPerson]) {
        guard !isBlockListPending else { return }
        show(people)
        saveConfirmedList()
    }

    private func signedInUserID() throws -> String {
        guard let userID else { throw ContentSafetyError.notSignedIn }
        return userID
    }
}
