import Foundation
import Testing

/// A question count shown as "\(n) questions" read "1 questions" for one question (#265). Plural
/// forms live in the string catalog, and nothing in the app fails when one is missing, so the
/// catalog is asserted here: each count label needs `one` and `other` forms in English and Turkish.
struct QuestionCountPluralCatalogTests {
    /// Keys of every question-count label: list rows, the add-to-list sheet, the share preview,
    /// the received and sent rows of the shares hub, the accepted-share header and the share text.
    private static let countKeys = [
        "%lld questions",
        "%@ · %lld questions",
        "%@ shared %lld questions.",
        "%lld questions · %lld/%lld accepted",
        #"%@ shared "%@" with %lld questions on TriQ."#
    ]

    @Test(arguments: countKeys, ["en", "tr"])
    func countLabelHasOneAndOtherForms(key: String, language: String) throws {
        let localization = try localization(for: key, language: language)
        let plural = try pluralForms(in: localization)

        #expect(plural["one"] != nil, "\(key) (\(language)) has no `one` form")
        #expect(plural["other"] != nil, "\(key) (\(language)) has no `other` form")
    }

    @Test(arguments: countKeys)
    func englishOneFormIsSingular(key: String) throws {
        let localization = try localization(for: key, language: "en")
        let plural = try pluralForms(in: localization)
        let one = try #require(plural["one"])
        let other = try #require(plural["other"])

        #expect(one.contains("question") && !one.contains("questions"), "`one` form is \"\(one)\"")
        #expect(other.contains("questions"), "`other` form is \"\(other)\"")
    }

    // MARK: - Catalog

    private func localization(for key: String, language: String) throws -> [String: Any] {
        let strings = try #require(try catalog()["strings"] as? [String: Any])
        let entry = try #require(strings[key] as? [String: Any], "\(key) is not in Localizable.xcstrings")
        let localizations = try #require(entry["localizations"] as? [String: Any])

        return try #require(localizations[language] as? [String: Any], "\(key) has no \(language) text")
    }

    /// The `one`/`other` values of the localization's plural variation. A key with more than one
    /// argument keeps it in a substitution; a key with a single argument keeps it on the localization.
    private func pluralForms(in localization: [String: Any]) throws -> [String: String] {
        let variations: [String: Any]
        if let direct = localization["variations"] as? [String: Any] {
            variations = direct
        } else {
            let substitutions = try #require(localization["substitutions"] as? [String: Any])
            let substitution = try #require(substitutions.values.first as? [String: Any])
            variations = try #require(substitution["variations"] as? [String: Any])
        }

        let plural = try #require(variations["plural"] as? [String: Any])
        return plural.compactMapValues { form in
            let unit = (form as? [String: Any])?["stringUnit"] as? [String: Any]
            return unit?["value"] as? String
        }
    }

    private func catalog() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appending(path: "TTB/Localizable.xcstrings")
        let data = try Data(contentsOf: url)

        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
