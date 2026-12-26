import XCTest
@testable import TTB

@MainActor
final class AuthModelTests: XCTestCase {
    func testSignUp_rejectsMismatchedPasswords() async {
        let (model, auth, usernameService, documentManager) = makeAuthModelForTesting()
        model.email = "user@example.com"
        model.password = "password"
        model.confirmPassword = "different"
        model.username = "tester"

        await model.signUp()

        XCTAssertTrue(model.errorState.isShowing)
        XCTAssertTrue(auth.createUserCalls.isEmpty)
        XCTAssertTrue(usernameService.claimCalls.isEmpty)
        XCTAssertTrue(documentManager.deletedUserIDs.isEmpty)
    }

    func testSignUp_rejectsInvalidEmail() async {
        let (model, auth, _, _) = makeAuthModelForTesting()
        model.email = "not-an-email"
        model.password = "password"
        model.confirmPassword = "password"
        model.username = "tester"

        await model.signUp()

        XCTAssertEqual(model.errorState.message, AuthModel.AuthError.invalidEmail.localizedDescription)
        XCTAssertTrue(auth.createUserCalls.isEmpty)
    }

    func testLink_rejectsEmptyFields() async {
        let (model, _, usernameService, _) = makeAuthModelForTesting()
        await model.linkAnonymousAccount(email: "", password: "", username: "")

        XCTAssertEqual(model.errorState.message, String(localized: "auth.error.fillAllFields"))
        XCTAssertTrue(usernameService.claimCalls.isEmpty)
    }

    func testSignUp_claimUsernameFailureDeletesAccount() async {
        let (model, auth, usernameService, documentManager) = makeAuthModelForTesting()
        usernameService.claimShouldFail = true
        model.email = "user@example.com"
        model.password = "password"
        model.confirmPassword = "password"
        model.username = "tester"

        await model.signUp()

        XCTAssertEqual(documentManager.deletedUserIDs, ["created-user"])
        XCTAssertTrue(documentManager.deleteUserCalled)
        XCTAssertEqual(model.authState, .signedOut)
        XCTAssertFalse(model.showMainView)
        XCTAssertTrue(model.errorState.isShowing)
        XCTAssertEqual(auth.createUserCalls.count, 1)
    }

    func testSignUp_successSetsAuthenticated() async {
        let (model, _, usernameService, _) = makeAuthModelForTesting()
        model.email = "user@example.com"
        model.password = "password"
        model.confirmPassword = "password"
        model.username = "tester"

        await model.signUp()

        XCTAssertEqual(model.authState, .authenticated)
        XCTAssertTrue(model.showMainView)
        XCTAssertEqual(model.email, "")
        XCTAssertEqual(usernameService.claimCalls.count, 1)
        XCTAssertEqual(usernameService.claimCalls.first?.isAnonymous, false)
    }

    func testLinkAnonymous_linkFailureReleasesUsername() async {
        let auth = MockAuthProvider()
        let mockUsernameService = MockUsernameService()
        let documentManager = MockUserDocumentManager()
        documentManager.profileSnapshotResult = UserProfileSnapshot(
            username: "guest",
            email: "guest@example.com",
            isAnonymous: true
        )
        let mockUser = MockAuthUser(uid: "anon-uid", isAnonymous: true, email: nil)
        mockUser.linkShouldFail = true
        auth.currentUserValue = mockUser

        let (model, _, usernameService, _) = makeAuthModelForTesting(
            auth: auth,
            usernameService: mockUsernameService,
            userDocumentManager: documentManager
        )

        await model.linkAnonymousAccount(
            email: "user@example.com",
            password: "password",
            username: "newuser"
        )

        XCTAssertEqual(usernameService.claimCalls.count, 1)
        XCTAssertEqual(usernameService.releaseCalls.count, 1)
        XCTAssertEqual(usernameService.releaseCalls.first?.username, "newuser")
        XCTAssertEqual(usernameService.releaseCalls.first?.restoreUsername, "guest")
        XCTAssertEqual(usernameService.releaseCalls.first?.restoreEmail, "guest@example.com")
        XCTAssertEqual(usernameService.releaseCalls.first?.restoreIsAnonymous, true)
        XCTAssertTrue(model.errorState.isShowing)
    }

    /// The first claim's answer is lost: the Guest must end with the placeholder and no held name.
    func testLinkAnonymous_firstClaimFailureReleasesAndRestoresTheGuest() async {
        let (model, usernameService, documentManager) = makeGuestUpgrade()
        documentManager.profileSnapshotResult = UserProfileSnapshot(
            username: "Guest User",
            email: "",
            isAnonymous: true
        )
        usernameService.failingClaimCalls = [1]

        await model.linkAnonymousAccount(email: "user@example.com", password: "password", username: "newuser")

        XCTAssertEqual(usernameService.releaseCalls.count, 1)
        XCTAssertEqual(usernameService.releaseCalls.first?.username, "newuser")
        XCTAssertEqual(usernameService.releaseCalls.first?.restoreUsername, "Guest User")
        XCTAssertEqual(usernameService.releaseCalls.first?.restoreIsAnonymous, true)
        XCTAssertTrue(model.errorState.isShowing)
    }

    /// A failed profile read must not start the upgrade: nothing could be restored afterwards.
    func testLinkAnonymous_profileReadFailureClaimsNothing() async {
        let (model, usernameService, documentManager) = makeGuestUpgrade()
        documentManager.profileSnapshotError = NSError(domain: "profile", code: 1)

        await model.linkAnonymousAccount(email: "user@example.com", password: "password", username: "newuser")

        XCTAssertTrue(usernameService.claimCalls.isEmpty)
        XCTAssertTrue(usernameService.releaseCalls.isEmpty)
        XCTAssertTrue(model.errorState.isShowing)
    }

    /// After a successful link the account is permanent: a failed token refresh must not release the name.
    func testLinkAnonymous_tokenRefreshFailureAfterLinkKeepsTheName() async {
        let (model, usernameService, _) = makeGuestUpgrade(refreshShouldFail: true)

        await model.linkAnonymousAccount(email: "user@example.com", password: "password", username: "newuser")

        XCTAssertTrue(usernameService.releaseCalls.isEmpty)
        XCTAssertEqual(usernameService.claimCalls.last?.isAnonymous, false)
        XCTAssertEqual(model.username, "")
    }

    func testLinkAnonymous_transientSecondClaimFailureAfterLinkKeepsTheNameAndRetriesOnce() async {
        let (model, usernameService, _) = makeGuestUpgrade()
        usernameService.claimError = UsernameServiceError.serviceUnavailable
        usernameService.failingClaimCalls = [2]

        await model.linkAnonymousAccount(email: "user@example.com", password: "password", username: "newuser")

        XCTAssertTrue(usernameService.releaseCalls.isEmpty)
        XCTAssertEqual(usernameService.claimCalls.count, 3)
        XCTAssertFalse(model.errorState.isShowing)
    }

    /// Both final claims fail for a passing reason: logged only, the account still holds the name.
    func testLinkAnonymous_bothFinalClaimsFailTransientlyShowsNothing() async {
        let (model, usernameService, _) = makeGuestUpgrade()
        usernameService.claimError = UsernameServiceError.serviceUnavailable
        usernameService.failingClaimCalls = [2, 3]

        await model.linkAnonymousAccount(email: "user@example.com", password: "password", username: "newuser")

        XCTAssertTrue(usernameService.releaseCalls.isEmpty)
        XCTAssertEqual(usernameService.claimCalls.count, 3)
        XCTAssertFalse(model.errorState.isShowing)
    }

    /// The name was taken while the app was suspended: the person must hear that the account exists
    /// and that a username is still to choose. Retrying cannot help, so the claim is not repeated.
    func testLinkAnonymous_nameTakenAfterLinkTellsThePersonToChooseOneInProfile() async {
        let (model, usernameService, _) = makeGuestUpgrade()
        usernameService.failingClaimCalls = [2, 3]

        await model.linkAnonymousAccount(email: "user@example.com", password: "password", username: "newuser")

        XCTAssertTrue(usernameService.releaseCalls.isEmpty)
        XCTAssertEqual(usernameService.claimCalls.count, 2)
        XCTAssertTrue(model.errorState.isShowing)
        XCTAssertEqual(model.errorState.message, String(localized: "auth.error.usernameLostAfterUpgrade"))
    }

    func testSignUp_claimFailureReleasesTheNameBeforeDeletingTheAccount() async {
        let (model, _, usernameService, documentManager) = makeAuthModelForTesting()
        usernameService.claimShouldFail = true
        model.email = "user@example.com"
        model.password = "password"
        model.confirmPassword = "password"
        model.username = "tester"

        await model.signUp()

        XCTAssertEqual(usernameService.releaseCalls.map(\.username), ["tester"])
        XCTAssertEqual(documentManager.deletedUserIDs, ["created-user"])
    }

    func testLinkAnonymous_successReportsAFinishedUpgrade() async {
        let (model, _, _) = makeGuestUpgrade()

        let finished = await model.linkAnonymousAccount(email: "user@example.com", password: "password", username: "newuser")

        XCTAssertTrue(finished)
        XCTAssertFalse(model.isUpgradeUnfinished)
    }

    func testLinkAnonymous_takenNameReportsNoUpgrade() async {
        let (model, usernameService, _) = makeGuestUpgrade()
        usernameService.failingClaimCalls = [1]

        let finished = await model.linkAnonymousAccount(email: "user@example.com", password: "password", username: "taken")

        XCTAssertFalse(finished)
        XCTAssertFalse(model.isUpgradeUnfinished)
    }

    /// E-mail linked, name lost: another name must finish the same account, without linking again.
    func testLinkAnonymous_secondNameFinishesTheLinkedAccount() async {
        let auth = MockAuthProvider()
        auth.currentUserValue = MockAuthUser(uid: "anon-uid", isAnonymous: true)
        let (model, _, usernameService, _) = makeAuthModelForTesting(auth: auth)
        usernameService.failingClaimCalls = [2]
        let first = await model.linkAnonymousAccount(email: "user@example.com", password: "password", username: "taken")
        // What Firebase Auth holds after the link.
        auth.currentUserValue = MockAuthUser(uid: "anon-uid", isAnonymous: false, email: "user@example.com")
        XCTAssertFalse(first)
        XCTAssertTrue(model.isUpgradeUnfinished)

        let second = await model.linkAnonymousAccount(email: "other@example.com", password: "password", username: "free")

        XCTAssertTrue(second)
        XCTAssertFalse(model.isUpgradeUnfinished)
        XCTAssertFalse(model.errorState.isShowing)
        XCTAssertEqual(usernameService.claimCalls.count, 3)
        XCTAssertEqual(usernameService.claimCalls.last?.username, "free")
        XCTAssertEqual(usernameService.claimCalls.last?.email, "user@example.com")
        XCTAssertEqual(usernameService.claimCalls.last?.isAnonymous, false)
        XCTAssertTrue(usernameService.releaseCalls.isEmpty)
    }

    /// No claim holds the second name yet, so a lost connection here is not a finished upgrade.
    func testLinkAnonymous_secondNameWithoutNetworkStaysUnfinished() async {
        let auth = MockAuthProvider()
        auth.currentUserValue = MockAuthUser(uid: "anon-uid", isAnonymous: true)
        let (model, _, usernameService, _) = makeAuthModelForTesting(auth: auth)
        usernameService.failingClaimCalls = [2]
        await model.linkAnonymousAccount(email: "user@example.com", password: "password", username: "taken")
        auth.currentUserValue = MockAuthUser(uid: "anon-uid", isAnonymous: false, email: "user@example.com")
        usernameService.claimError = UsernameServiceError.serviceUnavailable
        usernameService.failingClaimCalls = [3]

        let second = await model.linkAnonymousAccount(email: "user@example.com", password: "password", username: "free")

        XCTAssertFalse(second)
        XCTAssertTrue(model.isUpgradeUnfinished)
        XCTAssertTrue(model.errorState.isShowing)
    }

    private func makeGuestUpgrade(
        refreshShouldFail: Bool = false
    ) -> (AuthModel, MockUsernameService, MockUserDocumentManager) {
        let auth = MockAuthProvider()
        let mockUser = MockAuthUser(uid: "anon-uid", isAnonymous: true, email: nil)
        mockUser.refreshShouldFail = refreshShouldFail
        auth.currentUserValue = mockUser
        let (model, _, usernameService, documentManager) = makeAuthModelForTesting(auth: auth)
        return (model, usernameService, documentManager)
    }

    func testLinkAnonymous_successClaimsTwice() async {
        let auth = MockAuthProvider()
        auth.currentUserValue = MockAuthUser(uid: "anon-uid", isAnonymous: true, email: nil)
        let (model, _, usernameService, _) = makeAuthModelForTesting(auth: auth)

        await model.linkAnonymousAccount(
            email: "user@example.com",
            password: "password",
            username: "newuser"
        )

        XCTAssertEqual(usernameService.claimCalls.count, 2)
        XCTAssertEqual(usernameService.claimCalls[0].isAnonymous, true)
        XCTAssertEqual(usernameService.claimCalls[1].isAnonymous, false)
        XCTAssertEqual(model.username, "")
        XCTAssertFalse(model.errorState.isShowing)
    }

    func testLinkAnonymous_noCurrentUserReturnsEarly() async {
        let (model, _, usernameService, _) = makeAuthModelForTesting()

        await model.linkAnonymousAccount(
            email: "user@example.com",
            password: "password",
            username: "newuser"
        )

        XCTAssertTrue(usernameService.claimCalls.isEmpty)
        XCTAssertFalse(model.isLoading)
        XCTAssertEqual(
            model.errorState.message,
            AuthModel.AuthError.userNotFound.localizedDescription
        )
    }

    func testSignIn_usernameResolvesEmail() async {
        let (model, auth, usernameService, _) = makeAuthModelForTesting()
        model.identifier = "tester"
        model.password = "password"

        await model.signIn()

        XCTAssertEqual(usernameService.resolveEmailCalls, ["tester"])
        XCTAssertEqual(auth.signInCalls.count, 1)
        XCTAssertEqual(auth.signInCalls.first?.email, "resolved@example.com")
    }

    func testSignIn_emailUsesDirectSignIn() async {
        let (model, auth, usernameService, _) = makeAuthModelForTesting()
        model.identifier = "user@example.com"
        model.password = "password"

        await model.signIn()

        XCTAssertTrue(usernameService.resolveEmailCalls.isEmpty)
        XCTAssertEqual(auth.signInCalls.count, 1)
        XCTAssertEqual(auth.signInCalls.first?.email, "user@example.com")
    }

    func testGuestSignIn_ensuresUserDocumentOnce() async {
        let auth = MockAuthProvider()
        let documentManager = MockUserDocumentManager()
        let (model, _, _, _) = makeAuthModelForTesting(
            auth: auth,
            userDocumentManager: documentManager,
            registersAuthListener: true
        )

        await model.signInAnonymously()
        auth.emitAuthState(MockAuthUser(uid: "anon-user", isAnonymous: true))
        await waitForAuthState(.authenticated, on: model)
        await model.waitForAuthStateTasksToFinishForTesting()

        XCTAssertEqual(documentManager.ensuredUserIDs, ["anon-user"])
    }

    func testAuthListenerIgnoresStaleBootstrapAfterSignOut() async {
        let auth = MockAuthProvider()
        let documentManager = MockUserDocumentManager()
        documentManager.blockEnsure(for: "user-a")
        let (model, _, _, _) = makeAuthModelForTesting(
            auth: auth,
            userDocumentManager: documentManager,
            registersAuthListener: true
        )

        auth.emitAuthState(MockAuthUser(uid: "user-a"))
        await documentManager.waitUntilEnsureStarts(for: "user-a")

        auth.emitAuthState(nil)
        await waitForAuthState(.signedOut, on: model)

        documentManager.resumeEnsure(for: "user-a")
        await model.waitForAuthStateTasksToFinishForTesting()

        XCTAssertEqual(model.authState, .signedOut)
    }

    func testAuthListenerIgnoresStaleBootstrapAfterSwitchingUsers() async {
        let auth = MockAuthProvider()
        let documentManager = MockUserDocumentManager()
        documentManager.blockEnsure(for: "user-a")
        let (model, _, _, _) = makeAuthModelForTesting(
            auth: auth,
            userDocumentManager: documentManager,
            registersAuthListener: true
        )

        auth.emitAuthState(MockAuthUser(uid: "user-a"))
        await documentManager.waitUntilEnsureStarts(for: "user-a")

        auth.emitAuthState(MockAuthUser(uid: "user-b"))
        await waitForAuthState(.authenticated, on: model)
        XCTAssertEqual(auth.currentUser?.uid, "user-b")

        documentManager.resumeEnsure(for: "user-a")
        await model.waitForAuthStateTasksToFinishForTesting()

        XCTAssertEqual(model.authState, .authenticated)
        XCTAssertEqual(auth.currentUser?.uid, "user-b")
    }

    func testDeleteAccount_setsDeletingFlag() async {
        let deletion = MockAccountDeletionPerforming()
        let (model, _, _, _) = makeAuthModelForTesting(accountDeletionService: deletion)
        model.showMainView = true

        await model.deleteAccount(password: "secret")

        let deleteCalls = await deletion.deleteCalls
        XCTAssertEqual(deleteCalls, 1)
        XCTAssertFalse(model.showMainView)
    }

    func testDeleteAccount_ignoresDuplicateTap() async {
        let deletion = MockAccountDeletionPerforming()
        await deletion.setBlocksUntilResume(true)
        let (model, _, _, _) = makeAuthModelForTesting(accountDeletionService: deletion)

        let first = Task { await model.deleteAccount(password: "secret") }
        await deletion.waitUntilDeletionStarts()
        await model.deleteAccount(password: "secret")
        await deletion.resumePendingDeletion()
        await first.value

        let deleteCalls = await deletion.deleteCalls
        XCTAssertEqual(deleteCalls, 1)
    }

    private func waitForAuthState(_ state: AuthModel.AuthState, on model: AuthModel) async {
        for _ in 0..<100 {
            if model.authState == state {
                return
            }
            await Task.yield()
        }

        XCTFail("Timed out waiting for auth state \(state)")
    }
}
