import Foundation
import Synchronization
import Testing
@testable import TTB

/// A stand-in for Firebase's signed-in user. A test changes the uid alone, the way Firebase switches
/// `currentUser` before the model's auth listener hears of it.
private final class FakeCurrentUserIDProvider: CurrentUserIDProviding, Sendable {
    private let uid: Mutex<String?>

    init(_ uid: String?) {
        self.uid = Mutex(uid)
    }

    var currentUserID: String? {
        get { uid.withLock { $0 } }
        set { uid.withLock { $0 = newValue } }
    }
}

/// `QuestionModel.currentUserID` is what `AnswerDraftStore` compares to stop a save for a user who
/// is gone (#234). These tests run the model's own read, so a model that returned the auth
/// listener's cached uid, or nil in remote mode, fails here (#238).
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct QuestionModelCurrentUserIDTests {
    private func remoteModel(provider: FakeCurrentUserIDProvider) -> QuestionModel {
        QuestionModel(listenerService: FakeQuestionFeedListener(), userIDProvider: provider)
    }

    @Test func aRemoteModelReturnsTheProvidersUser() {
        let model = remoteModel(provider: FakeCurrentUserIDProvider("user-a"))

        #expect(model.currentUserID == "user-a")
    }

    @Test func theUserIsReadAtCallTimeNotTakenFromTheAuthListener() async {
        let provider = FakeCurrentUserIDProvider("user-a")
        let model = remoteModel(provider: provider)
        await model.authUserChanged(uid: "user-a")

        provider.currentUserID = "user-b"

        #expect(model.currentUserID == "user-b", "the listener has not delivered the switch yet")
    }

    @Test func aRemoteModelWithNoSignedInUserReturnsNil() {
        let model = remoteModel(provider: FakeCurrentUserIDProvider(nil))

        #expect(model.currentUserID == nil)
    }

    @Test func aLocalModelReturnsNil() {
        let model = QuestionModel(localQuestions: [])

        #expect(model.currentUserID == nil)
    }

    @Test func aUserSwitchThePlanDidNotSeeStopsTheSaveOnARealModel() async throws {
        let provider = FakeCurrentUserIDProvider("user-a")
        let model = remoteModel(provider: provider)
        let persister = FakeAnswerPersister()
        let subject = AnswerDraftStore(
            persister: persister,
            images: FakeAnswerImageStore(),
            cacheSeeder: FakeAnswerImageCacheSeeder(),
            retryPolicy: AnswerSaveRetryPolicy(delay: .zero)
        )
        let plan = try #require(
            subject.plan(
                for: .fixture(["One", "", ""]),
                baseline: .empty,
                questionId: "q-1",
                in: model
            )
        )
        provider.currentUserID = "user-b"

        await subject.finish(plan, in: model)

        #expect(await persister.saveCount == 0, "the answer of user A is not saved as user B")
        #expect(model.currentAnswer(for: "q-1") == nil)
        #expect(model.error == nil)
    }
}
