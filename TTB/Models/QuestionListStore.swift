import FirebaseAuth
import FirebaseFirestore
import Foundation
import os

enum QuestionListStoreError: LocalizedError {
    case localListNotFound(String)
    case permanentAccountRequired
    case sessionChanged

    var errorDescription: String? {
        switch self {
        case .localListNotFound(let listId):
            return "Question list not found: \(listId)"
        case .permanentAccountRequired:
            return String(localized: "questionLists.guest.body")
        case .sessionChanged:
            return "The active account changed before the list operation completed."
        }
    }
}

@MainActor
class QuestionListStore: ObservableObject {
    @Published private(set) var lists: [QuestionList] = []
    @Published private(set) var isLoading = false
    @Published var error: String?
    /// Creates the user asked for that the server has not confirmed. Kept apart from `lists` so a
    /// snapshot never touches them; the view merges the two.
    @Published private(set) var pendingCreations: [PendingListCreation] = []
    /// Called when a background create fails after its sheet is gone. The app root shows a toast.
    var creationFailureHandler: (@MainActor (QuestionListCreationFailure) -> Void)?

    private var creationTasks: [UUID: Task<Void, Never>] = [:]
    private let questionListService: (any QuestionListServicing)?
    private var userId: String {
        didSet {
            if oldValue != userId {
                Task { await resetListenerForCurrentUser() }
            }
        }
    }
    private var listener: FirestoreListenerHandle?
    private var listenerGeneration: UInt = 0
    private var accountObservation: PermanentAccountObservation?
    private var mutationVersions: [String: UInt] = [:]
    private var mutationSequence: UInt = 0
    private var sessionGeneration: UInt = 0
    private var authoritativeSnapshotRevision: UInt = 0
    private var activeRemoteMutationListIDs: Set<String> = []
    private var remoteMutationWaiters: [
        String: [RemoteMutationWaiter]
    ] = [:]
    private var membershipOverlays: [String: [String: Bool]] = [:]
    private var locallyUpsertedListIDs: Set<String> = []
    private var lastAuthoritativeSnapshot: [QuestionList]?
#if DEBUG
    private var remoteMutationQueuedContinuations: [
        String: [CheckedContinuation<Void, Never>]
    ] = [:]
#endif
    private let observesAuth: Bool
    /// Records a created, renamed or deleted list. Never carries the list's name.
    private let analytics: any AnalyticsService
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.ttb.app",
        category: "QuestionListStore")

    init(
        questionListService: (any QuestionListServicing)? = QuestionListService(),
        userId: String = "",
        observesAuth: Bool = true,
        startsListener: Bool = true,
        accountObserver: any PermanentAccountObserving = LivePermanentAccountObserver(),
        analytics: any AnalyticsService = NoOpAnalyticsService()
    ) {
        self.questionListService = questionListService
        self.userId = userId
        self.observesAuth = observesAuth
        self.analytics = analytics

        if observesAuth {
            setupAuthListener(observer: accountObserver)
        }

        if startsListener, !userId.isEmpty {
            Task { await resetListenerForCurrentUser() }
        }
    }

    init(localLists: [QuestionList]) {
        questionListService = nil
        userId = "local-user"
        observesAuth = false
        analytics = NoOpAnalyticsService()
        lists = localLists.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// `isolated` so the cleanup can read the main-actor listener handles. Below iOS 18.4 the
    /// compiler links a main-actor back-deploy shim, so this needs no deployment-target change.
    isolated deinit {
        listener?.cancel()
        accountObservation?.cancel()
    }

    func listsContaining(questionId: String) -> [QuestionList] {
        lists.filter { $0.questionIds.contains(questionId) }
    }

    /// Read a few times per card body, so it answers the question without allocating the array of
    /// matching lists that `listsContaining(questionId:)` builds.
    func isQuestionInAnyList(_ questionId: String) -> Bool {
        lists.contains { $0.questionIds.contains(questionId) }
    }

    func isQuestion(_ questionId: String, in listId: String) -> Bool {
        lists.first(where: { $0.id == listId })?.questionIds.contains(questionId) ?? false
    }

    func questions(in list: QuestionList, using questionModel: QuestionModel) -> [Question] {
        list.questionIds.compactMap { questionModel.question(withID: $0) }
    }

    @discardableResult
    func createList(named name: String) async throws -> QuestionList {
        let normalizedName = Self.normalizedName(name)
        guard let questionListService else {
            let list = QuestionList(
                id: UUID().uuidString,
                ownerId: userId,
                name: normalizedName,
                questionIds: [],
                visibility: "private",
                createdAt: Date(),
                updatedAt: Date()
            )
            lists.insert(list, at: 0)
            return list
        }

        guard !userId.isEmpty else {
            throw QuestionListStoreError.permanentAccountRequired
        }

        let ownerID = userId
        let creationSessionGeneration = sessionGeneration
        let listId = try await questionListService.createList(
            named: normalizedName,
            ownerId: ownerID
        )
        guard
            userId == ownerID,
            sessionGeneration == creationSessionGeneration
        else {
            throw QuestionListStoreError.sessionChanged
        }
        let list = QuestionList(
            id: listId,
            ownerId: ownerID,
            name: normalizedName,
            questionIds: [],
            visibility: "private",
            createdAt: Date(),
            updatedAt: Date()
        )
        upsert(list)
        locallyUpsertedListIDs.insert(list.id)
        return list
    }

    /// Starts a create that outlives the view that asked for it. Returns at once; the pending row
    /// shows until the server answers. The task handle lets a test wait for the outcome.
    @discardableResult
    func startCreate(named name: String, addingQuestionID: String? = nil) -> Task<Void, Never> {
        let pending = PendingListCreation(
            id: UUID(),
            name: Self.normalizedName(name),
            questionIDToAdd: addingQuestionID
        )
        pendingCreations.append(pending)
        return runCreation(pending.id)
    }

    /// Runs a failed create again with the same name. Only a failed row can retry; a list that
    /// exists is never in `pendingCreations`, so a retry cannot create a duplicate of it.
    @discardableResult
    func retryCreate(_ id: UUID) -> Task<Void, Never>? {
        guard let index = pendingCreations.firstIndex(where: { $0.id == id }),
            pendingCreations[index].state == .failed
        else {
            return nil
        }
        pendingCreations[index].state = .saving
        return runCreation(id)
    }

    func discardCreate(_ id: UUID) {
        guard pendingCreations.first(where: { $0.id == id })?.state == .failed else { return }
        pendingCreations.removeAll { $0.id == id }
    }

    private func runCreation(_ id: UUID) -> Task<Void, Never> {
        let task = Task { [weak self] in
            await self?.performCreation(id)
            self?.creationTasks[id] = nil
        }
        creationTasks[id] = task
        return task
    }

    private func performCreation(_ id: UUID) async {
        guard let pending = pendingCreations.first(where: { $0.id == id }) else { return }
        let list: QuestionList
        do {
            list = try await createList(named: pending.name)
        } catch {
            // A session change already dropped the row; it is not a user error.
            guard !(error is CancellationError),
                !Self.isSessionChange(error),
                let index = pendingCreations.firstIndex(where: { $0.id == id })
            else {
                pendingCreations.removeAll { $0.id == id }
                return
            }
            pendingCreations[index].state = .failed
            logger.error("Question list create failed: \(error.localizedDescription)")
            creationFailureHandler?(.createFailed)
            return
        }
        analytics.capture(.listCreated)
        // No suspension since `createList` returned, so the row and the list never show together.
        guard pendingCreations.contains(where: { $0.id == id }) else { return }
        pendingCreations.removeAll { $0.id == id }

        guard let questionID = pending.questionIDToAdd else { return }
        do {
            try await setQuestion(questionID, in: list, isIncluded: true)
        } catch {
            guard !(error is CancellationError), !Self.isSessionChange(error) else { return }
            self.error = nil
            logger.error("Adding a question to a new list failed: \(error.localizedDescription)")
            creationFailureHandler?(.addQuestionFailed)
        }
    }

    private static func isSessionChange(_ error: Error) -> Bool {
        if case QuestionListStoreError.sessionChanged = error { return true }
        return false
    }

    func updateList(_ list: QuestionList, name: String) async throws {
        let normalizedName = Self.normalizedName(name)
        guard lists.contains(where: { $0.id == list.id }) else {
            throw QuestionListStoreError.localListNotFound(list.id)
        }
        try await withRemoteMutationSlot(for: list.id) {
            guard let previousList = lists.first(where: { $0.id == list.id }) else {
                throw QuestionListStoreError.localListNotFound(list.id)
            }
            let mutation = beginMutation(for: list.id)
            updateLocalList(list.id) { localList in
                localList.name = normalizedName
                localList.updatedAt = Date()
            }

            do {
                try await questionListService?.updateList(
                    listId: list.id,
                    name: normalizedName
                )
                analytics.capture(.listRenamed)
            } catch {
                restore(previousList, for: mutation)
                publish(error: error, for: mutation)
                throw error
            }
        }
    }

    func deleteList(_ list: QuestionList) async throws {
        guard lists.contains(where: { $0.id == list.id }) else {
            throw QuestionListStoreError.localListNotFound(list.id)
        }
        try await withRemoteMutationSlot(for: list.id) {
            guard let previousList = lists.first(where: { $0.id == list.id }) else {
                throw QuestionListStoreError.localListNotFound(list.id)
            }
            let mutation = beginMutation(for: list.id)
            lists.removeAll { $0.id == list.id }

            do {
                try await questionListService?.deleteList(listId: list.id)
                membershipOverlays[list.id] = nil
                locallyUpsertedListIDs.remove(list.id)
                analytics.capture(.listDeleted)
            } catch {
                restore(previousList, for: mutation)
                publish(error: error, for: mutation)
                throw error
            }
        }
    }

    func setQuestion(_ questionId: String, in list: QuestionList, isIncluded: Bool) async throws {
        guard lists.contains(where: { $0.id == list.id }) else {
            throw QuestionListStoreError.localListNotFound(list.id)
        }
        try await withRemoteMutationSlot(for: list.id) {
            guard let previousList = lists.first(where: { $0.id == list.id }) else {
                throw QuestionListStoreError.localListNotFound(list.id)
            }
            let mutation = beginMutation(for: list.id)
            updateLocalList(list.id) { localList in
                applyMembership(questionId, isIncluded: isIncluded, on: &localList)
                localList.updatedAt = Date()
            }
            membershipOverlays[list.id, default: [:]][questionId] = isIncluded

            do {
                try await questionListService?.setQuestion(
                    questionId,
                    in: list.id,
                    isIncluded: isIncluded
                )
            } catch {
                membershipOverlays[list.id]?[questionId] = nil
                if membershipOverlays[list.id]?.isEmpty == true {
                    membershipOverlays[list.id] = nil
                }
                restore(previousList, for: mutation)
                if authoritativeSnapshotRevision != mutation.authoritativeSnapshotRevision {
                    publishListsFromLastSnapshot()
                }
                publish(error: error, for: mutation)
                throw error
            }
        }
    }

    #if DEBUG
    func applyListenerSnapshotForTesting(_ lists: [QuestionList]) {
        applyAuthoritativeSnapshot(lists)
    }

    /// Puts the given handle where the Firestore listener lives, so a test can see `deinit`
    /// cancel it without a signed-in user or a live `QuestionListService`.
    func installListenerForTesting(_ handle: FirestoreListenerHandle) {
        listener = handle
    }
    #endif

    private func setupAuthListener(observer: any PermanentAccountObserving) {
        accountObservation = observer.observe { [weak self] newUserId in
            self?.transitionToUser(withID: newUserId)
        }
    }

    func transitionToUser(withID newUserId: String) {
        guard newUserId != userId else { return }
        sessionGeneration &+= 1
        invalidateRemoteMutationWaiters()
        mutationSequence &+= 1
        mutationVersions.removeAll()
        membershipOverlays.removeAll()
        locallyUpsertedListIDs.removeAll()
        lastAuthoritativeSnapshot = nil
        lists = []
        creationTasks.values.forEach { $0.cancel() }
        creationTasks.removeAll()
        pendingCreations = []
        error = nil
        isLoading = false
        userId = newUserId
    }

    private func resetListenerForCurrentUser() async {
        listenerGeneration &+= 1
        let generation = listenerGeneration
        listener?.cancel()
        listener = nil

        guard !userId.isEmpty, let questionListService else {
            lists = []
            isLoading = false
            return
        }

        isLoading = true
        error = nil
        let listenerUserId = userId
        let newListener = await questionListService.setupQuestionListsListener(
            userId: listenerUserId
        ) { [weak self] result in
            guard
                let self,
                listenerGeneration == generation,
                userId == listenerUserId
            else {
                return
            }
            switch result {
            case .success(let lists):
                applyAuthoritativeSnapshot(lists)
                error = nil
            case .failure(let error):
                self.error = error.localizedDescription
                logger.error("Question list snapshot failed: \(error.localizedDescription)")
            }
            isLoading = false
        }

        guard
            listenerGeneration == generation,
            userId == listenerUserId
        else {
            newListener.cancel()
            return
        }
        listener = newListener
    }

    private func upsert(_ list: QuestionList) {
        if let index = lists.firstIndex(where: { $0.id == list.id }) {
            lists[index] = list
        } else {
            lists.insert(list, at: 0)
        }
        lists.sort { $0.updatedAt > $1.updatedAt }
    }

    private func applyingMembershipOverlay(_ list: QuestionList) -> QuestionList {
        guard let overlay = membershipOverlays[list.id], !overlay.isEmpty else { return list }
        var merged = list
        for (questionID, isIncluded) in overlay {
            applyMembership(questionID, isIncluded: isIncluded, on: &merged)
        }
        return merged
    }

    private func applyMembership(_ questionID: String, isIncluded: Bool, on list: inout QuestionList) {
        if isIncluded {
            if !list.questionIds.contains(questionID) {
                list.questionIds.append(questionID)
            }
        } else {
            list.questionIds.removeAll { $0 == questionID }
        }
    }

    private func clearSatisfiedMembershipOverlays(from snapshotList: QuestionList) {
        guard var overlay = membershipOverlays[snapshotList.id] else { return }
        for (questionID, isIncluded) in overlay {
            if snapshotList.questionIds.contains(questionID) == isIncluded {
                overlay[questionID] = nil
            }
        }
        membershipOverlays[snapshotList.id] = overlay.isEmpty ? nil : overlay
    }

    private func updateLocalList(_ listId: String, transform: (inout QuestionList) -> Void) {
        guard let index = lists.firstIndex(where: { $0.id == listId }) else { return }
        transform(&lists[index])
        lists.sort { $0.updatedAt > $1.updatedAt }
    }

    private func applyAuthoritativeSnapshot(_ lists: [QuestionList]) {
        authoritativeSnapshotRevision &+= 1
        lastAuthoritativeSnapshot = lists
        publishListsFromLastSnapshot()
    }

    private func publishListsFromLastSnapshot() {
        guard let lists = lastAuthoritativeSnapshot else { return }
        var merged: [QuestionList] = []
        var seen: Set<String> = []

        for incoming in lists {
            locallyUpsertedListIDs.remove(incoming.id)
            clearSatisfiedMembershipOverlays(from: incoming)
            merged.append(applyingMembershipOverlay(incoming))
            seen.insert(incoming.id)
        }

        for local in self.lists where !seen.contains(local.id) {
            let keepForOverlay = membershipOverlays[local.id] != nil
            let keepForLocalCreate = locallyUpsertedListIDs.contains(local.id)
            if keepForOverlay || keepForLocalCreate {
                merged.append(applyingMembershipOverlay(local))
            }
        }

        self.lists = merged.sorted { $0.updatedAt > $1.updatedAt }
    }

    private func beginMutation(for listId: String) -> MutationToken {
        let version = (mutationVersions[listId] ?? 0) &+ 1
        mutationVersions[listId] = version
        mutationSequence &+= 1
        error = nil
        return MutationToken(
            listID: listId,
            userID: userId,
            sessionGeneration: sessionGeneration,
            listVersion: version,
            sequence: mutationSequence,
            authoritativeSnapshotRevision: authoritativeSnapshotRevision
        )
    }

    private func withRemoteMutationSlot(
        for listID: String,
        operation: () async throws -> Void
    ) async throws {
        let session = MutationSession(
            userID: userId,
            generation: sessionGeneration
        )
        let acquired = await acquireRemoteMutationSlot(
            for: listID,
            session: session
        )
        guard acquired else {
            throw QuestionListStoreError.sessionChanged
        }

        defer { releaseRemoteMutationSlot(for: listID) }
        try Task.checkCancellation()
        guard isCurrentSession(session) else {
            throw QuestionListStoreError.sessionChanged
        }
        try await operation()
        guard isCurrentSession(session) else {
            throw QuestionListStoreError.sessionChanged
        }
    }

    private func acquireRemoteMutationSlot(
        for listID: String,
        session: MutationSession
    ) async -> Bool {
        guard activeRemoteMutationListIDs.contains(listID) else {
            activeRemoteMutationListIDs.insert(listID)
            return true
        }

        return await withCheckedContinuation { continuation in
            remoteMutationWaiters[listID, default: []].append(
                RemoteMutationWaiter(
                    session: session,
                    continuation: continuation
                )
            )
#if DEBUG
            let queuedContinuations =
                remoteMutationQueuedContinuations.removeValue(forKey: listID) ?? []
            queuedContinuations.forEach { $0.resume() }
#endif
        }
    }

    private func releaseRemoteMutationSlot(for listID: String) {
        guard var waiters = remoteMutationWaiters[listID], !waiters.isEmpty else {
            activeRemoteMutationListIDs.remove(listID)
            remoteMutationWaiters[listID] = nil
            return
        }

        let next = waiters.removeFirst()
        remoteMutationWaiters[listID] = waiters.isEmpty ? nil : waiters
        next.continuation.resume(returning: true)
    }

    private func invalidateRemoteMutationWaiters() {
        let waiters = remoteMutationWaiters.values.flatMap { $0 }
        remoteMutationWaiters.removeAll()
        waiters.forEach { $0.continuation.resume(returning: false) }
    }

    private func restore(
        _ previousList: QuestionList,
        for mutation: MutationToken
    ) {
        guard
            isCurrentSession(for: mutation),
            mutationVersions[mutation.listID] == mutation.listVersion,
            authoritativeSnapshotRevision == mutation.authoritativeSnapshotRevision
        else {
            return
        }

        upsert(previousList)
    }

    private func publish(error mutationError: Error, for mutation: MutationToken) {
        guard
            isCurrentSession(for: mutation),
            mutation.sequence == mutationSequence
        else {
            return
        }

        error = mutationError.localizedDescription
    }

    private func isCurrentSession(for mutation: MutationToken) -> Bool {
        mutation.userID == userId
            && mutation.sessionGeneration == sessionGeneration
    }

    private func isCurrentSession(_ session: MutationSession) -> Bool {
        session.userID == userId
            && session.generation == sessionGeneration
    }

#if DEBUG
    func waitUntilRemoteMutationIsQueuedForTesting(for listID: String) async {
        guard remoteMutationWaiters[listID]?.isEmpty != false else { return }
        await withCheckedContinuation { continuation in
            remoteMutationQueuedContinuations[listID, default: []].append(continuation)
        }
    }
#endif

    private static func normalizedName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(80))
    }
}

private struct MutationToken {
    let listID: String
    let userID: String
    let sessionGeneration: UInt
    let listVersion: UInt
    let sequence: UInt
    let authoritativeSnapshotRevision: UInt
}

private struct MutationSession {
    let userID: String
    let generation: UInt
}

private struct RemoteMutationWaiter {
    let session: MutationSession
    let continuation: CheckedContinuation<Bool, Never>
}
