import SwiftUI

/// Says why other people's questions are missing, and offers to load the block list again. It shows
/// nothing while the list is fine or still on its way.
struct BlockListRetryNotice: View {
    @Environment(ContentSafetyStore.self) private var contentSafety: ContentSafetyStore?

    var body: some View {
        if let contentSafety, contentSafety.needsRetry {
            VStack(alignment: .leading, spacing: 8) {
                Label(String(localized: .safetyBlockListFailed), systemImage: "wifi.exclamationmark")
                    .font(.subheadline)

                Button(String(localized: "common.retry")) {
                    Task { await contentSafety.retry() }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityIdentifier("block-list-retry")
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 12))
            .padding(.horizontal)
        }
    }
}

#Preview {
    BlockListRetryNotice()
        .environment(ContentSafetyStore())
}
