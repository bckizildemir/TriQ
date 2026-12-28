import SwiftUI

extension ToastCenter {
    /// Celebrates every new badge in one toast. Waits for a toast that is up, and counts the badges
    /// as seen only when this one was.
    func celebrateNewBadges(of badgeModel: BadgeModel) {
        let badges = badgeModel.newBadges
        guard currentToast == nil, let newest = badges.first, let userId = badgeModel.shownUserId else { return }
        let badgeIDs = Set(badges.map(\.id))

        show(
            AppToast(
                title: String(localized: "badge.unlock.title"),
                subtitle: names(of: badges, newest: newest),
                style: .badge(systemImage: newest.icon),
                accessibilityIdentifier: "badge-unlock-toast",
                onSeen: { [weak badgeModel] in
                    badgeModel?.celebrationWasSeen(of: badgeIDs, by: userId)
                }
            )
        )
        Haptics.playSuccess(for: "badge-unlock-success")
    }

    /// The toast has room for two names. A new installation can bring every earned badge at once.
    private func names(of badges: [Badge], newest: Badge) -> String {
        guard badges.count > 2 else {
            return badges.map(\.title).formatted(.list(type: .and).locale(AppLocalization.currentLocale))
        }
        return String(
            format: String(localized: "badge.unlock.newestAndMore"),
            locale: AppLocalization.currentLocale,
            newest.title, badges.count - 1
        )
    }
}

/// Raises the badge toast when a badge arrives, and again when a toast that was in its way is gone
/// or the app is back in the foreground.
private struct BadgeCelebrationToastModifier: ViewModifier {
    // Observed, not merely captured: `onChange` only sees a new value if this body runs again.
    @ObservedObject var badgeModel: BadgeModel
    @ObservedObject var toastCenter: ToastCenter
    let isEnabled: Bool
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: isWaiting, initial: true) { _, isWaiting in
                if isWaiting { toastCenter.celebrateNewBadges(of: badgeModel) }
            }
    }

    private var isWaiting: Bool {
        isEnabled && scenePhase == .active && toastCenter.currentToast == nil && !badgeModel.newBadges.isEmpty
    }
}

extension View {
    func badgeCelebrationToast(
        badgeModel: BadgeModel, toastCenter: ToastCenter, isEnabled: Bool
    ) -> some View {
        modifier(
            BadgeCelebrationToastModifier(
                badgeModel: badgeModel, toastCenter: toastCenter, isEnabled: isEnabled
            )
        )
    }
}
