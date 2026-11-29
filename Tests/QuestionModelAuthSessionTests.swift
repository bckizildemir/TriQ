import Foundation
import Testing
import UIKit
@testable import TTB

/// What the auth listener's events do to the answer session (#234): a save that started for one user
/// must stop writing once that user is gone, and the old user's held photo must leave the card.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct QuestionModelAuthSessionTests {
    private func model() -> QuestionModel {
        QuestionModel(listenerService: FakeQuestionFeedListener())
    }

    @Test func aRestoredUserAtLaunchStartsNoNewSession() async {
        let model = model()
        let before = model.answerSessionEpoch

        await model.authUserChanged(uid: "user-a")

        #expect(model.answerSessionEpoch == before)
    }

    @Test func aSignOutThenASignInIsOneNewSession() async {
        let model = model()
        await model.authUserChanged(uid: "user-a")
        let before = model.answerSessionEpoch

        await model.authUserChanged(uid: nil)
        await model.authUserChanged(uid: "user-b")

        #expect(model.answerSessionEpoch == before + 1)
    }

    @Test func theSameUserAgainDoesNotEndTheSession() async {
        let model = model()
        await model.authUserChanged(uid: "user-a")
        let before = model.answerSessionEpoch

        // A guest upgrade keeps the uid and may still fire the listener.
        await model.authUserChanged(uid: "user-a")

        #expect(model.answerSessionEpoch == before)
    }

    @Test func aDirectSwitchToAnotherUserEndsTheSessionAndDropsTheHeldImages() async {
        let model = model()
        await model.authUserChanged(uid: "guest")
        model.setPendingImages([0: UIImage()], for: "q-1")
        let before = model.answerSessionEpoch

        await model.authUserChanged(uid: "user-b")

        #expect(model.answerSessionEpoch == before + 1)
        #expect(model.pendingAnswerImages.isEmpty, "the guest's photo does not stay on the next user's card")
    }
}
