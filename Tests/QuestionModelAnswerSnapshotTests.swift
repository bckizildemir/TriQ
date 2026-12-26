import Foundation
import Testing
import UIKit
@testable import TTB

/// The user-answers listener delivers every answer again whenever one changes, so a delivery can hold
/// an answer as it was before this device's last save.
@MainActor
struct QuestionModelAnswerSnapshotTests {
    private let questionId = "q-1"
    private let photoURL = "https://example.com/slot-0.jpg"
    private let listener = FakeQuestionFeedListener()
    private let persister = FakeAnswerPersister()
    private let model: QuestionModel
    private let store: AnswerDraftStore

    init() {
        model = QuestionModel(listenerService: listener)
        store = AnswerDraftStore(
            persister: persister,
            images: FakeAnswerImageStore(urls: [0: photoURL]),
            cacheSeeder: FakeAnswerImageCacheSeeder()
        )
    }

    private func answer(_ text: String, url: String? = nil, answeredAt: Date = Date()) -> UserAnswer {
        .fixture(questionId: questionId, answers: [text, "", ""], imageURLs: [url, nil, nil], answeredAt: answeredAt)
    }

    /// Starts the session and returns what the listener calls with each delivery.
    private func startListening() async throws -> FakeQuestionFeedListener.AnswersCompletion {
        await model.startRemoteSession()
        return try #require(await listener.userAnswersCompletions().last)
    }

    private func savePhoto() async throws {
        let draft = AnswerDraft.fixture(["Coffee", "", ""], images: [0: .pendingLocal(UIImage())])
        let plan = try #require(store.plan(for: draft, baseline: .empty, questionId: questionId, in: model))
        store.applyOptimistically(plan, in: model)
        await store.finish(plan, in: model)
        #expect(model.myImageURLs(for: questionId)[0] == photoURL)
    }

    @Test func anAnswerFromBeforeTheLastSaveDoesNotReachTheCard() async throws {
        let deliver = try await startListening()
        deliver([:])
        try await savePhoto()

        deliver([questionId: answer("Coffee")])

        #expect(model.myImageURLs(for: questionId)[0] == photoURL)
    }

    @Test func aMissingAnswerFromBeforeTheFirstSaveDoesNotEmptyTheCard() async throws {
        let deliver = try await startListening()
        deliver([:])
        try await savePhoto()

        let other = UserAnswer.fixture(questionId: "q-2", answers: ["Tea", "", ""])
        deliver(["q-2": other])

        #expect(model.myImageURLs(for: questionId)[0] == photoURL)
        #expect(model.myAnswers(for: "q-2")[0] == "Tea")
    }

    @Test func anEditFromAnotherDeviceReachesTheCard() async throws {
        let deliver = try await startListening()
        deliver([:])
        try await savePhoto()

        deliver([questionId: answer("From the iPad")])

        #expect(model.myAnswers(for: questionId)[0] == "From the iPad")
        #expect(model.myImageURLs(for: questionId)[0] == nil)
    }

    /// After the last save was seen, the same words as before it can only be a new edit.
    @Test func anotherDevicePuttingTheOldAnswerBackReachesTheCard() async throws {
        let deliver = try await startListening()
        deliver([:])
        try await savePhoto()
        deliver([questionId: answer("Coffee", url: photoURL)])

        deliver([questionId: answer("Coffee")])

        #expect(model.myImageURLs(for: questionId)[0] == nil)
    }

    /// Firestore can skip the delivery of the last save, so the time of the edit has to tell too.
    @Test func theOldAnswerPutBackLongAfterTheLastSaveReachesTheCard() async throws {
        let deliver = try await startListening()
        deliver([:])
        try await savePhoto()

        deliver([questionId: answer("Coffee", answeredAt: Date(timeIntervalSinceNow: 3_600))])

        #expect(model.myImageURLs(for: questionId)[0] == nil)
    }

    @Test func theNextSessionTakesEveryAnswer() async throws {
        let deliver = try await startListening()
        deliver([:])
        try await savePhoto()
        model.clearRemoteState()
        let deliverToNext = try await startListening()

        deliverToNext([questionId: answer("Coffee")])

        #expect(model.myAnswers(for: questionId)[0] == "Coffee")
    }
}
