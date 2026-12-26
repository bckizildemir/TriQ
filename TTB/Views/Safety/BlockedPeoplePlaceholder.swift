import SwiftUI

/// What the blocked people screen shows while it has no row: loading, an error or an empty list.
struct BlockedPeoplePlaceholder: View {
    let listState: ContentSafetyStore.ListState
    let onRetry: () -> Void

    var body: some View {
        switch listState {
        case .loading:
            ProgressView()
                .accessibilityLabel(String(localized: "common.loading"))
        case .failed:
            ContentUnavailableView {
                Label(String(localized: .blockedPeopleFailedTitle), systemImage: "wifi.exclamationmark")
            } actions: {
                Button(String(localized: "common.retry"), action: onRetry)
            }
        case .loaded, .signedOut:
            ContentUnavailableView {
                Label(String(localized: .blockedPeopleEmptyTitle), systemImage: "hand.raised")
            } description: {
                Text(.blockedPeopleEmptyBody)
            }
        }
    }
}

#Preview {
    BlockedPeoplePlaceholder(listState: .loaded) {}
}
