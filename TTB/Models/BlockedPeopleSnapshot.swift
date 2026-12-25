import Foundation

/// One delivery of the block list.
struct BlockedPeopleSnapshot: Equatable {
    let people: [BlockedPerson]
    /// False for a list from the device's cache, and while an unblock still waits for the server.
    let isConfirmed: Bool
}
