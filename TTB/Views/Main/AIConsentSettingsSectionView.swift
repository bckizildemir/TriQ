import SwiftUI

/// The Profile switch for the AI permission. Turning it off stops the next request at once.
struct AIConsentSettingsSectionView: View {
    @Bindable var consent: AIConsentModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProfileSectionHeader(title: String(localized: .profileSectionAi))

            Toggle(isOn: $consent.isAllowed) {
                Text(.profileAiAllow)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 20)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(.rect(cornerRadius: 12))
            .padding(.horizontal, 16)
            .accessibilityIdentifier("profile-ai-consent-toggle")

            Text(.profileAiFooter(AppConfig.aiCompanyName))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
        }
    }
}

#Preview {
    AIConsentSettingsSectionView(consent: AIConsentModel())
}
