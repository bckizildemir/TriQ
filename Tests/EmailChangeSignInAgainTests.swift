import Foundation
import Testing
import UIKit
@testable import TTB

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct EmailChangeSignInAgainTests {
    private let marker = EmailChangeMarker.isolated()
    private let requester = MockAuthUser(uid: "user-1", email: "old@example.com")

    private func makeModel(
        signedIn user: MockAuthUser? = nil,
        userDocumentManager: MockUserDocumentManager? = nil,
        accountDeletionService: MockAccountDeletionPerforming = MockAccountDeletionPerforming(),
        marker: EmailChangeMarker? = nil
    ) async -> (AuthModel, MockAuthProvider) {
        let auth = MockAuthProvider()
        let (model, _, _, _) = makeAuthModelForTesting(
            auth: auth,
            userDocumentManager: userDocumentManager,
            accountDeletionService: accountDeletionService,
            registersAuthListener: true,
            emailChangeMarker: marker ?? self.marker
        )
        if let user {
            await signIn(user, on: model, auth)
        }
        return (model, auth)
    }

    private func signIn(_ user: MockAuthUser, on model: AuthModel, _ auth: MockAuthProvider) async {
        auth.emitAuthState(user)
        await model.reach(.authenticated)
    }

    private func endSession(on model: AuthModel, _ auth: MockAuthProvider) async {
        auth.emitAuthState(nil)
        await model.reach(.signedOut)
    }

    private func requestChange(
        by user: MockAuthUser? = nil,
        to email: String = "new@example.com",
        sendError: (any Error)? = nil
    ) async {
        let changer = FakeProfileEmailChanger(signedInUserId: (user ?? requester).uid)
        changer.update { $0.sendError = sendError }
        await EmailChangeStore(changer: changer, marker: marker)
            .requestChange(to: email, password: "secret", currentEmail: "old@example.com")
    }

    @Test func aSessionThatEndsAfterARequestedChangeAsksForANewSignIn() async {
        let (model, auth) = await makeModel(signedIn: requester)
        await requestChange()

        await endSession(on: model, auth)

        #expect(model.asksToSignInAfterEmailChange)
    }

    @Test func theNoticeIsStillThereAfterARelaunch() async {
        let suite = UUID().uuidString
        let first = EmailChangeMarker.stored(in: suite)
        let (model, auth) = await makeModel(signedIn: requester, marker: first)
        first.request("new@example.com", by: requester.uid, session: first.sessionID)
        await endSession(on: model, auth)

        let (relaunched, newAuth) = await makeModel(marker: .stored(in: suite))
        await endSession(on: relaunched, newAuth)

        #expect(relaunched.asksToSignInAfterEmailChange)
    }

    @Test func theNoticeShowsWhenTheSessionEndedWhileTheAppWasClosed() async {
        _ = await makeModel(signedIn: requester)
        await requestChange()

        let (relaunched, newAuth) = await makeModel()
        await endSession(on: relaunched, newAuth)

        #expect(relaunched.asksToSignInAfterEmailChange)
    }

    @Test func aRelaunchWithTheOldSessionStillRemembersTheRequest() async {
        await requestChange()
        let (model, auth) = await makeModel(signedIn: requester)
        #expect(model.asksToSignInAfterEmailChange == false)

        await endSession(on: model, auth)

        #expect(model.asksToSignInAfterEmailChange)
    }

    @Test func signingInHidesTheNotice() async {
        let (model, auth) = await makeModel(signedIn: requester)
        await requestChange()
        await endSession(on: model, auth)
        #expect(model.asksToSignInAfterEmailChange)

        await signIn(requester, on: model, auth)

        #expect(model.asksToSignInAfterEmailChange == false)
    }

    @Test func aSessionThatEndsWithoutARequestShowsNoNotice() async {
        let (model, auth) = await makeModel(signedIn: requester)

        await endSession(on: model, auth)

        #expect(model.asksToSignInAfterEmailChange == false)
    }

    @Test func aRequestThatFailedShowsNoNotice() async {
        await requestChange(sendError: URLError(.notConnectedToInternet))
        let (model, auth) = await makeModel(signedIn: requester)

        await endSession(on: model, auth)

        #expect(model.asksToSignInAfterEmailChange == false)
    }

    @Test func signingOutByHandShowsNoNoticeAlsoAfterARelaunch() async {
        let (model, auth) = await makeModel(signedIn: requester)
        await requestChange()

        await model.signOut()
        await endSession(on: model, auth)
        #expect(model.asksToSignInAfterEmailChange == false)

        let (relaunched, newAuth) = await makeModel()
        await endSession(on: relaunched, newAuth)
        #expect(relaunched.asksToSignInAfterEmailChange == false)
    }

    @Test func openingTheLinkAfterSigningOutAndInAgainStillExplainsTheEndedSession() async {
        let (model, auth) = await makeModel(signedIn: requester)
        await requestChange()
        await model.signOut()
        await endSession(on: model, auth)
        await signIn(requester, on: model, auth)

        await endSession(on: model, auth)

        #expect(model.asksToSignInAfterEmailChange)
    }

    @Test func anotherAccountNeverSeesTheRequestersNotice() async {
        await requestChange()
        let (model, auth) = await makeModel(signedIn: MockAuthUser(uid: "guest", isAnonymous: true))

        await endSession(on: model, auth)
        #expect(model.asksToSignInAfterEmailChange == false)

        await signIn(requester, on: model, auth)
        await endSession(on: model, auth)
        #expect(model.asksToSignInAfterEmailChange)
    }

    @Test func eachAccountKeepsItsOwnRequest() async {
        let other = MockAuthUser(uid: "user-2", email: "other@example.com")
        let (model, auth) = await makeModel(signedIn: requester)
        await requestChange()
        await model.signOut()
        await endSession(on: model, auth)
        await signIn(other, on: model, auth)
        await requestChange(by: other)
        await model.signOut()
        await endSession(on: model, auth)

        await signIn(requester, on: model, auth)
        await endSession(on: model, auth)

        #expect(model.asksToSignInAfterEmailChange)
    }

    @Test func aRequestExplainsOnlyOneEndedSession() async {
        let (model, auth) = await makeModel(signedIn: requester)
        await requestChange()
        await endSession(on: model, auth)
        #expect(model.asksToSignInAfterEmailChange)
        await signIn(requester, on: model, auth)

        await endSession(on: model, auth)

        #expect(model.asksToSignInAfterEmailChange == false)
    }

    @Test func deletingTheAccountNeverShowsTheNoticeAndEndsTheRequest() async {
        let service = MockAccountDeletionPerforming()
        await service.setBlocksUntilResume(true)
        let (model, auth) = await makeModel(signedIn: requester, accountDeletionService: service)
        await requestChange()

        let deletion = Task { await model.deleteAccount(password: "secret") }
        await service.waitUntilDeletionStarts()
        await endSession(on: model, auth)
        #expect(model.asksToSignInAfterEmailChange == false)
        await service.resumePendingDeletion()
        await deletion.value

        #expect(model.asksToSignInAfterEmailChange == false)
        #expect(marker.isRequested(by: requester.uid) == false)
    }

    @Test(arguments: [true, false])
    func aLateVerificationReplyCannotRestoreADeletedAccountsNotice(listenerFirst: Bool) async {
        let service = MockAccountDeletionPerforming()
        await service.setBlocksUntilResume(true)
        let (model, auth) = await makeModel(signedIn: requester, accountDeletionService: service)
        let gate = TestGate()
        let store = EmailChangeStore(
            changer: FakeProfileEmailChanger(signedInUserId: requester.uid, sendGate: gate),
            marker: marker
        )
        let request = Task {
            await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")
        }
        await gate.waitUntilStarted()
        let deletion = Task { await model.deleteAccount(password: "secret") }
        await service.waitUntilDeletionStarts()
        if listenerFirst { await endSession(on: model, auth) }
        await service.resumePendingDeletion()
        await deletion.value
        if !listenerFirst { await endSession(on: model, auth) }
        store.reset()
        gate.open()
        await request.value
        #expect(!model.asksToSignInAfterEmailChange)
        #expect(!marker.isRequested(by: requester.uid))
    }

    @Test func deletingThePreviousAccountDoesNotForgetAnotherAccountsSession() async {
        let service = MockAccountDeletionPerforming()
        await service.setBlocksUntilResume(true)
        let (model, auth) = await makeModel(signedIn: requester, accountDeletionService: service)
        let deletion = Task { await model.deleteAccount(password: "secret") }
        await service.waitUntilDeletionStarts()
        let other = MockAuthUser(uid: "another-account", email: "another@example.com")
        await signIn(other, on: model, auth)
        await requestChange(by: other)
        await service.resumePendingDeletion()
        await deletion.value
        await endSession(on: model, auth)
        #expect(model.asksToSignInAfterEmailChange)
    }

    @Test func deletingAnotherAccountKeepsTheRequest() async {
        let (model, auth) = await makeModel(signedIn: requester)
        await requestChange()
        await model.signOut()
        await endSession(on: model, auth)
        await signIn(MockAuthUser(uid: "guest", isAnonymous: true), on: model, auth)

        await model.deleteAccount(password: nil)
        await endSession(on: model, auth)

        #expect(marker.isRequested(by: requester.uid))
    }

    @Test func aChangeTheAppHasSavedEndsTheRequest() async {
        await requestChange()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")
        _ = await EmailChangeStore(changer: changer, marker: marker).syncStoredEmailIfNeeded(
            userId: requester.uid,
            storedEmail: "old@example.com",
            currentUsername: { "berke" }
        )
        let (model, auth) = await makeModel(signedIn: requester)

        await endSession(on: model, auth)

        #expect(model.asksToSignInAfterEmailChange == false)
    }

    @Test func aLateMailAnswerKeepsTheRequestAndLeavesTheNextUserAlone() async {
        let gate = TestGate()
        let store = EmailChangeStore(
            changer: FakeProfileEmailChanger(signedInUserId: requester.uid, sendGate: gate),
            marker: marker
        )
        let (model, auth) = await makeModel(signedIn: requester)
        let request = Task {
            await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")
        }
        await gate.waitUntilStarted()
        await model.signOut()
        await endSession(on: model, auth)
        store.reset()
        await signIn(MockAuthUser(uid: "user-2", email: "other@example.com"), on: model, auth)

        gate.open()
        await request.value
        await endSession(on: model, auth)

        #expect(store.pendingEmail == nil)
        #expect(model.asksToSignInAfterEmailChange == false)
        #expect(marker.isRequested(by: requester.uid))
    }

    @Test(arguments: [true, false])
    func aLateMailAnswerUpdatesTheAlreadyVisibleSignInScreen(success: Bool) async {
        let gate = TestGate()
        let changer = FakeProfileEmailChanger(signedInUserId: requester.uid, sendGate: gate)
        if !success { changer.update { $0.sendError = URLError(.timedOut) } }
        let store = EmailChangeStore(changer: changer, marker: marker)
        let (model, auth) = await makeModel(signedIn: requester)
        let task = Task {
            await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")
        }
        await gate.waitUntilStarted()
        await endSession(on: model, auth)
        store.reset()
        #expect(!model.asksToSignInAfterEmailChange)
        gate.open()
        await task.value
        #expect(model.authState == .signedOut)
        #expect(model.asksToSignInAfterEmailChange == success)
        #expect(store.pendingEmail == nil)
    }

    @Test func aSessionThatEndsWhileTheUserDocumentLoadsIsExplained() async {
        let documents = MockUserDocumentManager()
        let (model, auth) = await makeModel(signedIn: requester, userDocumentManager: documents)
        await requestChange()
        await model.signOut()
        await endSession(on: model, auth)

        documents.blockEnsure(for: requester.uid)
        auth.emitAuthState(requester)
        while documents.ensuredUserIDs.count < 2 { await Task.yield() }
        auth.emitAuthState(nil)
        while !model.asksToSignInAfterEmailChange { await Task.yield() }
        documents.resumeEnsure(for: requester.uid)
    }

    @Test func savingAnEarlierChangeKeepsALaterRequest() async {
        let gate = TestGate()
        let changer = FakeProfileEmailChanger(authEmail: "first@example.com", writeGate: gate)
        let store = EmailChangeStore(changer: changer, marker: marker)
        let sync = Task {
            await store.syncStoredEmailIfNeeded(
                userId: requester.uid,
                storedEmail: "old@example.com",
                currentUsername: { "berke" }
            )
        }
        await gate.waitUntilStarted()
        await store.requestChange(to: "second@example.com", password: "secret", currentEmail: "first@example.com")

        gate.open()

        #expect(await sync.value == "first@example.com")
        #expect(store.pendingEmail == "second@example.com")
        #expect(marker.isRequested(by: requester.uid))
    }

    @Test(arguments: [true, false])
    func savingAnEarlierChangeKeepsALaterRequestAfterASignOut(duringReload: Bool) async {
        let gate = TestGate()
        let changer = FakeProfileEmailChanger(
            authEmail: "first@example.com",
            reloadGate: duringReload ? gate : nil,
            writeGate: duringReload ? nil : gate
        )
        let store = EmailChangeStore(changer: changer, marker: marker)
        let sync = Task {
            await store.syncStoredEmailIfNeeded(
                userId: requester.uid,
                storedEmail: "old@example.com",
                currentUsername: { "berke" }
            )
        }
        await gate.waitUntilStarted()
        await store.requestChange(to: "second@example.com", password: "secret", currentEmail: "first@example.com")
        store.reset()

        gate.open()
        _ = await sync.value

        #expect(marker.isRequested(by: requester.uid))
    }

    @Test func aRequestSurvivesAQuitBeforeTheMailAnswer() async {
        let suite = UUID().uuidString
        await quitWhileSending(suite: suite) {}
    }

    @Test func aSessionThatEndedBeforeTheMailAnswerIsExplainedAfterAQuit() async {
        let suite = UUID().uuidString
        let (model, auth) = await makeModel(signedIn: requester, marker: .stored(in: suite))
        await quitWhileSending(suite: suite) { await endSession(on: model, auth) }
    }

    /// The first marker never gets its answer until the check is over, like a quit app. The second
    /// marker reads the same defaults, like the next launch.
    private func quitWhileSending(suite: String, beforeQuit: () async -> Void) async {
        let gate = TestGate()
        let first = EmailChangeMarker.stored(in: suite)
        first.signedIn(as: requester.uid)
        let store = EmailChangeStore(
            changer: FakeProfileEmailChanger(signedInUserId: requester.uid, sendGate: gate),
            marker: first
        )
        let request = Task {
            await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")
        }
        await gate.waitUntilStarted()
        await beforeQuit()

        let (relaunched, newAuth) = await makeModel(marker: .stored(in: suite))
        await endSession(on: relaunched, newAuth)

        #expect(relaunched.asksToSignInAfterEmailChange)
        gate.open()
        await request.value
    }

    @Test func aRequestThatFailedAfterTheSessionEndedForgetsWhoseSessionEnded() {
        let suite = UUID().uuidString
        let first = EmailChangeMarker.stored(in: suite)
        first.signedIn(as: requester.uid)
        first.willRequest("new@example.com", by: requester.uid)
        first.sessionEnded()
        first.requestFailed("new@example.com", by: requester.uid)

        let next = EmailChangeMarker.stored(in: suite)
        next.request("newer@example.com", by: requester.uid, session: UUID())
        next.sessionEnded()

        #expect(!next.explainsEndedSession)
    }

    @Test func savingAnEarlierChangeAfterARelaunchKeepsALaterRequest() async {
        await requestChange(to: "second@example.com")
        let changer = FakeProfileEmailChanger(authEmail: "first@example.com")

        let written = await EmailChangeStore(changer: changer, marker: marker).syncStoredEmailIfNeeded(
            userId: requester.uid,
            storedEmail: "old@example.com",
            currentUsername: { "berke" }
        )

        #expect(written == "first@example.com")
        #expect(marker.isRequested(by: requester.uid))
    }

    @Test func noMailIsSentWhenTheUserChangesDuringThePasswordCheck() async {
        let gate = TestGate()
        let changer = FakeProfileEmailChanger(reauthenticateGate: gate)
        let store = EmailChangeStore(changer: changer, marker: marker)
        let request = Task {
            await store.requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")
        }
        await gate.waitUntilStarted()
        store.reset()

        gate.open()
        await request.value

        #expect(changer.sentTo.isEmpty)
    }

    private func makeProfile(
        userId: String,
        changer: FakeProfileEmailChanger,
        reader: FakeProfileDocumentReader? = nil,
        claimer: FakeProfileUsernameClaimer = FakeProfileUsernameClaimer()
    ) -> ProfileModel {
        ProfileModel(
            uiTestUsername: "berke",
            email: "old@example.com",
            statistics: .init(),
            userId: userId,
            documentReader: reader ?? FakeProfileDocumentReader(document: ["username": "berke"]),
            emailChanger: changer,
            emailChangeMarker: marker,
            usernameClaimer: claimer,
            editSaver: FakeProfileEditSaver()
        )
    }

    @Test func comingBackAfterOpeningTheLinkShowsTheNewEmail() async {
        await requestChange()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")
        let profile = makeProfile(userId: requester.uid, changer: changer)

        await profile.syncRequestedEmailChange()

        #expect(profile.email == "new@example.com")
    }

    @Test func aRegistryFailureDoesNotUndoTheConfirmedProfileEmail() async {
        await requestChange()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")
        changer.update { $0.writeError = URLError(.timedOut) }
        let profile = makeProfile(userId: requester.uid, changer: changer)
        await profile.syncRequestedEmailChange()
        #expect(profile.email == "new@example.com")
        #expect(changer.writes.isEmpty)

        changer.update { $0.writeError = nil }
        await profile.syncRequestedEmailChange()
        await profile.syncRequestedEmailChange()
        #expect(changer.writes == ["new@example.com"])
        #expect(profile.email == "new@example.com")
    }

    /// The write sends the username, and the server frees the name the account had before it.
    @Test func aNameChangedOnAnotherDeviceIsNotUndoneOnReturn() async {
        await requestChange()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")
        let reader = FakeProfileDocumentReader(document: ["username": "renamed"])
        let profile = makeProfile(userId: requester.uid, changer: changer, reader: reader)

        await profile.syncRequestedEmailChange()

        #expect(changer.writeRecords == [.init(userId: "user-1", username: "renamed", email: "new@example.com")])
    }

    @Test func aRetryAfterAFailedWriteAlsoKeepsANameChangedOnAnotherDevice() async {
        await requestChange()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")
        changer.update { $0.writeError = URLError(.timedOut) }
        let reader = FakeProfileDocumentReader(document: ["username": "berke"])
        let profile = makeProfile(userId: requester.uid, changer: changer, reader: reader)
        await profile.syncRequestedEmailChange()
        changer.update { $0.writeError = nil }
        reader.document = ["username": "renamed"]

        await profile.syncRequestedEmailChange()

        #expect(changer.writeRecords == [.init(userId: "user-1", username: "renamed", email: "new@example.com")])
    }

    @Test func comingBackWithoutTheSavedNameWritesNothingAndTriesAgainLater() async {
        await requestChange()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")
        let reader = FakeProfileDocumentReader(document: ["username": "berke"])
        reader.serverError = URLError(.notConnectedToInternet)
        let profile = makeProfile(userId: requester.uid, changer: changer, reader: reader)

        await profile.syncRequestedEmailChange()
        #expect(changer.writes.isEmpty)

        reader.serverError = nil
        await profile.syncRequestedEmailChange()
        #expect(changer.writes == ["new@example.com"])
    }

    /// The open form still holds the name from before the rename. A name that differs from the model's counts as a
    /// rename, and that would take the new name away again.
    @Test func savingAPhotoAfterTheReturnClaimsNoName() async {
        await requestChange()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")
        let claimer = FakeProfileUsernameClaimer()
        let reader = FakeProfileDocumentReader(document: ["username": "renamed"])
        let profile = makeProfile(userId: requester.uid, changer: changer, reader: reader, claimer: claimer)
        let nameInTheForm = profile.username

        await profile.syncRequestedEmailChange()
        _ = await profile.saveEdits(username: nameInTheForm, photo: UIImage())

        #expect(claimer.claims.isEmpty)
    }

    @Test(arguments: [nil, [:], ["username": ""]] as [[String: String]?])
    func comingBackWithoutASavedNameWritesNothing(document: [String: String]?) async {
        await requestChange()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")
        let profile = makeProfile(
            userId: requester.uid,
            changer: changer,
            reader: FakeProfileDocumentReader(document: document)
        )

        await profile.syncRequestedEmailChange()

        #expect(changer.writes.isEmpty)
    }

    @Test func theNewEmailShowsBeforeItIsSaved() async {
        await requestChange()
        let gate = TestGate()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com", writeGate: gate)
        let profile = makeProfile(userId: requester.uid, changer: changer)

        let sync = Task { await profile.syncRequestedEmailChange() }
        await gate.waitUntilStarted()
        #expect(profile.email == "new@example.com")

        gate.open()
        await sync.value
    }

    /// The write refreshes the token, which is where the app can learn that the session has ended.
    @Test(arguments: [true, false])
    func aSessionThatEndsWhileTheNewEmailIsSavedIsExplained(writeFailsFirst: Bool) async {
        let (model, auth) = await makeModel(signedIn: requester)
        await requestChange()
        let gate = TestGate()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com", writeGate: gate)
        changer.update { $0.writeError = URLError(.userAuthenticationRequired) }
        let profile = makeProfile(userId: requester.uid, changer: changer)
        let sync = Task { await profile.syncRequestedEmailChange() }
        await gate.waitUntilStarted()

        if writeFailsFirst {
            gate.open()
            await sync.value
        }
        await endSession(on: model, auth)

        #expect(model.asksToSignInAfterEmailChange)
        gate.open()
        await sync.value
    }

    @Test func aChangeAnotherDeviceSavedEndsTheRequest() async {
        await requestChange()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")

        _ = await EmailChangeStore(changer: changer, marker: marker).syncStoredEmailIfNeeded(
            userId: requester.uid,
            storedEmail: "new@example.com",
            currentUsername: { "berke" }
        )

        #expect(marker.isRequested(by: requester.uid) == false)
        #expect(changer.writes.isEmpty)
    }

    @Test(arguments: ["user-2", ""])
    func comingBackAsAnotherUserAsksTheServerNothing(userId: String) async {
        await requestChange()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")
        let profile = makeProfile(userId: userId, changer: changer)

        await profile.syncRequestedEmailChange()

        #expect(changer.reloadCount == 0)
        #expect(profile.email == "old@example.com")
    }

    @Test func comingBackWithoutARequestAsksTheServerNothing() async {
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")
        let profile = makeProfile(userId: requester.uid, changer: changer)

        await profile.syncRequestedEmailChange()

        #expect(changer.reloadCount == 0)
    }

    @Test func openingProfileAfterTheLinkWasOpenedOnAnotherDeviceShowsTheNewEmail() async {
        let changer = FakeProfileEmailChanger()
        let reader = FakeProfileDocumentReader(document: ["username": "berke", "email": "old@example.com"])
        let profile = ProfileModel(
            startsAuthListener: false,
            documentReader: reader,
            emailChanger: changer,
            emailChangeMarker: marker,
            usernameClaimer: FakeProfileUsernameClaimer()
        )
        profile.applySignedInUser(requester.uid)
        await reader.waitUntilRead()
        while profile.email.isEmpty || profile.isLoading { await Task.yield() }
        await requestChange()
        changer.update { $0.authEmail = "new@example.com" }

        await profile.refreshForPresentation()

        #expect(profile.email == "new@example.com")
    }
}

private extension AuthModel {
    func reach(_ state: AuthState) async {
        while authState != state { await Task.yield() }
        await waitForAuthStateTasksToFinishForTesting()
    }
}
