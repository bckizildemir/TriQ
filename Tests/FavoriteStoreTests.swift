import XCTest
@testable import TTB

/// Every rule the three view-local resolvers and two override engines used to encode, asserted
/// through the one interface that replaces them. None of this needed Firebase before; none of it
/// was reachable either.
@MainActor
final class FavoriteStoreTests: XCTestCase {

    // MARK: - The precedence ladder

    func testAccountStateFallsBackToTheQuestionSeedBeforeAnySnapshot() async {
        let (store, _, _) = makeStore()
        await store.setIdentity(.account(userId: "user-1"))

        XCTAssertTrue(store.state(of: question("q1", isFavorite: true)))
        XCTAssertFalse(store.state(of: question("q2", isFavorite: false)))
    }

    func testSnapshotMembershipOverridesTheQuestionSeed() async {
        let (store, service, _) = makeStore()
        await store.setIdentity(.account(userId: "user-1"))

        service.emit([question("q2")])

        // The seed said q1 was a favorite and q2 was not; the snapshot disagrees and wins.
        XCTAssertFalse(store.state(of: question("q1", isFavorite: true)))
        XCTAssertTrue(store.state(of: question("q2", isFavorite: false)))
    }

    func testPendingWriteOverridesTheSnapshot() async {
        let (store, service, _) = makeStore()
        await store.setIdentity(.account(userId: "user-1"))
        let favorited = question("q1")
        service.emit([favorited])

        let outcome = await store.toggle(favorited)

        XCTAssertEqual(outcome, .removed)
        XCTAssertFalse(store.state(of: favorited))
        XCTAssertTrue(store.favorites.isEmpty)
    }

    // MARK: - Blocking a person

    func testBlockingAPersonFreesTheirPlacesInAGuestsFavorites() async {
        let theirs = Question(id: "theirs", text: "?", category: "Daily", source: .userCreated, createdBy: "author")
        let other = Question(id: "other", text: "?", category: "Daily", source: .userCreated, createdBy: "friend")
        // The app's own question, added by the same person as an admin, is not theirs.
        let seeded = Question(id: "seeded", text: "?", category: "Daily", source: .seeded, createdBy: "author")
        let (store, _, guests) = makeStore(corpus: [theirs, other, seeded])
        await store.setIdentity(.guest(userId: "guest-1"))
        for question in [theirs, other, seeded] {
            await store.toggle(question)
        }

        await store.removeFavorites(writtenBy: "author", for: "guest-1")

        XCTAssertEqual(guests.guestFavorites, ["other", "seeded"])
        XCTAssertEqual(store.favorites.map(\.id), ["other", "seeded"])
    }

    func testBlockingAPersonTakesTheirQuestionsOffAnAccountsFavorites() async {
        let theirs = Question(id: "theirs", text: "?", category: "Daily", source: .userCreated, createdBy: "author")
        let other = Question(id: "other", text: "?", category: "Daily", source: .userCreated, createdBy: "friend")
        let (store, service, _) = makeStore()
        await store.setIdentity(.account(userId: "user-1"))
        service.emit([theirs, other])

        await store.removeFavorites(writtenBy: "author", for: "user-1")

        // Never a toggle: it would add the star when another device already took it off.
        XCTAssertTrue(service.toggleCalls.isEmpty)
        XCTAssertEqual(service.removeCalls.map(\.questionId), ["theirs"])
        XCTAssertEqual(service.removeCalls.map(\.userId), ["user-1"])
        XCTAssertEqual(store.favorites.map(\.id), ["other"])
    }

    /// The block was slow, and somebody else is signed in when it is done.
    func testALateBlockLeavesTheNextAccountsFavoritesAlone() async {
        let theirs = Question(id: "theirs", text: "?", category: "Daily", source: .userCreated, createdBy: "author")
        let (store, service, _) = makeStore()
        await store.setIdentity(.account(userId: "user-2"))
        service.emit([theirs])

        await store.removeFavorites(writtenBy: "author", for: "user-1")

        XCTAssertTrue(service.toggleCalls.isEmpty)
        XCTAssertTrue(service.removeCalls.isEmpty)
        XCTAssertEqual(store.favorites.map(\.id), ["theirs"])
    }

    func testAnAccountChangeStopsTheRemovalHalfway() async {
        let first = Question(id: "first", text: "?", category: "Daily", source: .userCreated, createdBy: "author")
        let second = Question(id: "second", text: "?", category: "Daily", source: .userCreated, createdBy: "author")
        let (store, service, _) = makeStore()
        await store.setIdentity(.account(userId: "user-1"))
        service.emit([first, second])
        service.duringRemove = {
            await store.setIdentity(.account(userId: "user-2"))
            service.emit([first, second])
        }

        await store.removeFavorites(writtenBy: "author", for: "user-1")

        XCTAssertEqual(service.removeCalls.map(\.userId), ["user-1"])
        XCTAssertTrue(service.toggleCalls.isEmpty)
        XCTAssertEqual(store.favorites.count, 2)
    }

    func testARefusedRemovalPutsTheStarBack() async {
        let theirs = Question(id: "theirs", text: "?", category: "Daily", source: .userCreated, createdBy: "author")
        let (store, service, _) = makeStore()
        await store.setIdentity(.account(userId: "user-1"))
        service.emit([theirs])
        service.removeError = FakeFavoriteServiceError.unavailable

        await store.removeFavorites(writtenBy: "author", for: "user-1")

        XCTAssertEqual(service.removeCalls.map(\.questionId), ["theirs"])
        XCTAssertEqual(store.favorites.map(\.id), ["theirs"])
    }

    // MARK: - Optimism, reconciliation, rollback

    func testToggleAddsOptimisticallyAndPublishesTheQuestion() async {
        let (store, service, _) = makeStore()
        await store.setIdentity(.account(userId: "user-1"))
        service.emit([])
        let target = question("q1")

        let outcome = await store.toggle(target)

        XCTAssertEqual(outcome, .added)
        XCTAssertTrue(store.state(of: target))
        XCTAssertEqual(store.favorites.map(\.id), ["q1"])
        XCTAssertEqual(service.toggleCalls.map(\.questionId), ["q1"])
        XCTAssertEqual(service.toggleCalls.first?.currentState, false)
    }

    func testSnapshotConfirmingAPendingWriteClearsIt() async {
        let (store, service, _) = makeStore()
        await store.setIdentity(.account(userId: "user-1"))
        service.emit([])
        let target = question("q1")
        await store.toggle(target)

        service.emit([target])

        // Still a favorite, now because the backend says so rather than because of the override.
        XCTAssertTrue(store.state(of: target))
        // A stale seed must not resurface once the override is gone.
        XCTAssertTrue(store.state(of: question("q1", isFavorite: false)))
        XCTAssertEqual(store.favorites.map(\.id), ["q1"])
    }

    func testBackendSettlingOnTheOppositeStateCorrectsTheOptimisticGuess() async {
        let (store, service, _) = makeStore()
        await store.setIdentity(.account(userId: "user-1"))
        service.emit([])
        service.toggleResult = .success(false)
        let target = question("q1")

        let outcome = await store.toggle(target)

        XCTAssertEqual(outcome, .removed)
        XCTAssertFalse(store.state(of: target))
        XCTAssertTrue(store.favorites.isEmpty)
    }

    func testFailedToggleRollsBackAndReportsTheError() async {
        let (store, service, _) = makeStore()
        await store.setIdentity(.account(userId: "user-1"))
        let existing = question("q1")
        service.emit([existing])
        service.toggleResult = .failure(FakeFavoriteServiceError.unavailable)

        let outcome = await store.toggle(existing)

        XCTAssertEqual(outcome, .failed)
        XCTAssertTrue(store.state(of: existing), "the optimistic removal should be rolled back")
        XCTAssertEqual(store.favorites.map(\.id), ["q1"])
        XCTAssertEqual(store.error, FakeFavoriteServiceError.unavailable.localizedDescription)
    }

    func testSnapshotFailureIsReportedWithoutDroppingKnownFavorites() async {
        let (store, service, _) = makeStore()
        await store.setIdentity(.account(userId: "user-1"))
        service.emit([question("q1")])

        service.emitFailure(FakeFavoriteServiceError.unavailable)

        XCTAssertEqual(store.error, FakeFavoriteServiceError.unavailable.localizedDescription)
        XCTAssertEqual(store.favorites.map(\.id), ["q1"])
    }

    // MARK: - Ordering

    func testAccountFavoritesAreNewestFirst() async {
        let (store, service, _) = makeStore()
        await store.setIdentity(.account(userId: "user-1"))

        service.emit([
            question("older", createdAt: Date(timeIntervalSince1970: 100)),
            question("newest", createdAt: Date(timeIntervalSince1970: 300)),
            question("middle", createdAt: Date(timeIntervalSince1970: 200)),
        ])

        XCTAssertEqual(store.favorites.map(\.id), ["newest", "middle", "older"])
    }

    func testGuestFavoritesKeepTheOrderTheyWereSavedIn() async {
        let corpus = [question("q3"), question("q1"), question("q2")]
        let (store, _, guest) = makeStore(corpus: corpus)
        await store.setIdentity(.guest(userId: "guest-1"))

        await store.toggle(question("q2"))
        await store.toggle(question("q3"))
        await store.toggle(question("q1"))

        XCTAssertEqual(guest.guestFavorites, ["q2", "q3", "q1"])
        XCTAssertEqual(store.favorites.map(\.id), ["q2", "q3", "q1"])
    }

    // MARK: - Guest rules

    func testGuestStateAndToggleComeFromTheGuestStore() async {
        let (store, service, guest) = makeStore(corpus: [question("q1")])
        await store.setIdentity(.guest(userId: "guest-1"))
        let target = question("q1")

        XCTAssertFalse(store.state(of: target))

        let addOutcome = await store.toggle(target)
        XCTAssertEqual(addOutcome, .added)
        XCTAssertTrue(store.state(of: target))
        XCTAssertEqual(guest.guestFavorites, ["q1"])

        let removeOutcome = await store.toggle(target)
        XCTAssertEqual(removeOutcome, .removed)
        XCTAssertFalse(store.state(of: target))
        XCTAssertTrue(store.favorites.isEmpty)
        XCTAssertTrue(service.toggleCalls.isEmpty, "a guest favorite must not reach the backend")
    }

    func testGuestAddLandingOnTheCapReportsItWasSavedAtTheLimit() async {
        let (store, _, guest) = makeStore()
        await store.setIdentity(.guest(userId: "guest-1"))

        var lastOutcome: FavoriteToggleOutcome?
        for index in 0..<GuestFavoriteModel.maxGuestFavorites {
            lastOutcome = await store.toggle(question("q\(index)"))
        }

        // The add that reaches the cap both saves the favorite and signals the cap, so a single
        // returned outcome is enough to raise the signup prompt — no second source of truth.
        XCTAssertEqual(lastOutcome, .guestLimitReached)
        XCTAssertEqual(guest.guestFavorites.count, GuestFavoriteModel.maxGuestFavorites)
    }

    func testGuestToggleBlockedByTheCapReportsTheLimitAndSavesNothing() async {
        let (store, _, guest) = makeStore()
        await store.setIdentity(.guest(userId: "guest-1"))
        for index in 0..<GuestFavoriteModel.maxGuestFavorites {
            await store.toggle(question("q\(index)"))
        }

        let outcome = await store.toggle(question("one-too-many"))

        XCTAssertEqual(outcome, .guestLimitReached)
        XCTAssertEqual(guest.guestFavorites.count, GuestFavoriteModel.maxGuestFavorites)
        XCTAssertFalse(guest.guestFavorites.contains("one-too-many"))
    }

    func testGuestSeedIsIgnored() async {
        let (store, _, _) = makeStore()
        await store.setIdentity(.guest(userId: "guest-1"))

        // A question decoded while somebody else was signed in must not read as this guest's.
        XCTAssertFalse(store.state(of: question("q1", isFavorite: true)))
    }

    // MARK: - Signed out

    func testSignedOutFallsBackToTheSeedAndRefusesWrites() async {
        let (store, service, _) = makeStore()

        XCTAssertTrue(store.state(of: question("q1", isFavorite: true)))

        let outcome = await store.toggle(question("q1"))
        XCTAssertEqual(outcome, .failed)
        XCTAssertEqual(store.error, FavoriteStoreError.notSignedIn.localizedDescription)
        XCTAssertTrue(store.favorites.isEmpty)
        XCTAssertTrue(service.toggleCalls.isEmpty)
    }

    // MARK: - Identity changes

    func testChangingIdentityCancelsTheListenerAndDropsPendingState() async {
        let (store, service, _) = makeStore()
        await store.setIdentity(.account(userId: "user-1"))
        service.emit([])
        let target = question("q1")
        await store.toggle(target)
        XCTAssertTrue(store.state(of: target))

        await store.setIdentity(.account(userId: "user-2"))

        XCTAssertEqual(service.handles.count, 2)
        XCTAssertTrue(service.handles[0].isCancelled, "the previous user's listener must be removed")
        XCTAssertFalse(service.handles[1].isCancelled)
        XCTAssertEqual(service.listenerUserIDs, ["user-1", "user-2"])
        XCTAssertTrue(store.favorites.isEmpty)
        // The pending write belonged to user-1, so its state must not survive the switch.
        XCTAssertFalse(store.state(of: question("q1", isFavorite: false)))
    }

    func testSnapshotFromAPreviousUserIsIgnored() async {
        let (store, service, _) = makeStore()
        await store.setIdentity(.account(userId: "user-1"))
        let previousUserListener = service.currentListener()
        await store.setIdentity(.account(userId: "user-2"))

        previousUserListener(.success([question("leaked")]))

        XCTAssertTrue(store.favorites.isEmpty)
        XCTAssertFalse(store.state(of: question("leaked", isFavorite: false)))
    }

    /// The sign-out and delete dialogs tell a guest that the favorites are lost for good. Kept ids
    /// would migrate into the account of whoever signs in next on this device.
    func testGuestLeavingClearsTheFavoritesOnTheDevice() async {
        let (store, _, guest) = makeStore(corpus: [question("q1")])
        await store.setIdentity(.guest(userId: "guest-1"))
        await store.toggle(question("q1"))

        await store.setIdentity(.signedOut)

        XCTAssertTrue(guest.guestFavorites.isEmpty)
        XCTAssertTrue(store.favorites.isEmpty)
    }

    func testGuestBecomingAnAccountKeepsTheFavoritesForMigration() async {
        let (store, _, guest) = makeStore(corpus: [question("q1")])
        await store.setIdentity(.guest(userId: "guest-1"))
        await store.toggle(question("q1"))

        await store.setIdentity(.account(userId: "guest-1"))

        XCTAssertEqual(guest.guestFavorites, ["q1"])
    }

    func testAnonymousIdentityCarriesTheGuestUID() {
        XCTAssertEqual(
            FavoriteIdentity.resolved(isAuthenticated: true, isAnonymous: true, userId: "guest-1"),
            .guest(userId: "guest-1")
        )
    }

    func testADifferentAccountDoesNotReceiveTheGuestFavorites() async {
        let (store, service, guest) = makeStore(corpus: [question("q1")])
        await store.setIdentity(.guest(userId: "guest-1"))
        await store.toggle(question("q1"))

        await store.setIdentity(.account(userId: "user-2"))
        await store.migrateGuestFavorites(to: "user-2")

        XCTAssertTrue(guest.guestFavorites.isEmpty)
        XCTAssertTrue(service.addFavoritesCalls.isEmpty)
    }

    func testUnownedFavoritesAreDiscardedWhenAGuestSignsIn() async {
        let storage = UserDefaults(suiteName: "FavoriteStoreTests.unowned.\(UUID().uuidString)")!
        storage.set(["q1"], forKey: GuestFavoriteModel.defaultFavoritesKey)
        let guest = GuestFavoriteModel(storage: storage)
        let store = FavoriteStore(
            service: FakeFavoriteService(),
            guestFavorites: guest,
            resolveQuestions: { ids in ids.map { self.question($0) } }
        )

        await store.setIdentity(.guest(userId: "guest-1"))

        XCTAssertTrue(guest.guestFavorites.isEmpty)
        XCTAssertTrue(store.favorites.isEmpty)
    }

    func testLaunchSignedOutDoesNotDiscardAnOwnedGuestList() async {
        let suite = "FavoriteStoreTests.launch.\(UUID().uuidString)"
        let storage = UserDefaults(suiteName: suite)!
        storage.removePersistentDomain(forName: suite)
        storage.set("guest-1", forKey: GuestFavoriteModel.defaultOwnerKey)
        storage.set(["q1"], forKey: GuestFavoriteModel.defaultFavoritesKey)

        let guest = GuestFavoriteModel(storage: storage)
        let store = FavoriteStore(
            service: FakeFavoriteService(),
            guestFavorites: guest,
            resolveQuestions: { ids in ids.map { self.question($0) } }
        )

        await store.setIdentity(.signedOut)
        XCTAssertEqual(guest.guestFavorites, ["q1"])

        await store.setIdentity(.guest(userId: "guest-1"))
        XCTAssertEqual(guest.guestFavorites, ["q1"])
        XCTAssertEqual(store.favorites.map(\.id), ["q1"])
    }

    func testSameGuestUpgradeKeepsFavoritesAfterRestart() async {
        let suite = "FavoriteStoreTests.restart.\(UUID().uuidString)"
        let storage = UserDefaults(suiteName: suite)!
        storage.removePersistentDomain(forName: suite)

        let firstGuest = GuestFavoriteModel(storage: storage)
        let firstStore = FavoriteStore(
            service: FakeFavoriteService(),
            guestFavorites: firstGuest,
            resolveQuestions: { ids in ids.map { self.question($0) } }
        )
        await firstStore.setIdentity(.guest(userId: "guest-1"))
        await firstStore.toggle(question("q1"))

        let restartedGuest = GuestFavoriteModel(storage: storage)
        let service = FakeFavoriteService()
        let restartedStore = FavoriteStore(
            service: service,
            guestFavorites: restartedGuest,
            resolveQuestions: { ids in ids.map { self.question($0) } }
        )
        // Launch starts signed out while auth is still checking. That must not wipe an owned list.
        await restartedStore.setIdentity(.signedOut)
        XCTAssertEqual(restartedGuest.guestFavorites, ["q1"])

        await restartedStore.setIdentity(.account(userId: "guest-1"))

        XCTAssertEqual(restartedGuest.guestFavorites, ["q1"])

        await restartedStore.migrateGuestFavorites(to: "guest-1")

        XCTAssertEqual(service.addFavoritesCalls, [["q1"]])
        XCTAssertTrue(restartedGuest.guestFavorites.isEmpty)
    }

    // MARK: - Migration

    func testMigrationSendsGuestIDsAndClearsThemOnSuccess() async {
        let (store, service, guest) = makeStore(corpus: [question("q1"), question("q2")])
        await store.setIdentity(.guest(userId: "guest-1"))
        await store.toggle(question("q1"))
        await store.toggle(question("q2"))

        await store.migrateGuestFavorites(to: "guest-1")

        XCTAssertEqual(service.addFavoritesCalls, [["q1", "q2"]])
        XCTAssertTrue(guest.guestFavorites.isEmpty)
        XCTAssertNotNil(guest.migrationSuccessMessage)
    }

    /// The data-loss bug this guards against: a migration the server only partly accepts must not
    /// clear ids it never confirmed. See the Guest Favorite entry in `GLOSSARY.md`.
    func testMigrationRetainsOnlyTheIdsTheServerReportedUnavailable() async {
        let (store, service, guest) = makeStore(corpus: [question("q1"), question("q2"), question("q3")])
        await store.setIdentity(.guest(userId: "guest-1"))
        await store.toggle(question("q1"))
        await store.toggle(question("q2"))
        await store.toggle(question("q3"))
        service.addFavoritesUnavailableIDs = ["q2"]

        await store.migrateGuestFavorites(to: "guest-1")

        XCTAssertEqual(guest.guestFavorites, ["q2"])
        XCTAssertNotNil(guest.migrationSuccessMessage)
    }

    func testFailedMigrationKeepsGuestFavoritesForARetry() async {
        let (store, service, guest) = makeStore(corpus: [question("q1")])
        await store.setIdentity(.guest(userId: "guest-1"))
        await store.toggle(question("q1"))
        service.addFavoritesError = FakeFavoriteServiceError.unavailable

        await store.migrateGuestFavorites(to: "guest-1")

        XCTAssertEqual(guest.guestFavorites, ["q1"])
        XCTAssertNil(guest.migrationSuccessMessage)

        // The retry succeeds and is the same call, because the write is idempotent.
        service.addFavoritesError = nil
        await store.migrateGuestFavorites(to: "guest-1")
        XCTAssertEqual(service.addFavoritesCalls, [["q1"], ["q1"]])
        XCTAssertTrue(guest.guestFavorites.isEmpty)
    }

    func testMigrationWithNothingToMoveDoesNotCallTheBackend() async {
        let (store, service, _) = makeStore()
        await store.setIdentity(.guest(userId: "guest-1"))

        await store.migrateGuestFavorites(to: "guest-1")
        await store.migrateGuestFavorites(to: "")

        XCTAssertTrue(service.addFavoritesCalls.isEmpty)
    }

    // MARK: - A reply that comes late

    /// Account A uploads, signs out, and guest B stars a question before the reply arrives.
    func testALateMigrationReplyLeavesTheNextGuestsStarAlsoAfterARestart() async throws {
        let suite = "FavoriteStoreTests.late.\(UUID().uuidString)"
        let storage = try XCTUnwrap(UserDefaults(suiteName: suite))
        let service = FakeFavoriteService()
        let guest = GuestFavoriteModel(storage: storage)
        let store = FavoriteStore(
            service: service,
            guestFavorites: guest,
            resolveQuestions: { ids in ids.map { self.question($0) } }
        )
        await store.setIdentity(.guest(userId: "user-a"))
        await store.toggle(question("q1"))
        await store.setIdentity(.account(userId: "user-a"))
        service.duringAddFavorites = {
            await store.setIdentity(.signedOut)
            await store.setIdentity(.guest(userId: "guest-b"))
            await store.toggle(self.question("q2"))
        }

        await store.migrateGuestFavorites(to: "user-a")

        XCTAssertEqual(guest.guestFavorites, ["q2"])
        XCTAssertNil(guest.migrationSuccessMessage)
        XCTAssertEqual(GuestFavoriteModel(storage: storage).guestFavorites, ["q2"])
    }

    func testAStarAddedDuringMigrationStaysForTheNextOne() async {
        let (store, service, guest) = makeStore()
        await store.setIdentity(.guest(userId: "user-a"))
        await store.toggle(question("q1"))
        await store.setIdentity(.account(userId: "user-a"))
        service.duringAddFavorites = { guest.addFavorite(questionId: "q2") }

        await store.migrateGuestFavorites(to: "user-a")

        XCTAssertEqual(guest.guestFavorites, ["q2"])
    }

    func testAListenerThatArrivesAfterASignOutAndBackIsCancelled() async {
        let (store, service, _) = makeStore()
        service.duringListen = {
            await store.setIdentity(.signedOut)
            await store.setIdentity(.account(userId: "user-a"))
        }

        await store.setIdentity(.account(userId: "user-a"))

        XCTAssertEqual(service.handles.map(\.isCancelled), [true, false])
    }

    func testAToggleReplyFromBeforeASignOutIsNotApplied() async {
        let (store, service, _) = makeStore()
        await store.setIdentity(.account(userId: "user-a"))
        service.toggleResult = .success(true)
        service.duringToggle = {
            await store.setIdentity(.signedOut)
            await store.setIdentity(.account(userId: "user-a"))
        }

        let outcome = await store.toggle(question("q1", isFavorite: true))

        XCTAssertEqual(outcome, .failed)
        XCTAssertTrue(store.favorites.isEmpty)
    }

    // MARK: - Helpers

    private func makeStore(
        corpus: [Question] = []
    ) -> (FavoriteStore, FakeFavoriteService, GuestFavoriteModel) {
        let service = FakeFavoriteService()
        let guest = GuestFavoriteModel(
            storage: UserDefaults(suiteName: "FavoriteStoreTests.\(UUID().uuidString)")!
        )
        let questionsByID = Dictionary(uniqueKeysWithValues: corpus.map { ($0.id, $0) })
        let store = FavoriteStore(
            service: service,
            guestFavorites: guest,
            resolveQuestions: { ids in ids.compactMap { questionsByID[$0] } }
        )
        return (store, service, guest)
    }

    private func question(
        _ id: String,
        isFavorite: Bool = false,
        createdAt: Date = Date(timeIntervalSince1970: 0)
    ) -> Question {
        Question(
            id: id,
            text: "Question \(id)?",
            category: "Daily",
            isFavorite: isFavorite,
            createdAt: createdAt
        )
    }
}
