import Foundation

/// The last block list the server confirmed for a user on this device, for a start without a
/// connection.
struct BlockedPeopleStorage {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// `nil` when no list was ever confirmed here, which is not the same as an empty list.
    func people(for userID: String) -> [BlockedPerson]? {
        defaults.data(forKey: Self.key(for: userID)).flatMap {
            try? JSONDecoder().decode([BlockedPerson].self, from: $0)
        }
    }

    func save(_ people: [BlockedPerson], for userID: String) {
        // A list that cannot be encoded must not leave an older one behind.
        defaults.set(try? JSONEncoder().encode(people), forKey: Self.key(for: userID))
    }

    func remove(for userID: String) {
        defaults.removeObject(forKey: Self.key(for: userID))
    }

    private static func key(for userID: String) -> String {
        "confirmedBlockedPeople.\(userID)"
    }
}
