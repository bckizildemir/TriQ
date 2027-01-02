import Foundation
import Synchronization
import Testing
@testable import TTB

/// "Find Image" sends the text of an answer to Pexels. It leaves the app only after this user's yes to exactly that.
@MainActor
final class ImageSearchConsentTests {
    private struct SignedInUser: CurrentUserIDProviding {
        let currentUserID: String?
    }

    private final class SentTexts: Sendable {
        private let texts = Mutex<[String]>([])
        var all: [String] { texts.withLock { $0 } }
        func record(_ text: String) { texts.withLock { $0.append(text) } }
    }

    private let suiteName = "ImageSearchConsentTests.\(UUID().uuidString)"
    private let model: AIConsentModel
    private let sent = SentTexts()

    init() {
        model = AIConsentModel(
            store: AIConsentStore(suiteName: suiteName),
            imageSearchStore: AIConsentStore(suiteName: suiteName, topic: .imageSearch)
        )
    }

    deinit {
        UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
    }

    private func search(as userID: String) async throws {
        let service = AnswerImageSuggestionService(
            gate: AIConsentGate(
                store: AIConsentStore(suiteName: suiteName, topic: .imageSearch),
                currentUser: SignedInUser(currentUserID: userID)
            )
        ) { [sent] payload in
            sent.record(payload["answerText"] as? String ?? "")
            return ["suggestions": [["photoId": "1"]]]
        }
        do {
            _ = try await service.suggestImages(questionId: "q", slotIndex: 0, answerText: "My garden")
        } catch AnswerImageSuggestionServiceError.noResults {
            // The stub's photo has no address, so nothing comes back. Only what was sent counts here.
        }
    }

    @Test func nothingIsSentBeforeAYes() async {
        model.setUser("reader")

        await #expect(throws: AnswerImageSuggestionServiceError.self) { try await self.search(as: "reader") }

        #expect(sent.all.isEmpty)
    }

    @Test func aYesLetsTheSearchThroughUntilItIsTakenBack() async throws {
        model.setUser("reader")
        model.isImageSearchAllowed = true
        try await search(as: "reader")
        #expect(sent.all == ["My garden"])

        model.isImageSearchAllowed = false
        await #expect(throws: AnswerImageSuggestionServiceError.self) { try await self.search(as: "reader") }
        #expect(sent.all == ["My garden"])
    }

    @Test func aYesToAIIsNoYesToTheImageSearch() async {
        model.setUser("reader")
        model.isAllowed = true

        #expect(model.isImageSearchAllowed == false)
        await #expect(throws: AnswerImageSuggestionServiceError.self) { try await self.search(as: "reader") }
        #expect(sent.all.isEmpty)
    }

    @Test func aSecondPersonOnTheSamePhoneIsAskedAgain() {
        model.setUser("reader")
        model.isImageSearchAllowed = true

        model.setUser("second")
        #expect(model.isImageSearchAllowed == false)

        model.setUser("reader")
        #expect(model.isImageSearchAllowed)
    }
}
