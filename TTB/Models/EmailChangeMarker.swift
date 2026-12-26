import Foundation

/// Remembers on this device that a "change email" link was mailed and not seen as finished (#314).
///
/// Opening the link ends every session of the account, often while the app is closed, so the
/// sign-in screen needs this to say why the user is signed out. It holds no email and no user id.
struct EmailChangeMarker {
    private static let key = "emailChange.awaitsConfirmation"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var isSet: Bool { defaults.bool(forKey: Self.key) }

    func set() {
        defaults.set(true, forKey: Self.key)
    }

    func clear() {
        defaults.removeObject(forKey: Self.key)
    }
}
