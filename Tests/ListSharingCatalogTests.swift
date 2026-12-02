import Foundation
import Testing
@testable import TTB

/// Question list sharing was English-only for Turkish users: 38 catalog keys had no text at all, and
/// several strings were typed as `String` and never reached the catalog. Nothing in the app fails
/// when a key is missing, so the catalog is asserted here. `sourceLanguage` is `tr`, so an entry
/// needs BOTH an `en` and a `tr` text: an entry with only one falls back to the other language.
struct ListSharingCatalogTests {
    /// Keys written as English text in a SwiftUI `Text`, `Label` or `Button` literal.
    private static let literalKeys = [
        "Accept List",
        "Answers are included after you accept.",
        "Compare with",
        "Copy Link",
        "Create Account",
        "Details",
        "Disable Link",
        "Include my text answers",
        "Lists you receive or send with others appear here.",
        "No Questions Yet",
        "No Shared Lists",
        "One link can be accepted by up to %lld permanent-account recipients.",
        "Question list scope",
        "Question Lists",
        "Received",
        "Recipient",
        "Regenerate Link",
        "Remove Shared List",
        "Remove shared list?",
        "Revoke Share",
        "Select a Recipient",
        "Send Answers",
        "Send answers?",
        "Sent",
        "Share Details",
        "Share Link",
        "Share List",
        "Share Not Found",
        "Share Options",
        "Shared List",
        "Shared List Not Found",
        "Sign in with a permanent account to accept shared question lists.",
        "The list questions are snapshotted now. If answers are included, only your current text answers are shared.",
        "This list was shared as empty questions.",
        "This removes the shared list from your account. The owner will no longer see future replies from you.",
        "This shared list is empty. You can keep it accepted and answer questions after they are added to a future shared list.",
        "This shared list may have been revoked.",
        "Your current answers for this shared list will be sent back to the list owner."
    ]

    /// Keys of values that were `String` and are now looked up with `String(localized:)` or a
    /// `LocalizedStringResource`, plus the new sender-side copy.
    private static let symbolKeys = [
        "listShare.badge.open",
        "listShare.badge.replied",
        "listShare.scope.lists",
        "listShare.scope.shared",
        "listShare.column.you",
        "listShare.fallback.sentShare",
        "listShare.fallback.senderName",
        "listShare.sheet.shareButton",
        "listShare.waiting.title",
        "listShare.waiting.body",
        "listShare.error.invalidResponse",
        "listShare.error.missingUser",
        "listShare.error.ownerCannotAccept",
        "listShare.error.notAccepting",
        "listShare.error.ownLink",
        "listShare.error.signIn",
        "listShare.error.limit",
        "listShare.error.noLongerAccepting",
        "listShare.error.network",
        "questionLists.delete.message",
        "questionLists.detail.shareEmptyReason",
        #"%@ shared "%@" with %lld questions on TriQ."#
    ]

    /// Read from the types that own them, so a new status or link action cannot ship without text.
    private static let derivedKeys: [String] = {
        let statusKeys = SentShareStatus.allCases.flatMap { [$0.badgeTitle, $0.linkStatusTitle] }
        let actionKeys = OwnedShareLinkAction.allCases.flatMap {
            [$0.confirmationTitle, $0.confirmationMessage, $0.confirmationActionTitle]
        }
        return (statusKeys + actionKeys).map { "\($0.key)" }
    }()

    private static let allKeys = Array(Set(literalKeys + symbolKeys + derivedKeys)).sorted()

    @Test(arguments: allKeys, ["en", "tr"])
    func listSharingKeyHasTextInEveryLanguage(key: String, language: String) throws {
        let strings = try #require(try catalog()["strings"] as? [String: Any])
        let entry = try #require(strings[key] as? [String: Any], "\(key) is not in Localizable.xcstrings")
        let localizations = try #require(entry["localizations"] as? [String: Any], "\(key) has no localizations")
        let localization = try #require(localizations[language] as? [String: Any], "\(key) has no \(language) text")

        #expect(hasText(localization), "\(key) (\(language)) is empty")
    }

    @Test func deleteMessageWarnsThatSharedLinksStopWorking() throws {
        let strings = try #require(try catalog()["strings"] as? [String: Any])
        let entry = try #require(strings["questionLists.delete.message"] as? [String: Any])
        let localizations = try #require(entry["localizations"] as? [String: Any])

        for language in ["en", "tr"] {
            let localization = try #require(localizations[language] as? [String: Any])
            let value = try #require((localization["stringUnit"] as? [String: Any])?["value"] as? String)
            let marker = language == "en" ? "stop working" : "artık çalışmaz"
            #expect(value.contains(marker), "\(language) delete message does not mention shared links: \(value)")
        }
    }

    /// An empty list cannot be shared, so no text may say it can (#282).
    @Test func catalogHasNoKeyThatPromisesSharingEmptyLists() throws {
        let strings = try #require(try catalog()["strings"] as? [String: Any])

        #expect(!strings.keys.contains { $0.contains("Empty lists can be shared") })
    }

    // MARK: - Catalog

    /// A text, or plural variations that carry their own texts.
    private func hasText(_ localization: [String: Any]) -> Bool {
        if let value = (localization["stringUnit"] as? [String: Any])?["value"] as? String {
            return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return localization["variations"] != nil || localization["substitutions"] != nil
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
