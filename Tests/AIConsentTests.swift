import Foundation
import Synchronization
import Testing
@testable import TTB

/// No text a user wrote reaches the AI without that user's yes. The tests replace the Firebase call
/// under `AIService` and look at what would have been sent.
final class AIConsentTests {
    private let suiteName = "AIConsentTests.\(UUID().uuidString)"
    private let defaults: UserDefaults
    private let store: AIConsentStore
    private let user = SwitchableUser(id: "reader")
    private let sent = SentCalls()
    private let service: AIService

    init() throws {
        defaults = try #require(UserDefaults(suiteName: suiteName))
        store = AIConsentStore(suiteName: suiteName)
        service = AIService(gate: AIConsentGate(store: store, currentUser: user)) { [sent] name, _ in
            sent.record(name)
            return [
                "responses": ["One", "Two", "Three"],
                "question": "Which three?",
                "variations": ["One?", "Two?"],
                "suggestions": ["One?", "Two?"],
                "suggestedCategoryId": "Food",
            ]
        }
    }

    deinit {
        defaults.removePersistentDomain(forName: suiteName)
    }

    /// Every AI request the app can make, with the callable it uses.
    enum Request: String, CaseIterable {
        case askAIQuestion
        case suggestAIAnswers
        case suggestQuickAnswers
        case generateQuestionPrompt
        case generateQuestionVariations
        case generateTrioQuestionSuggestions

        func run(on service: AIService) async throws {
            switch self {
            case .askAIQuestion:
                _ = try await service.askQuestion("Lunch?", category: .advice)
            case .suggestAIAnswers:
                _ = try await service.suggestAnswers(for: "Lunch?")
            case .suggestQuickAnswers:
                _ = try await service.suggestQuickAnswers(for: "Lunch?", category: "Food", excluding: ["Soup"])
            case .generateQuestionPrompt:
                _ = try await service.generateQuestionPrompt(from: "lunch", category: "Food")
            case .generateQuestionVariations:
                _ = try await service.generateQuestionVariations(from: "lunch", count: 2)
            case .generateTrioQuestionSuggestions:
                _ = try await service.generateTrioQuestionSuggestions(
                    from: "lunch", count: 2, excluding: [], availableCategoryIDs: ["Food"]
                )
            }
        }
    }

    @Test(arguments: Request.allCases)
    func nothingIsSentBeforeAnAnswer(request: Request) async {
        await expectRefusal(of: request)
    }

    @Test(arguments: Request.allCases)
    func nothingIsSentAfterNotNow(request: Request) async {
        store.save(.denied, for: "reader")

        await expectRefusal(of: request)
    }

    @Test(arguments: Request.allCases)
    func aYesLetsTheRequestThrough(request: Request) async throws {
        store.save(.granted, for: "reader")

        try await request.run(on: service)

        #expect(sent.names == [request.rawValue])
    }

    @Test func aYesCanBeTakenBack() async {
        store.save(.granted, for: "reader")
        store.save(.denied, for: "reader")

        await expectRefusal(of: .askAIQuestion)
    }

    @Test func oneUsersYesDoesNotCountForAnother() async {
        store.save(.granted, for: "reader")
        user.id = "second"

        await expectRefusal(of: .askAIQuestion)
    }

    @Test func nothingIsSentWithoutASignedInUser() async {
        store.save(.granted, for: "reader")
        user.id = nil

        await expectRefusal(of: .askAIQuestion)
    }

    @Test func theAnswerSurvivesARelaunch() {
        store.save(.granted, for: "reader")

        #expect(AIConsentStore(suiteName: suiteName).consent(for: "reader") == .granted)
    }

    @Test func continueOnTheOldTrioNoticeIsNotAYes() async {
        AITabDisclosureStore(userDefaults: defaults).markSeen()

        #expect(store.consent(for: "reader") == nil)
        await expectRefusal(of: .generateTrioQuestionSuggestions)
    }

    /// The editor asks for quick answers each time a card opens. Those refused requests must not use
    /// up the per-minute limit before the user says yes.
    @Test func refusedRequestsDoNotCountTowardTheMinuteLimit() async throws {
        for _ in 0..<(AppConfig.rateLimitPerMinute + 1) {
            await expectRefusal(of: .suggestQuickAnswers)
        }
        store.save(.granted, for: "reader")

        try await Request.suggestQuickAnswers.run(on: service)

        #expect(sent.names == ["suggestQuickAnswers"])
    }

    private func expectRefusal(
        of request: Request,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        let error = await #expect(throws: AIServiceError.self, sourceLocation: sourceLocation) {
            try await request.run(on: service)
        }
        if let error, case .consentRequired = error {} else {
            Issue.record("expected consentRequired, got \(String(describing: error))", sourceLocation: sourceLocation)
        }
        #expect(sent.names.isEmpty, sourceLocation: sourceLocation)
    }
}

private final class SwitchableUser: CurrentUserIDProviding {
    private let storage: Mutex<String?>

    init(id: String?) {
        storage = Mutex(id)
    }

    var id: String? {
        get { storage.withLock { $0 } }
        set { storage.withLock { $0 = newValue } }
    }

    var currentUserID: String? { id }
}

private final class SentCalls: Sendable {
    private let storage = Mutex<[String]>([])

    var names: [String] {
        storage.withLock { $0 }
    }

    func record(_ name: String) {
        storage.withLock { $0.append(name) }
    }
}
