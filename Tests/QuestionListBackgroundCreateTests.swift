import Foundation
import Testing
@testable import TTB

@MainActor
struct QuestionListBackgroundCreateTests {
    private let service = MockQuestionListService()
    private let store: QuestionListStore
    private let failures = FailureLog()

    init() {
        store = QuestionListStore(
            questionListService: service,
            userId: "user-1",
            observesAuth: false,
            startsListener: false
        )
        let log = failures
        store.creationFailureHandler = { log.record($0) }
    }

    @Test func pendingRowShowsUntilTheServerConfirms() async throws {
        await service.blockCreate(for: "user-1", returning: "new-list")

        let task = store.startCreate(named: " Family ")
        await service.waitUntilCreateStarts(for: "user-1")

        #expect(store.pendingCreations.map(\.name) == ["Family"])
        #expect(store.pendingCreations.first?.state == .saving)
        #expect(store.lists.isEmpty)

        await service.resumeCreate(for: "user-1")
        await task.value

        #expect(store.pendingCreations.isEmpty)
        #expect(store.lists.map(\.id) == ["new-list"])
        #expect(failures.values.isEmpty)
    }

    @Test func snapshotBeforeTheCreateReturnsNeitherDropsNorDuplicatesTheList() async {
        await service.blockCreate(for: "user-1", returning: "new-list")
        let task = store.startCreate(named: "Family")
        await service.waitUntilCreateStarts(for: "user-1")

        store.applyListenerSnapshotForTesting([makeList(id: "new-list")])
        #expect(store.pendingCreations.count == 1)

        await service.resumeCreate(for: "user-1")
        await task.value

        #expect(store.lists.map(\.id) == ["new-list"])
        #expect(store.pendingCreations.isEmpty)
    }

    @Test func snapshotAfterTheCreateReturnsKeepsTheListOnce() async {
        await service.blockCreate(for: "user-1", returning: "new-list")
        let task = store.startCreate(named: "Family")
        await service.waitUntilCreateStarts(for: "user-1")
        await service.resumeCreate(for: "user-1")
        await task.value

        store.applyListenerSnapshotForTesting([makeList(id: "new-list")])

        #expect(store.lists.map(\.id) == ["new-list"])
    }

    @Test func failedCreateLeavesNotSavedRowAndToastWithoutAlert() async {
        await service.failNextCreate(for: "user-1")

        await store.startCreate(named: "Family").value

        #expect(store.pendingCreations.first?.state == .failed)
        #expect(store.lists.isEmpty)
        #expect(failures.values == [.createFailed])
        #expect(store.error == nil)
    }

    @Test func retryRunsTheCreateAgainWithTheSameName() async throws {
        await service.failNextCreate(for: "user-1")
        await store.startCreate(named: "Family").value
        let pendingID = try #require(store.pendingCreations.first?.id)

        let retry = try #require(store.retryCreate(pendingID))
        #expect(store.pendingCreations.first?.state == .saving)
        await retry.value

        #expect(store.pendingCreations.isEmpty)
        #expect(store.lists.map(\.name) == ["Family"])
        #expect(await service.createdNames == ["Family", "Family"])
    }

    @Test func deleteRemovesAFailedRow() async throws {
        await service.failNextCreate(for: "user-1")
        await store.startCreate(named: "Family").value
        let pendingID = try #require(store.pendingCreations.first?.id)

        store.discardCreate(pendingID)

        #expect(store.pendingCreations.isEmpty)
        #expect(store.retryCreate(pendingID) == nil)
    }

    @Test func aSavingRowCannotBeDiscardedOrRetried() async throws {
        await service.blockCreate(for: "user-1", returning: "new-list")
        let task = store.startCreate(named: "Family")
        await service.waitUntilCreateStarts(for: "user-1")
        let pendingID = try #require(store.pendingCreations.first?.id)

        store.discardCreate(pendingID)
        #expect(store.retryCreate(pendingID) == nil)
        #expect(store.pendingCreations.count == 1)

        await service.resumeCreate(for: "user-1")
        await task.value
        #expect(await service.createdNames == ["Family"])
    }

    @Test func createAndAddAddsTheQuestionToTheNewList() async {
        await service.blockCreate(for: "user-1", returning: "new-list")
        let task = store.startCreate(named: "Family", addingQuestionID: "q1")
        await service.waitUntilCreateStarts(for: "user-1")
        await service.resumeCreate(for: "user-1")
        await task.value

        #expect(store.lists.first?.questionIds == ["q1"])
        #expect(store.pendingCreations.isEmpty)
        #expect(failures.values.isEmpty)
    }

    /// Create-and-add writes the empty list, then adds the question. The create snapshot can
    /// land while the add is still in flight and must not leave the new list empty (#278).
    @Test func createSnapshotDuringAddKeepsTheQuestionOnTheNewList() async {
        await service.blockCreate(for: "user-1", returning: "new-list")
        await service.blockSetQuestion(for: "new-list")
        let task = store.startCreate(named: "Family", addingQuestionID: "q1")
        await service.waitUntilCreateStarts(for: "user-1")
        await service.resumeCreate(for: "user-1")
        await service.waitUntilSetQuestionCallCount(1, for: "new-list")

        store.applyListenerSnapshotForTesting([makeList(id: "new-list")])
        await service.resumeSetQuestion(for: "new-list")
        await task.value

        #expect(store.lists.first?.questionIds == ["q1"])
        #expect(failures.values.isEmpty)
    }

    /// A delayed create snapshot can also arrive after the add has already succeeded.
    @Test func lateCreateSnapshotAfterAddKeepsTheQuestionOnTheNewList() async {
        await service.blockCreate(for: "user-1", returning: "new-list")
        let task = store.startCreate(named: "Family", addingQuestionID: "q1")
        await service.waitUntilCreateStarts(for: "user-1")
        await service.resumeCreate(for: "user-1")
        await task.value

        store.applyListenerSnapshotForTesting([makeList(id: "new-list")])

        #expect(store.lists.first?.questionIds == ["q1"])
        #expect(failures.values.isEmpty)
    }

    @Test func snapshotThatOmitsTheNewListKeepsTheAddedQuestion() async {
        await service.blockCreate(for: "user-1", returning: "new-list")
        let task = store.startCreate(named: "Family", addingQuestionID: "q1")
        await service.waitUntilCreateStarts(for: "user-1")
        await service.resumeCreate(for: "user-1")
        await task.value

        store.applyListenerSnapshotForTesting([])

        #expect(store.lists.map(\.id) == ["new-list"])
        #expect(store.lists.first?.questionIds == ["q1"])
        #expect(failures.values.isEmpty)
    }

    @Test func failedAddAfterACreateSnapshotLeavesTheNewListEmpty() async {
        await service.failSetQuestion(for: "new-list")
        await service.blockCreate(for: "user-1", returning: "new-list")
        await service.blockSetQuestion(for: "new-list")
        let task = store.startCreate(named: "Family", addingQuestionID: "q1")
        await service.waitUntilCreateStarts(for: "user-1")
        await service.resumeCreate(for: "user-1")
        await service.waitUntilSetQuestionCallCount(1, for: "new-list")

        store.applyListenerSnapshotForTesting([makeList(id: "new-list")])
        await service.resumeSetQuestion(for: "new-list")
        await task.value

        #expect(store.lists.map(\.id) == ["new-list"])
        #expect(store.lists.first?.questionIds == [])
        #expect(failures.values == [.addQuestionFailed])
    }

    @Test func newerSnapshotCanRemoveTheQuestionAfterTheAddIsEchoed() async {
        await service.blockCreate(for: "user-1", returning: "new-list")
        let task = store.startCreate(named: "Family", addingQuestionID: "q1")
        await service.waitUntilCreateStarts(for: "user-1")
        await service.resumeCreate(for: "user-1")
        await task.value

        var echoed = makeList(id: "new-list")
        echoed.questionIds = ["q1"]
        echoed.updatedAt = Date(timeIntervalSince1970: 20)
        store.applyListenerSnapshotForTesting([echoed])
        #expect(store.lists.first?.questionIds == ["q1"])

        var removed = makeList(id: "new-list")
        removed.questionIds = []
        removed.updatedAt = Date(timeIntervalSince1970: 30)
        store.applyListenerSnapshotForTesting([removed])

        #expect(store.lists.first?.questionIds == [])
    }

    @Test func failedAddKeepsTheListAndNeverCreatesASecondOne() async {
        await service.failSetQuestion(for: "new-list")
        await service.blockCreate(for: "user-1", returning: "new-list")
        let task = store.startCreate(named: "Family", addingQuestionID: "q1")
        await service.waitUntilCreateStarts(for: "user-1")
        await service.resumeCreate(for: "user-1")
        await task.value

        #expect(store.lists.map(\.id) == ["new-list"])
        #expect(store.pendingCreations.isEmpty)
        #expect(failures.values == [.addQuestionFailed])
        #expect(store.error == nil)
        #expect(await service.createdNames == ["Family"])
    }

    @Test func sessionChangeDuringACreateLeavesNoRowNoToastAndNoList() async {
        await service.blockCreate(for: "user-1", returning: "new-list")
        let task = store.startCreate(named: "Family")
        await service.waitUntilCreateStarts(for: "user-1")

        store.transitionToUser(withID: "user-2")
        #expect(store.pendingCreations.isEmpty)

        await service.resumeCreate(for: "user-1")
        await task.value

        #expect(store.pendingCreations.isEmpty)
        #expect(store.lists.isEmpty)
        #expect(failures.values.isEmpty)
    }

    @Test func sessionChangeWhileTheQuestionIsBeingAddedLeavesNoToastAndNoList() async {
        await service.blockSetQuestion(for: "new-list")
        await service.blockCreate(for: "user-1", returning: "new-list")
        let task = store.startCreate(named: "Family", addingQuestionID: "q1")
        await service.waitUntilCreateStarts(for: "user-1")
        await service.resumeCreate(for: "user-1")
        await service.waitUntilSetQuestionCallCount(1, for: "new-list")

        store.transitionToUser(withID: "user-2")
        await service.resumeSetQuestion(for: "new-list")
        await task.value

        #expect(store.lists.isEmpty)
        #expect(store.pendingCreations.isEmpty)
        #expect(failures.values.isEmpty)
    }

    @Test func appEnvironmentShowsAToastWhenABackgroundCreateFails() async throws {
        let environment = AppEnvironment.uiTest(
            storage: try #require(UserDefaults(suiteName: "QuestionListBackgroundCreateTests")),
            authModel: UITestAuthModelFactory.permanentUser(uid: "user-1"),
            questionModel: QuestionModel(localQuestions: []),
            questionListStore: store
        )
        await service.failNextCreate(for: "user-1")

        await store.startCreate(named: "Family").value

        let toast = try #require(environment.toastCenter.currentToast)
        #expect(toast.accessibilityIdentifier == "question-list-create-error-toast")
        #expect(toast.title == QuestionListCreationFailure.createFailed.message)
    }

    private func makeList(id: String) -> QuestionList {
        QuestionList(
            id: id,
            ownerId: "user-1",
            name: "Family",
            questionIds: [],
            visibility: "private",
            createdAt: Date(),
            updatedAt: Date()
        )
    }
}

/// Collects what the store's failure handler reports.
@MainActor
private final class FailureLog {
    private(set) var values: [QuestionListCreationFailure] = []

    func record(_ failure: QuestionListCreationFailure) {
        values.append(failure)
    }
}
