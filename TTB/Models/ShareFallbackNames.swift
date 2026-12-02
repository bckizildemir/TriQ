import Foundation

/// The names a share shows when the data has none. The app's text is Turkish, but the server writes
/// English defaults into a share, a preview and a recipient when a name is missing, and the client
/// used to add its own English ones. Every client-side read goes through here, so no English default
/// reaches a receiver screen.
enum ShareFallbackNames {
    /// What the server writes for a missing owner or recipient name (`functions/questionListShares.js`).
    private static let serverUserName = "TriQ user"
    /// What the server writes for a missing list name.
    private static let serverListName = "Question list"

    static var defaultUserName: String {
        String(localized: "listShare.fallback.senderName")
    }

    static var defaultListName: String {
        String(localized: "listShare.fallback.listName")
    }

    /// The name to show: `raw` unless it is missing or is exactly the server's English default, in
    /// which case the localized default. A person whose chosen name is exactly "TriQ user" gets the
    /// localized default too; the two cannot be told apart, and the words mean the same.
    static func userName(from raw: String?) -> String {
        guard let raw, raw != serverUserName else { return defaultUserName }
        return raw
    }

    /// Same as `userName(from:)` for a list name ("Question list" is the server's default).
    static func listName(from raw: String?) -> String {
        guard let raw, raw != serverListName else { return defaultListName }
        return raw
    }
}
