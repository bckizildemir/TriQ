import Testing
@testable import TTB

struct AnswerDraftGiveUpTests {
    /// The reader can go on typing while the block is on its way.
    @Test func onlyTheDraftTheReaderGaveUpIsDroppedWithoutAsking() {
        var draft = AnswerDraft([AnswerSlot(text: "Soup", image: .none)])
        let givenUp = draft
        #expect(draft.isStillGivenUp(givenUp))
        #expect(!draft.isStillGivenUp(nil))

        draft[1].text = "Bread"

        #expect(!draft.isStillGivenUp(givenUp))
    }
}
