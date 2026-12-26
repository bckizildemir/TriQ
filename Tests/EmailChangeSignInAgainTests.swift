import Foundation
import Testing
@testable import TTB

/// #314: opening the email link ends the session, and the sign-in screen has to say why.
@MainActor
struct EmailChangeSignInAgainTests {
    private let marker: EmailChangeMarker

    init() throws {
        marker = EmailChangeMarker(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
    }

    private func makeModel(user: MockAuthUser?) -> (AuthModel, MockAuthProvider) {
        let auth = MockAuthProvider()
        auth.currentUserValue = user
        let (model, _, _, _) = makeAuthModelForTesting(
            auth: auth,
            registersAuthListener: true,
            emailChangeMarker: marker
        )
        return (model, auth)
    }

    private func requestChange(sendError: (any Error)? = nil) async {
        let changer = FakeProfileEmailChanger()
        changer.update { $0.sendError = sendError }
        await EmailChangeStore(changer: changer, marker: marker)
            .requestChange(to: "new@example.com", password: "secret", currentEmail: "old@example.com")
    }

    @Test func aSessionThatEndsAfterARequestedChangeAsksForANewSignIn() async {
        let user = MockAuthUser(uid: "user-1", email: "old@example.com")
        let (model, auth) = makeModel(user: user)
        auth.emitAuthState(user)
        await model.waitForAuthStateTasks()
        await requestChange()

        auth.emitAuthState(nil)
        await model.waitForAuthStateTasks()

        #expect(model.authState == .signedOut)
        #expect(model.asksToSignInAfterEmailChange)
    }

    @Test func theNoticeIsStillThereAfterARelaunch() async {
        await requestChange()

        let (model, auth) = makeModel(user: nil)
        auth.emitAuthState(nil)
        await model.waitForAuthStateTasks()

        #expect(model.asksToSignInAfterEmailChange)
    }

    @Test func aRelaunchWithTheOldSessionStillRemembersTheRequest() async {
        await requestChange()
        let user = MockAuthUser(uid: "user-1", email: "old@example.com")
        let (model, auth) = makeModel(user: user)

        auth.emitAuthState(user)
        await model.waitForAuthStateTasks()
        #expect(model.asksToSignInAfterEmailChange == false)
        auth.emitAuthState(nil)
        await model.waitForAuthStateTasks()

        #expect(model.asksToSignInAfterEmailChange)
    }

    @Test func signingInEndsTheNoticeForGood() async {
        await requestChange()
        let (model, auth) = makeModel(user: nil)
        auth.emitAuthState(nil)
        await model.waitForAuthStateTasks()

        auth.emitAuthState(MockAuthUser(uid: "user-1", email: "new@example.com"))
        await model.waitForAuthStateTasks()
        #expect(model.asksToSignInAfterEmailChange == false)

        auth.emitAuthState(nil)
        await model.waitForAuthStateTasks()
        #expect(model.asksToSignInAfterEmailChange == false)
    }

    @Test func aSessionThatEndsWithoutARequestShowsNoNotice() async {
        let (model, auth) = makeModel(user: nil)

        auth.emitAuthState(nil)
        await model.waitForAuthStateTasks()

        #expect(model.asksToSignInAfterEmailChange == false)
    }

    @Test func aRequestThatFailedShowsNoNotice() async {
        await requestChange(sendError: URLError(.notConnectedToInternet))
        let (model, auth) = makeModel(user: nil)

        auth.emitAuthState(nil)
        await model.waitForAuthStateTasks()

        #expect(model.asksToSignInAfterEmailChange == false)
    }

    @Test func signingOutByHandShowsNoNotice() async {
        await requestChange()
        let (model, auth) = makeModel(user: MockAuthUser(uid: "user-1"))

        await model.signOut()
        auth.emitAuthState(nil)
        await model.waitForAuthStateTasks()

        #expect(model.asksToSignInAfterEmailChange == false)
    }

    @Test func deletingTheAccountShowsNoNotice() async {
        await requestChange()
        let (model, auth) = makeModel(user: MockAuthUser(uid: "user-1"))

        auth.emitAuthState(nil)
        await model.waitForAuthStateTasks()
        await model.deleteAccount(password: "secret")

        #expect(model.asksToSignInAfterEmailChange == false)
    }

    @Test func aFinishedChangeThatKeptTheSessionShowsNoNotice() async {
        await requestChange()
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")
        _ = await EmailChangeStore(changer: changer, marker: marker).syncStoredEmailIfNeeded(
            userId: "user-1",
            storedEmail: "old@example.com",
            currentUsername: { "berke" }
        )
        let (model, auth) = makeModel(user: nil)

        auth.emitAuthState(nil)
        await model.waitForAuthStateTasks()

        #expect(model.asksToSignInAfterEmailChange == false)
    }

    // MARK: Coming back from the mail app

    private func makeProfile(changer: FakeProfileEmailChanger) -> ProfileModel {
        ProfileModel(
            uiTestUsername: "berke",
            email: "old@example.com",
            statistics: .init(),
            emailChanger: changer,
            emailChangeMarker: marker
        )
    }

    @Test func comingBackAfterOpeningTheLinkShowsTheNewEmail() async {
        await requestChange()
        let profile = makeProfile(changer: FakeProfileEmailChanger(authEmail: "new@example.com"))

        await profile.checkRequestedEmailChange()

        #expect(profile.email == "new@example.com")
    }

    @Test func comingBackWithoutARequestAsksTheServerNothing() async {
        let changer = FakeProfileEmailChanger(authEmail: "new@example.com")
        let profile = makeProfile(changer: changer)

        await profile.checkRequestedEmailChange()

        #expect(changer.reloadCount == 0)
        #expect(profile.email == "old@example.com")
    }
}

private extension AuthModel {
    func waitForAuthStateTasks() async {
        // The listener hops to the main actor before it counts its task.
        await Task.yield()
        await waitForAuthStateTasksToFinishForTesting()
    }
}
