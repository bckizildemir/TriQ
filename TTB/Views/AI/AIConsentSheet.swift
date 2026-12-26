import SwiftUI

/// Asks before any of the user's text goes to the AI company. It opens on a tap on an AI button;
/// swiping it away is no answer, and nothing is sent.
struct AIConsentSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AIConsentModel.self) private var consent: AIConsentModel?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Image(systemName: "sparkles")
                    .font(.largeTitle)
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)

                Text(.aiConsentTitle)
                    .font(.title.bold())
                    .foregroundStyle(Color.theme.text)
                    .accessibilityAddTraits(.isHeader)

                Text(.aiConsentBody(AppConfig.aiCompanyName))
                    .foregroundStyle(.secondary)

                AIConsentFactRow(
                    systemImage: "arrow.up.circle.fill",
                    title: .aiConsentSentTitle,
                    detail: .aiConsentSentDetail
                )

                AIConsentFactRow(
                    systemImage: "lock.circle.fill",
                    title: .aiConsentNotSentTitle,
                    detail: .aiConsentNotSentDetail
                )

                Text(.aiConsentPictures)
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Text(.aiConsentFooter)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .safeAreaInset(edge: .bottom) {
            VStack {
                Button(action: allow) {
                    Text(.aiConsentAllow)
                        .bold()
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .accessibilityIdentifier("ai-consent-allow-button")

                Button(action: decline) {
                    Text(.aiConsentNotNow)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                }
                .accessibilityIdentifier("ai-consent-not-now-button")
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background(Color.theme.background)
        }
        .background(Color.theme.background)
        .presentationDragIndicator(.visible)
    }

    private func allow() {
        consent?.isAllowed = true
        dismiss()
    }

    private func decline() {
        consent?.isAllowed = false
        dismiss()
    }
}

#Preview {
    AIConsentSheet()
}
