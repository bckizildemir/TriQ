import Foundation
import Testing
@testable import TTB

/// VoiceOver read "1 people answered" on a question with one answer.
struct PeopleAnsweredLabelTests {
    @Test(arguments: [
        ("en", 1, "1 person answered"),
        ("en", 3, "3 people answered"),
        ("tr", 1, "1 kişi cevap verdi"),
        ("tr", 3, "3 kişi cevap verdi")
    ])
    func labelFitsTheCount(language: String, count: Int, expected: String) {
        var label = LocalizedStringResource.questionCardPeopleAnsweredAccessibility(count)
        label.locale = Locale(identifier: language)

        #expect(String(localized: label) == expected)
    }
}
