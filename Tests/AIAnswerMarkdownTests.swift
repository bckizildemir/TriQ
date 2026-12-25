import Testing
@testable import TTB

struct AIAnswerMarkdownTests {
    @Test(arguments: [
        ("**Lentil soup**", "Lentil soup"),
        ("Try __Rome__ in **May**", "Try Rome in May"),
        ("## Pizza", "Pizza"),
        ("Run `make`", "Run make"),
        ("2**3 is 8", "2**3 is 8"),
        ("3 * 4, snake_case, #1 pick", "3 * 4, snake_case, #1 pick"),
    ])
    func simpleMarksAreRemovedAndOtherSignsStay(raw: String, plain: String) {
        #expect(AIService.plainAnswer(raw) == plain)
    }
}
