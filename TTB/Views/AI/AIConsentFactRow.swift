import SwiftUI

/// One "what is sent / what is not sent" line of the AI permission sheet.
struct AIConsentFactRow: View {
    let systemImage: String
    let title: LocalizedStringResource
    let detail: LocalizedStringResource

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)

                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(Color.accentColor)
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    AIConsentFactRow(
        systemImage: "arrow.up.circle.fill",
        title: .aiConsentSentTitle,
        detail: .aiConsentSentDetail
    )
    .padding()
}
