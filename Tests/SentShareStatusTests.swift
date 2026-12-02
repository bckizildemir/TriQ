import Foundation
import Testing
@testable import TTB

/// The sender's badge, link line and "waiting for replies" state all come from one mapping.
struct SentShareStatusTests {
    @Test(arguments: [
        (QuestionListShareStatus.revoked, true, 0, SentShareStatus.revoked),
        (QuestionListShareStatus.revoked, false, 3, SentShareStatus.revoked),
        (QuestionListShareStatus.unknown, true, 0, SentShareStatus.revoked),
        (QuestionListShareStatus.active, false, 0, SentShareStatus.linkOff),
        (QuestionListShareStatus.active, false, 3, SentShareStatus.linkOff),
        (QuestionListShareStatus.active, true, 0, SentShareStatus.awaiting),
        (QuestionListShareStatus.active, true, 1, SentShareStatus.compare)
    ])
    func statusFollowsShareStateInOrder(
        status: QuestionListShareStatus,
        isLinkEnabled: Bool,
        acceptedCount: Int,
        expected: SentShareStatus
    ) {
        let share = Self.makeShare(status: status, isLinkEnabled: isLinkEnabled, acceptedCount: acceptedCount)

        #expect(SentShareStatus(share: share) == expected)
    }

    @Test func onlyALiveLinkWithNoRecipientsIsWaiting() {
        #expect(SentShareStatus.awaiting.isWaitingForRecipients)
        #expect(!SentShareStatus.compare.isWaitingForRecipients)
        #expect(!SentShareStatus.linkOff.isWaitingForRecipients)
        #expect(!SentShareStatus.revoked.isWaitingForRecipients)
    }

    @Test func linkLineSaysActiveForEveryLiveLink() {
        let keys = [SentShareStatus.awaiting, .compare, .linkOff, .revoked].map { "\($0.linkStatusTitle.key)" }

        #expect(keys[0] == keys[1])
        #expect(keys[2] != keys[0])
        #expect(keys[3] != keys[2])
    }

    static func makeShare(
        status: QuestionListShareStatus,
        isLinkEnabled: Bool,
        acceptedCount: Int
    ) -> QuestionListShare {
        QuestionListShare(
            id: "share-1",
            ownerId: "owner",
            ownerDisplayName: "Berke",
            sourceListId: "list-1",
            listName: "Movies",
            questionIds: ["q1", "q2"],
            includeOwnerAnswers: true,
            ownerAnswerSnapshots: [:],
            shareCode: "code",
            recipientCap: QuestionListShare.defaultRecipientCap,
            acceptedRecipientCount: acceptedCount,
            status: status,
            isLinkEnabled: isLinkEnabled,
            createdAt: Date(timeIntervalSince1970: 0),
            updatedAt: Date(timeIntervalSince1970: 0)
        )
    }
}

/// Disable, regenerate and revoke each ask first; the menu enables them under the same rules the
/// server applies.
struct OwnedShareLinkActionTests {
    @Test(arguments: OwnedShareLinkAction.allCases)
    func everyLinkActionHasItsOwnConfirmationText(action: OwnedShareLinkAction) {
        for resource in [action.confirmationTitle, action.confirmationMessage, action.confirmationActionTitle] {
            let key = "\(resource.key)"
            let text = String(localized: resource)

            #expect(!text.isEmpty)
            // A symbol key missing from the catalog resolves to itself. (The action title is an English
            // key that may equal its English text, so only symbol keys can be checked this way.)
            if key.hasPrefix("listShare.") {
                #expect(text != key, "\(key) is not in the catalog")
            }
        }
    }

    @Test func confirmationsDifferPerAction() {
        let titles = OwnedShareLinkAction.allCases.map { "\($0.confirmationTitle.key)" }
        let messages = OwnedShareLinkAction.allCases.map { "\($0.confirmationMessage.key)" }

        #expect(Set(titles).count == OwnedShareLinkAction.allCases.count)
        #expect(Set(messages).count == OwnedShareLinkAction.allCases.count)
    }

    @Test func revokeAndRegenerateAreDestructiveDisableIsNot() {
        #expect(OwnedShareLinkAction.revoke.isDestructive)
        #expect(OwnedShareLinkAction.regenerate.isDestructive)
        #expect(!OwnedShareLinkAction.disable.isDestructive)
    }

    @Test(arguments: OwnedShareLinkAction.allCases)
    func nothingChangesOnARevokedShare(action: OwnedShareLinkAction) {
        let share = SentShareStatusTests.makeShare(status: .revoked, isLinkEnabled: true, acceptedCount: 0)

        #expect(!action.isAvailable(for: share))
    }

    @Test func aLinkThatIsAlreadyOffCannotBeSwitchedOffAgain() {
        let off = SentShareStatusTests.makeShare(status: .active, isLinkEnabled: false, acceptedCount: 0)

        #expect(!OwnedShareLinkAction.disable.isAvailable(for: off))
        #expect(OwnedShareLinkAction.regenerate.isAvailable(for: off))
        #expect(OwnedShareLinkAction.revoke.isAvailable(for: off))
    }

    @Test(arguments: OwnedShareLinkAction.allCases)
    func everyActionIsAvailableOnALiveShare(action: OwnedShareLinkAction) {
        let live = SentShareStatusTests.makeShare(status: .active, isLinkEnabled: true, acceptedCount: 2)

        #expect(action.isAvailable(for: live))
    }
}
