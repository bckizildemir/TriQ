import os

/// One logger for the shared-link hand-off: the router's phase and hold/release, each present
/// attempt, and every clear. On a simulator the host's `log stream` does not see the app, so run
/// `xcrun simctl spawn <UDID> log stream --predicate 'subsystem == "app.berke.can.kizildemir.ttb" AND category == "deeplink"'`.
///
/// Call sites log at `notice`, not `info`: a default `log stream` shows `notice`, and the system
/// keeps it for a later `log show`, which the hand-off checks need.
///
/// Nothing personal goes in: never a URL, a question id or a full share code.
enum DeepLinkLog {
    static let logger = Logger(subsystem: "app.berke.can.kizildemir.ttb", category: "deeplink")

    /// The first four characters of a share code, enough to tell two invites apart in a log.
    static func shortCode(_ code: String) -> String {
        String(code.prefix(4))
    }
}
