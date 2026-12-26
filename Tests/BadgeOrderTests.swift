import Foundation
import Testing
@testable import TTB

/// The server lists badge definitions by document id. The profile shows them in the order of the
/// app's own `BadgeDefinitions.json`.
@MainActor
struct BadgeOrderTests {
    @Test func serverBadgesFollowTheOrderOfTheAppsFile() async throws {
        let model = BadgeModel(store: ListingBadgeStore(ids: [
            "fifty_answers", "first_answer", "five_answers", "ten_answers", "twentyfive_answers"
        ]))

        let ids = try await model.badgeDefinitionIDsForTesting()

        #expect(ids == [
            "first_answer", "five_answers", "ten_answers", "twentyfive_answers", "fifty_answers"
        ])
    }

    @Test func badgesTheAppDoesNotKnowComeLastInServerOrder() async throws {
        let model = BadgeModel(store: ListingBadgeStore(ids: [
            "a_new_badge", "five_answers", "b_new_badge", "first_answer"
        ]))

        let ids = try await model.badgeDefinitionIDsForTesting()

        #expect(ids == ["first_answer", "five_answers", "a_new_badge", "b_new_badge"])
    }
}

/// Lists one complete definition per id, in the order given.
private struct ListingBadgeStore: BadgeStoring {
    let ids: [String]

    func getBadgeDefinitionDocuments() async throws -> [(id: String, data: [String: Any])] {
        ids.map { ($0, ["title": $0, "description": $0, "icon": "star", "requirement": $0]) }
    }

    func observeUserDocument(
        userId: String,
        onChange: @escaping (Result<[String: Any]?, Error>) -> Void
    ) -> BadgeUserListening {
        NoListening()
    }
}

private struct NoListening: BadgeUserListening {
    func remove() {}
}
