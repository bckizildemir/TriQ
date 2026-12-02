import Foundation
import Testing
@testable import TTB

/// A share with no name must not show the server's English defaults ("TriQ user", "Question list")
/// to a Turkish receiver. Expected texts come from the catalog, so the tests hold in any run language.
struct ShareFallbackNamesTests {
    @Test(arguments: [nil, "TriQ user"] as [String?])
    func aMissingOrServerDefaultUserNameIsLocalized(raw: String?) {
        #expect(ShareFallbackNames.userName(from: raw) == String(localized: "listShare.fallback.senderName"))
    }

    @Test(arguments: [nil, "Question list"] as [String?])
    func aMissingOrServerDefaultListNameIsLocalized(raw: String?) {
        #expect(ShareFallbackNames.listName(from: raw) == String(localized: "listShare.fallback.listName"))
    }

    @Test func aRealNameIsKept() {
        #expect(ShareFallbackNames.userName(from: "Ada") == "Ada")
        #expect(ShareFallbackNames.listName(from: "Friends") == "Friends")
    }

    @Test func onlyTheExactServerDefaultIsMapped() {
        #expect(ShareFallbackNames.listName(from: "My question list") == "My question list")
        #expect(ShareFallbackNames.userName(from: "TriQ user 2") == "TriQ user 2")
    }

    @Test func aShareDocumentWithoutNamesGetsTheLocalizedDefaults() throws {
        let share = try #require(QuestionListShare.fromFirestore(["ownerId": "owner"], id: "s1"))

        #expect(share.ownerDisplayName == ShareFallbackNames.defaultUserName)
        #expect(share.listName == ShareFallbackNames.defaultListName)
    }

    @Test func aShareDocumentWithTheServerDefaultsGetsTheLocalizedDefaults() throws {
        let share = try #require(QuestionListShare.fromFirestore([
            "ownerId": "owner",
            "ownerDisplayName": "TriQ user",
            "listName": "Question list",
        ], id: "s1"))

        #expect(share.ownerDisplayName == ShareFallbackNames.defaultUserName)
        #expect(share.listName == ShareFallbackNames.defaultListName)
    }

    @Test func aRecipientWithoutANameGetsTheLocalizedDefault() throws {
        let recipient = try #require(QuestionListShareRecipient.fromFirestore(
            ["recipientDisplayName": "TriQ user"],
            id: "r1",
            shareId: "s1"
        ))

        #expect(recipient.recipientDisplayName == ShareFallbackNames.defaultUserName)
    }
}
