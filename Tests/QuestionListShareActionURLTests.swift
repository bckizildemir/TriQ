import Testing
@testable import TTB

struct QuestionListShareActionURLTests {
    @Test func ownerCannotCopyOrShareDisabledLink() throws {
        let share = try makeShare(status: "active", linkEnabled: false)

        #expect(share.shareURL == nil)
    }

    @Test func ownerCannotCopyOrShareRevokedLink() throws {
        // A persisted code and enabled flag must not override revoked status.
        let share = try makeShare(status: "revoked", linkEnabled: true)

        #expect(share.shareURL == nil)
    }

    @Test func ownerCanCopyOrShareActiveLinkAtRecipientCap() throws {
        let share = try makeShare(status: "active", linkEnabled: true, acceptedRecipientCount: 25)

        // A Debug build links to the staging site, so the host is not a fixed one.
        #expect(share.shareURL?.absoluteString == "https://\(AppWebHost.current)/share/lists/fixture%20code")
        #expect(share.acceptsNewRecipients == false)
    }

    @Test(arguments: [nil as String?, ""])
    func ownerCannotCopyOrShareMissingCode(_ code: String?) throws {
        let share = try makeShare(status: "active", linkEnabled: true, code: code)

        #expect(share.shareURL == nil)
    }

    private func makeShare(
        status: String,
        linkEnabled: Bool,
        acceptedRecipientCount: Int = 0,
        code: String? = "fixture code"
    ) throws -> QuestionListShare {
        var document: [String: Any] = [
            "ownerId": "owner",
            "status": status,
            "isLinkEnabled": linkEnabled,
            "recipientCap": 25,
            "acceptedRecipientCount": acceptedRecipientCount,
        ]
        if let code {
            document["shareCode"] = code
        }
        return try #require(QuestionListShare.fromFirestore(document, id: "share"))
    }
}
