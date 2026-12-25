import Foundation
import Testing

/// Account deletion removes the user's published questions and everyone's answers to them
/// (`deleteOwnQuestions` in functions/accountDeletion.js). The confirmation text has to say so,
/// because the user cannot undo it.
struct AccountDeletionTextCatalogTests {
    private static let keys = ["profile.deleteAccount.message", "profile.deleteSheet.warningFootnote"]

    @Test(arguments: keys, [
        ["en", "Questions you published are deleted too, with everyone's answers to them."],
        ["tr", "Yayınladığın sorular da herkesin verdiği cevaplarla birlikte silinir."]
    ])
    func textSaysPublishedQuestionsAreDeleted(key: String, expected: [String]) throws {
        let text = try text(for: key, language: expected[0])

        #expect(text.hasSuffix(expected[1]), "\(key) (\(expected[0])) reads \"\(text)\"")
    }

    /// functions/accountDeletion.js removes them too, so both screens name them.
    @Test(arguments: ["profile.deleteAccount.message", "profile.deleteSheet.warningBody"], [
        ["en", "question lists"],
        ["tr", "soru listeleri"]
    ])
    func textNamesTheQuestionLists(key: String, expected: [String]) throws {
        let text = try text(for: key, language: expected[0])

        #expect(text.contains(expected[1]), "\(key) (\(expected[0])) reads \"\(text)\"")
    }

    private func text(for key: String, language: String) throws -> String {
        let url = URL(filePath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "TTB/Localizable.xcstrings")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url))
        let catalog = try #require(json as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: Any])
        let entry = try #require(strings[key] as? [String: Any])
        let localizations = try #require(entry["localizations"] as? [String: Any])
        let localization = try #require(localizations[language] as? [String: Any])
        let unit = try #require(localization["stringUnit"] as? [String: Any])
        return try #require(unit["value"] as? String)
    }
}
