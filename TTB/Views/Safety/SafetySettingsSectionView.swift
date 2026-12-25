import SwiftUI

/// The Profile row that opens the list of blocked people.
struct SafetySettingsSectionView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProfileSectionHeader(title: String(localized: .profileSectionSafety))

            NavigationLink(value: SafetyRoute.blockedPeople) {
                SettingsRowView(
                    icon: "hand.raised.fill",
                    iconColor: .red,
                    title: String(localized: .blockedPeopleTitle)
                )
                .padding(.horizontal, 20)
            }
            .buttonStyle(ScaleButtonStyle())
            .accessibilityIdentifier("profile-blocked-people")
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(.rect(cornerRadius: 12))
            .padding(.horizontal, 16)
        }
    }
}

#Preview {
    NavigationStack {
        SafetySettingsSectionView()
    }
}
