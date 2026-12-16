import Foundation

/// What the sender's screens say about one share: the badge on a hub row, the link line in the
/// details sheet and the "waiting for replies" state of the detail screen.
///
/// The order of the checks is the meaning: a revoked share is dead whatever its link flag says, and a
/// switched-off link is shown before anyone is counted.
enum SentShareStatus: CaseIterable, Equatable {
    case revoked
    case linkOff
    case awaiting
    case compare

    init(share: QuestionListShare) {
        guard share.status == .active else {
            self = .revoked
            return
        }
        guard share.isLinkEnabled else {
            self = .linkOff
            return
        }
        self = share.acceptedRecipientCount > 0 ? .compare : .awaiting
    }

    /// True while the link is live and nobody has accepted it yet.
    var isWaitingForRecipients: Bool {
        self == .awaiting
    }

    var badgeTitle: LocalizedStringResource {
        switch self {
        case .revoked:
            "listShare.badge.revoked"
        case .linkOff:
            "listShare.badge.linkOff"
        case .awaiting:
            "listShare.badge.awaiting"
        case .compare:
            "listShare.badge.compare"
        }
    }

    var linkStatusTitle: LocalizedStringResource {
        switch self {
        case .revoked:
            "listShare.status.revoked"
        case .linkOff:
            "listShare.status.disabled"
        case .awaiting, .compare:
            "listShare.status.active"
        }
    }
}
