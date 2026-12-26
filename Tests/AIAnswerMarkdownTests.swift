import Testing
@testable import TTB

struct AIAnswerMarkdownTests {
    @Test(arguments: [
        ("**Lentil soup**", "Lentil soup"),
        ("Try **Rome** in **May**", "Try Rome in May"),
        ("## Pizza", "Pizza"),
        ("Run `make`", "Run make"),
        ("2**3 is 8", "2**3 is 8"),
        ("2**3 + 4**5", "2**3 + 4**5"),
        ("2 ** 3 and 4 ** 5", "2 ** 3 and 4 ** 5"),
        ("__init__", "__init__"),
        ("call __init__ then __str__", "call __init__ then __str__"),
        ("**Ankara**'da, **5** kez", "Ankara'da, 5 kez"),
        ("(**Tea**) or **Iced tea**", "(Tea) or Iced tea"),
        ("__very good__", "very good"),
        ("3 * 4, snake_case, #1 pick", "3 * 4, snake_case, #1 pick"),
    ])
    func simpleMarksAreRemovedAndOtherSignsStay(raw: String, plain: String) {
        #expect(AIService.plainAnswer(raw) == plain)
    }
}
