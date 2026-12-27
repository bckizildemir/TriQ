import Foundation

/// Remembers on this device which earned badges each account has seen celebrated (#264).
struct SeenBadges {
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func ids(for userId: String) -> Set<String> {
        Set(defaults.stringArray(forKey: Self.key(userId)) ?? [])
    }

    func add(_ ids: Set<String>, for userId: String) {
        defaults.set(self.ids(for: userId).union(ids).sorted(), forKey: Self.key(userId))
    }

    private static func key(_ userId: String) -> String {
        "badges.seen.\(userId)"
    }
}
