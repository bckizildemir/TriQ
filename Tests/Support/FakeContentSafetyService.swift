import Synchronization
@testable import TTB

final class FakeBlockedPeopleListenerHandle: BlockedPeopleListenerHandle {
    private let cancelled = Mutex(false)

    var isCancelled: Bool {
        cancelled.withLock { $0 }
    }

    func cancel() {
        cancelled.withLock { $0 = true }
    }
}

/// Test adapter at the report and block seam. It records each write and holds the snapshot
/// callback, so a test decides when a snapshot arrives.
@MainActor
final class FakeContentSafetyService: ContentSafetyServicing {
    enum Write: Equatable {
        case report(ReportedContent, ContentReportReason)
        case block(BlockTarget)
        case unblock(personID: String, userId: String)
    }

    typealias Listener = @MainActor @Sendable (Result<BlockedPeopleSnapshot, Error>) -> Void

    var writeError: ContentSafetyError?
    /// Runs while the listener registration is in flight, before the handle is returned.
    var duringRegistration: (@MainActor () async -> Void)?

    /// Runs after the server took the block, before the store hears of it.
    var duringBlock: (@MainActor () async -> Void)?

    private(set) var writes: [Write] = []
    private(set) var listenerUserIDs: [String] = []
    private(set) var listeners: [Listener] = []
    private(set) var handles: [FakeBlockedPeopleListenerHandle] = []

    func blockedPeopleListener(
        userId: String,
        onChange: @escaping Listener
    ) async -> any BlockedPeopleListenerHandle {
        let handle = FakeBlockedPeopleListenerHandle()
        listenerUserIDs.append(userId)
        listeners.append(onChange)
        handles.append(handle)
        if let hook = duringRegistration {
            duringRegistration = nil
            await hook()
        }
        return handle
    }

    func submitReport(_ content: ReportedContent, reason: ContentReportReason) async throws {
        try record(.report(content, reason))
    }

    func block(_ target: BlockTarget) async throws {
        try record(.block(target))
        if let hook = duringBlock {
            duringBlock = nil
            await hook()
        }
    }

    func unblock(personID: String, userId: String) async throws {
        try record(.unblock(personID: personID, userId: userId))
    }

    /// Pushes a snapshot to the newest listener. The store has applied it when this returns.
    func emit(_ people: [BlockedPerson], isConfirmed: Bool = true) {
        listeners.last?(.success(BlockedPeopleSnapshot(people: people, isConfirmed: isConfirmed)))
    }

    func emitFailure() {
        listeners.last?(.failure(ContentSafetyError.failed))
    }

    private func record(_ write: Write) throws {
        writes.append(write)
        if let writeError {
            throw writeError
        }
    }
}
