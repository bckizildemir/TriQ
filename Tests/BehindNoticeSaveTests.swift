import Testing
@testable import TTB

@MainActor
struct BehindNoticeSaveTests {
    private let subject = BehindNoticeSave()
    private let gate = TestGate()
    private let draft = AnswerDraft.fixture(["One", "", ""])

    /// The question can become visible again while the save runs. Editing and saving wait.
    @Test func aDelayedSaveKeepsTheNoticeAndTakesNoSecondSave() async {
        let first = Task {
            await subject.run(draft, current: { draft }) {
                await gate.pass()
                return true
            }
        }
        await gate.waitUntilStarted()
        #expect(subject.showsNotice(isQuestionHidden: false))

        var secondSaves = 0
        let second = await subject.run(draft, current: { draft }) {
            secondSaves += 1
            return true
        }
        #expect(!second)
        #expect(secondSaves == 0)

        gate.open()
        #expect(await first.value, "a confirmed save closes the editor")
        #expect(!subject.showsNotice(isQuestionHidden: false))
    }

    @Test func aSaveOfOlderTextDoesNotCloseTheEditor() async {
        let newer = AnswerDraft.fixture(["One and more", "", ""])

        let closes = await subject.run(draft, current: { newer }) { true }

        #expect(!closes)
    }

    /// A failed save keeps the notice until the reader closes, tries again or goes back on purpose.
    @Test func aFailedSaveKeepsTheNoticeUntilTheReaderGoesBack() async {
        let closes = await subject.run(draft, current: { draft }) { false }

        #expect(!closes)
        #expect(subject.state == .failed)
        #expect(subject.showsNotice(isQuestionHidden: false))

        subject.keepEditing()
        #expect(!subject.showsNotice(isQuestionHidden: false))
    }
}
