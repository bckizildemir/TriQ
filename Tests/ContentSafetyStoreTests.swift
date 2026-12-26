import Foundation
import Testing
@testable import TTB

@MainActor
struct ContentSafetyStoreTests {
    private let service = FakeContentSafetyService()
    private let storage: BlockedPeopleStorage
    private let serverWait = ServerWait()
    private let store: ContentSafetyStore

    init() throws {
        let defaults = try #require(UserDefaults(suiteName: "ContentSafetyStoreTests.\(UUID().uuidString)"))
        storage = BlockedPeopleStorage(defaults: defaults)
        store = ContentSafetyStore(service: service, storage: storage, waitForServer: serverWait.wait)
    }

    // MARK: - Report

    @Test func aReportReachesTheServiceWithItsReason() async throws {
        await store.setUser("reader")

        try await store.report(.answer(questionID: "q1", text: "Rude"), reason: .harassment)

        #expect(service.writes == [.report(.answer(questionID: "q1", text: "Rude"), .harassment)])
    }

    @Test func aRefusedReportReachesTheCaller() async {
        await store.setUser("reader")
        service.writeError = .refused(.dailyLimit)

        await #expect(throws: ContentSafetyError.refused(.dailyLimit)) {
            try await store.report(.question(id: "q1"), reason: .spam)
        }
    }

    @Test func aSignedOutUserSendsNothing() async {
        await #expect(throws: ContentSafetyError.notSignedIn) {
            try await store.report(.question(id: "q1"), reason: .spam)
        }
        await #expect(throws: ContentSafetyError.notSignedIn) {
            try await store.block(.questionAuthor(questionID: "q1"))
        }
        await #expect(throws: ContentSafetyError.notSignedIn) {
            try await store.unblock(BlockedPerson(id: "author", blockedAt: nil))
        }

        #expect(service.writes.isEmpty)
    }

    // MARK: - Block

    @Test func aBlockHidesThePersonsQuestionsOnceTheSnapshotArrives() async throws {
        await store.setUser("reader")
        service.emit([])
        let theirs = question("q1", source: .userCreated, createdBy: "author")
        let someoneElses = question("q2", source: .userCreated, createdBy: "other")

        try await store.block(.questionAuthor(questionID: "q1"))
        service.emit([BlockedPerson(id: "author", blockedAt: nil)])

        #expect(service.writes == [.block(.questionAuthor(questionID: "q1"))])
        #expect(store.visible([theirs, someoneElses]).map(\.id) == ["q2"])
    }

    @Test func aBlockHidesThePersonAtOnceAlsoWhenTheListenerIsDead() async throws {
        let theirs = question("q1", source: .userCreated, createdBy: "author")
        await store.setUser("reader")
        service.emit([])
        service.emitFailure()

        try await store.block(.questionAuthor(questionID: "q1"), author: BlockedPerson(id: "author", blockedAt: .now))

        #expect(store.visible([theirs]).isEmpty)
        #expect(store.blockedPeople.map(\.id) == ["author"])
        #expect(service.listenerUserIDs == ["reader", "reader"])
    }

    /// A list that left the server before the block must not bring the person back.
    @Test func anOlderListKeepsAFreshBlock() async throws {
        await store.setUser("reader")
        service.emit([])
        try await store.block(.questionAuthor(questionID: "q1"), author: BlockedPerson(id: "author", blockedAt: .now))

        service.emit([])

        #expect(store.blockedPeople.map(\.id) == ["author"])
    }

    @Test func aRefusedBlockHidesNobody() async {
        await store.setUser("reader")
        service.emit([])
        service.writeError = .failed

        await #expect(throws: ContentSafetyError.failed) {
            try await store.block(
                .questionAuthor(questionID: "q1"), author: BlockedPerson(id: "author", blockedAt: .now)
            )
        }

        #expect(store.blockedPeople.isEmpty)
    }

    @Test func aLateBlockDoesNotReachTheNextUser() async throws {
        await store.setUser("reader")
        service.emit([])
        service.duringBlock = { [store, service] in
            await store.setUser("second")
            service.emit([])
        }

        try await store.block(.questionAuthor(questionID: "q1"), author: BlockedPerson(id: "author", blockedAt: .now))

        #expect(store.blockedPeople.isEmpty)
        #expect(storage.people(for: "second")?.isEmpty == true)
    }

    @Test func anUnblockWorksAtOnceAlsoWhenTheListenerIsDead() async throws {
        let author = BlockedPerson(id: "author", blockedAt: nil)
        await store.setUser("reader")
        service.emit([author])
        service.emitFailure()

        try await store.unblock(author)

        #expect(store.blockedPeople.isEmpty)
    }

    /// A seeded question belongs to the app, also when `createdBy` holds the admin who added it.
    @Test func aSeededQuestionStaysVisibleWhenItsAdminIsBlocked() async {
        await store.setUser("reader")
        service.emit([BlockedPerson(id: "admin", blockedAt: nil)])

        let seeded = question("q1", source: .seeded, createdBy: "admin")

        #expect(store.visible([seeded]).map(\.id) == ["q1"])
    }

    @Test func theNewestBlockComesFirstAndAnUndatedOneLast() async {
        await store.setUser("reader")

        service.emit([
            BlockedPerson(id: "undated", blockedAt: nil),
            BlockedPerson(id: "old", blockedAt: Date(timeIntervalSince1970: 100)),
            BlockedPerson(id: "new", blockedAt: Date(timeIntervalSince1970: 200)),
        ])

        #expect(store.blockedPeople.map(\.id) == ["new", "old", "undated"])
    }

    @Test func unblockingDeletesTheUsersOwnBlockAndShowsTheQuestionsAgain() async throws {
        await store.setUser("reader")
        let author = BlockedPerson(id: "author", blockedAt: nil)
        let theirs = question("q1", source: .userCreated, createdBy: "author")
        service.emit([author])

        try await store.unblock(author)
        service.emit([])

        #expect(service.writes == [.unblock(personID: "author", userId: "reader")])
        #expect(store.visible([theirs]).map(\.id) == ["q1"])
    }

    // MARK: - Loading and failure

    @Test func theListLoadsUntilTheFirstSnapshot() async {
        await store.setUser("reader")
        #expect(store.listState == .loading)

        service.emit([])
        #expect(store.listState == .loaded)
    }

    /// At app start nobody knows yet who is blocked, so other people's questions wait.
    @Test func otherPeoplesQuestionsWaitForTheFirstBlockList() async {
        let questions = [
            question("blocked", source: .userCreated, createdBy: "author"),
            question("other", source: .userCreated, createdBy: "friend"),
            question("own", source: .userCreated, createdBy: "reader"),
            question("app", source: .seeded, createdBy: "admin"),
        ]
        await store.setUser("reader")

        #expect(store.isBlockListPending)
        #expect(store.visible(questions).map(\.id) == ["own", "app"])

        service.emit([BlockedPerson(id: "author", blockedAt: nil)])

        #expect(store.isBlockListPending == false)
        #expect(store.visible(questions).map(\.id) == ["other", "own", "app"])
    }

    /// Without a list nobody can say who is blocked. The app's and the reader's own questions stay.
    @Test func aFailedFirstListKeepsOtherPeopleHiddenUntilARetryWorks() async {
        let questions = [
            question("other", source: .userCreated, createdBy: "friend"),
            question("own", source: .userCreated, createdBy: "reader"),
            question("app", source: .seeded, createdBy: "admin"),
        ]
        await store.setUser("reader")

        service.emitFailure()
        #expect(store.visible(questions).map(\.id) == ["own", "app"])
        #expect(store.needsRetry)

        await store.retry()
        #expect(store.visible(questions).map(\.id) == ["own", "app"])
        #expect(store.needsRetry == false)

        service.emit([])
        #expect(store.visible(questions).map(\.id) == ["other", "own", "app"])
    }

    /// The device's cache can miss a block made on another phone.
    @Test func aCachedListDoesNotEndTheWait() async {
        await store.setUser("reader")

        service.emit([], isConfirmed: false)

        #expect(store.isBlockListPending)
    }

    /// Firestore drops the person at once and puts them back when the server refuses.
    @Test func anUnblockTheServerHasNotTakenKeepsThePersonHidden() async {
        await store.setUser("reader")
        service.emit([BlockedPerson(id: "author", blockedAt: nil)])

        service.emit([], isConfirmed: false)

        #expect(store.blockedPeople.map(\.id) == ["author"])
    }

    // MARK: - Without a connection

    /// A stored list can miss a block made on another phone, so it only hides the people it names.
    @Test(arguments: [true, false])
    func aStoredListDoesNotShowOtherPeople(listenerFails: Bool) async {
        storage.save([BlockedPerson(id: "author", blockedAt: nil)], for: "reader")
        let questions = [
            question("blocked", source: .userCreated, createdBy: "author"),
            question("other", source: .userCreated, createdBy: "friend"),
            question("own", source: .userCreated, createdBy: "reader"),
            question("app", source: .seeded, createdBy: "admin"),
        ]
        await store.setUser("reader")

        if listenerFails {
            service.emitFailure()
        } else {
            await serverWait.end()
        }

        #expect(store.visible(questions).map(\.id) == ["own", "app"])
        #expect(store.blockedPeople.map(\.id) == ["author"])
        #expect(store.needsRetry)
    }

    @Test func anUnblockWithOnlyAStoredListRemovesTheRow() async throws {
        let author = BlockedPerson(id: "author", blockedAt: nil)
        storage.save([author], for: "reader")
        await store.setUser("reader")
        service.emitFailure()

        try await store.unblock(author)

        #expect(store.blockedPeople.isEmpty)
        #expect(store.isBlockListPending)
    }

    /// The server's list can arrive before the block call returns, and another phone can unblock after.
    @Test func aBlockAlreadyConfirmedIsNotKeptPastARemoteUnblock() async throws {
        let author = BlockedPerson(id: "author", blockedAt: .now)
        await store.setUser("reader")
        service.emit([])
        service.duringBlock = { [service] in service.emit([author]) }

        try await store.block(.questionAuthor(questionID: "q1"), author: author)
        service.emit([])

        #expect(store.blockedPeople.isEmpty)
    }

    @Test func offlineWithoutAConfirmedListTheAppOffersARetry() async {
        storage.save([], for: "someone-else")
        await store.setUser("reader")

        await serverWait.end()

        #expect(store.isBlockListPending)
        #expect(store.needsRetry)
    }

    @Test func aConfirmedListIsKeptForTheNextStartAndForgottenOnSignOut() async {
        await store.setUser("reader")
        service.emit([BlockedPerson(id: "author", blockedAt: nil)])
        #expect(storage.people(for: "reader")?.map(\.id) == ["author"])

        await store.setUser(nil)

        #expect(storage.people(for: "reader") == nil)
    }

    @Test func anotherUserWaitsForTheirOwnBlockList() async {
        await store.setUser("reader")
        service.emit([])

        await store.setUser("second")

        #expect(store.isBlockListPending)
    }

    /// A lost connection must not bring a blocked person's questions back.
    @Test func aListenerFailureKeepsTheKnownBlocks() async {
        await store.setUser("reader")
        service.emit([BlockedPerson(id: "author", blockedAt: nil)])

        service.emitFailure()

        #expect(store.listState == .failed)
        #expect(store.blockedPeople.map(\.id) == ["author"])
    }

    /// Firestore ends a listener after an error, so a retry needs a new one.
    @Test func aRetryListensAgainForTheSameUser() async {
        await store.setUser("reader")
        service.emitFailure()

        await store.retry()
        #expect(store.listState == .loading)
        service.emit([])

        #expect(service.listenerUserIDs == ["reader", "reader"])
        #expect(service.handles.map(\.isCancelled) == [true, false])
        #expect(store.listState == .loaded)
    }

    // MARK: - User changes

    @Test func anotherUserStartsWithoutTheFirstUsersBlocks() async {
        await store.setUser("reader")
        service.emit([BlockedPerson(id: "author", blockedAt: nil)])
        let firstListener = service.listeners[0]

        await store.setUser("second")
        firstListener(.success(BlockedPeopleSnapshot(
            people: [BlockedPerson(id: "late", blockedAt: nil)], isConfirmed: true
        )))

        #expect(store.blockedPeople.isEmpty)
        #expect(service.handles[0].isCancelled)
        #expect(service.handles[1].isCancelled == false)
    }

    @Test(arguments: [nil, ""])
    func signingOutClearsTheListAndStopsListening(userID: String?) async {
        await store.setUser("reader")
        service.emit([BlockedPerson(id: "author", blockedAt: nil)])

        await store.setUser(userID)

        #expect(store.blockedPeople.isEmpty)
        #expect(store.listState == .signedOut)
        #expect(service.listenerUserIDs == ["reader"])
        #expect(service.handles[0].isCancelled)
    }

    @Test func theSameUserKeepsOneListener() async {
        await store.setUser("reader")
        await store.setUser("reader")

        #expect(service.listenerUserIDs == ["reader"])
    }

    @Test func aListenerThatRegistersAfterASignOutIsCancelled() async {
        service.duringRegistration = { [store] in await store.setUser(nil) }

        await store.setUser("reader")

        #expect(service.handles[0].isCancelled)
        #expect(store.listState == .signedOut)
    }

    // MARK: - Losing the confirmation

    private var friendsAndMine: [Question] {
        [
            question("other", source: .userCreated, createdBy: "friend"),
            question("own", source: .userCreated, createdBy: "reader"),
            question("app", source: .seeded, createdBy: "admin"),
        ]
    }

    @Test func otherPeopleWaitUntilTheStoreKnowsWhoIsReading() async {
        #expect(store.visible(friendsAndMine).map(\.id) == ["app"])

        await store.setUser(nil)

        #expect(store.visible(friendsAndMine).map(\.id) == ["other", "own", "app"])
    }

    @Test func aFailureAfterAConfirmedListHidesOtherPeopleUntilTheNextOne() async {
        await store.setUser("reader")
        service.emit([])

        service.emitFailure()
        #expect(store.visible(friendsAndMine).map(\.id) == ["own", "app"])
        #expect(store.needsRetry)

        await store.retry()
        #expect(store.visible(friendsAndMine).map(\.id) == ["own", "app"])

        service.emit([BlockedPerson(id: "friend", blockedAt: nil)])
        #expect(store.visible(friendsAndMine).map(\.id) == ["own", "app"])
        #expect(store.isBlockListPending == false)
    }

    /// A cached event also follows an unblock, so it gets the same time as a return to the app.
    @Test func aCacheEventAfterAConfirmedListGivesTheServerTimeBeforeHiding() async {
        await store.setUser("reader")
        service.emit([BlockedPerson(id: "author", blockedAt: nil)])

        service.emit([BlockedPerson(id: "friend", blockedAt: nil)], isConfirmed: false)

        #expect(store.visible(friendsAndMine).map(\.id) == ["own", "app"], "a person known as blocked is hidden")
        #expect(store.blockedPeople.map(\.id).sorted() == ["author", "friend"])
        #expect(store.isBlockListPending == false)

        await serverWait.end()
        #expect(store.isBlockListPending)
        #expect(store.needsRetry)
    }

    @Test func comingBackToTheAppKeepsTheListOnScreenWhileTheServerIsAsked() async {
        await store.setUser("reader")
        service.emit([])

        await store.revalidate()

        #expect(store.visible(friendsAndMine).map(\.id) == ["other", "own", "app"])
        #expect(service.listenerUserIDs == ["reader", "reader"])

        service.emit([], isConfirmed: false)
        service.emit([BlockedPerson(id: "friend", blockedAt: nil)])
        await serverWait.end()

        #expect(store.visible(friendsAndMine).map(\.id) == ["own", "app"])
        #expect(store.isBlockListPending == false, "an answer in time ends the wait")
    }

    @Test(arguments: [true, false])
    func comingBackWithoutAFreshAnswerHidesOtherPeople(listenerFails: Bool) async {
        await store.setUser("reader")
        service.emit([])
        await store.revalidate()

        if listenerFails {
            service.emitFailure()
        } else {
            await serverWait.end()
        }

        #expect(store.visible(friendsAndMine).map(\.id) == ["own", "app"])
        #expect(store.needsRetry)
    }

    private func question(_ id: String, source: QuestionSource, createdBy: String) -> Question {
        Question(id: id, text: "Question \(id)?", category: "Daily", source: source, createdBy: createdBy)
    }
}
