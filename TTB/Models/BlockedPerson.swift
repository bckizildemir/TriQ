import Foundation

/// One person the user blocked. The server stores no name with a block, so there is none here.
struct BlockedPerson: Identifiable, Equatable {
    /// The blocked person's user id.
    let id: String
    let blockedAt: Date?
}
