import Foundation

/// A change the sender can make to a share's link. Each one reaches people who already hold the
/// link, so each one is confirmed first, the same way the receiver's "Remove shared list" is.
enum OwnedShareLinkAction: String, Identifiable, CaseIterable {
    case disable
    case regenerate
    case revoke

    var id: String { rawValue }

    /// Mirrors what the server accepts: only an active share can change, and a link that is already
    /// off cannot be switched off again.
    func isAvailable(for share: QuestionListShare) -> Bool {
        switch self {
        case .disable:
            share.status == .active && share.isLinkEnabled
        case .regenerate, .revoke:
            share.status == .active
        }
    }

    /// Regenerate kills the link everyone was sent; revoke takes the list away from everyone.
    var isDestructive: Bool {
        switch self {
        case .disable:
            false
        case .regenerate, .revoke:
            true
        }
    }

    var confirmationTitle: LocalizedStringResource {
        switch self {
        case .disable:
            "listShare.disable.confirmTitle"
        case .regenerate:
            "listShare.regenerate.confirmTitle"
        case .revoke:
            "listShare.revoke.confirmTitle"
        }
    }

    /// One line on what happens to the people who have the link.
    var confirmationMessage: LocalizedStringResource {
        switch self {
        case .disable:
            "listShare.disable.confirmMessage"
        case .regenerate:
            "listShare.regenerate.confirmMessage"
        case .revoke:
            "listShare.revoke.confirmMessage"
        }
    }

    /// The same words as the menu item that opened the confirmation.
    var confirmationActionTitle: LocalizedStringResource {
        switch self {
        case .disable:
            "Disable Link"
        case .regenerate:
            "Regenerate Link"
        case .revoke:
            "Revoke Share"
        }
    }
}
