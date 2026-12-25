import Foundation

/// One person the user blocked.
struct BlockedPerson: Identifiable, Equatable, Codable {
    /// The blocked person's user id.
    let id: String
    /// The name shown with the content when the user blocked it. `nil` for a block written before the
    /// server kept it, and for content that showed no name.
    var displayName: String?
    let blockedAt: Date?
}
