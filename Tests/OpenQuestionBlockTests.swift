import SwiftUI
import Testing
import UIKit
@testable import TTB

/// A block that arrives while the question is open, for example from another phone. Runs the real
/// screens in a window, because the rule is about what SwiftUI keeps and what it takes away.
@MainActor
@Suite(.serialized)
struct OpenQuestionBlockTests {
    private let service = FakeContentSafetyService()
    private let store: ContentSafetyStore
    private let question = Question(
        id: "theirs", text: "Lunch?", category: "Food", source: .userCreated,
        createdBy: "author", moderationStatus: .approved
    )
    private let model: QuestionModel

    init() throws {
        let defaults = try #require(UserDefaults(suiteName: "OpenQuestionBlockTests.\(UUID().uuidString)"))
        store = ContentSafetyStore(service: service, storage: BlockedPeopleStorage(defaults: defaults))
        model = QuestionModel(localQuestions: [question])
        model.keepUnsavedDraft(
            AnswerDraft(NormalizedAnswer(texts: ["My draft", "", ""], urls: [], attributions: [])), for: "theirs"
        )
    }

    @Test func aQuestionOpenedFromAFeedHidesAndKeepsTheDraft() async throws {
        try await expectHiddenWithDraftKept(
            in: QuestionDetailModalShell(
                expandedState: ExpandedQuestionState(question: question, headerStyle: .plain), model: model
            )
        )
    }

    @Test func aQuestionOpenedFromALinkHidesAndKeepsTheDraft() async throws {
        try await expectHiddenWithDraftKept(in: SharedQuestionSheetView(questionId: "theirs"))
    }

    /// The same for an answer typed after the question opened, with no draft kept by the model.
    @Test func aNewEditSurvivesABlock() async throws {
        model.keepUnsavedDraft(nil, for: "theirs")
        try await expectHiddenWithDraftKept(
            in: QuestionDetailModalShell(
                expandedState: ExpandedQuestionState(question: question, headerStyle: .plain), model: model
            ),
            typing: "Typed now"
        )
    }

    private func expectHiddenWithDraftKept(in screen: some View, typing: String? = nil) async throws {
        await store.setUser("reader")
        service.emit([])
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: screen
            .environment(store)
            .environmentObject(model)
            .environmentObject(AuthModel())
            .environmentObject(FavoriteStore.previews)
            .environmentObject(GuestFavoriteModel())
            .environmentObject(QuestionListStore(localLists: [])))
        window.isHidden = false
        defer { window.isHidden = true }

        let expected = typing ?? "My draft"
        if let typing {
            #expect(await settles { !fields(in: window).isEmpty }, "the editor never appeared")
            let field = try #require(fields(in: window).first)
            field.becomeFirstResponder()
            (field as? any UIKeyInput)?.insertText(typing)
        }
        #expect(await settles { fieldTexts(in: window).contains(expected) }, "the editor never showed the draft")

        service.emit([BlockedPerson(id: "author", blockedAt: nil)])
        #expect(await settles { fieldTexts(in: window).isEmpty }, "the blocked question stayed on screen")

        service.emit([])
        #expect(await settles { fieldTexts(in: window).contains(expected) }, "the draft was lost")
    }

    private func settles(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<60 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    private func fields(in view: UIView) -> [UIView] {
        let own = view is UITextField || view is UITextView ? [view] : []
        return own + view.subviews.flatMap(fields)
    }

    /// The texts of the answer fields. Only the editor has any.
    private func fieldTexts(in view: UIView) -> [String] {
        let own: [String] = switch view {
        case let field as UITextField: [field.text ?? ""]
        case let field as UITextView: [field.text ?? ""]
        default: []
        }
        return own + view.subviews.flatMap(fieldTexts)
    }
}
