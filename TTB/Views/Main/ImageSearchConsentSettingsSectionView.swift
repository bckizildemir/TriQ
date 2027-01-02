import SwiftUI

/// The Profile switch for "Find Image". Off means the app asks again before the next search.
struct ImageSearchConsentSettingsSectionView: View {
    @Bindable var consent: AIConsentModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProfileSectionHeader(title: String(localized: .questionImageFind))

            Toggle(isOn: $consent.isImageSearchAllowed) {
                Text(.profileImageSearchAllow)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 20)
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(.rect(cornerRadius: 12))
            .padding(.horizontal, 16)
            .accessibilityIdentifier("profile-image-search-consent-toggle")

            Text(.profileImageSearchFooter)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
        }
    }
}

#Preview {
    ImageSearchConsentSettingsSectionView(consent: AIConsentModel())
}
