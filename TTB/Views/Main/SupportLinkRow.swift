import SwiftUI

/// The "Feedback" row of Profile, for members and guests. It opens the support page of this build.
struct SupportLinkRow: View {
    var body: some View {
        if let supportURL = AppConfig.supportURL {
            Link(destination: supportURL) {
                SettingsRowView(
                    icon: "envelope",
                    iconColor: .orange,
                    title: String(localized: .profileSettingsFeedback)
                )
                .padding(.horizontal, 20)
            }
            .buttonStyle(ScaleButtonStyle())
            .accessibilityIdentifier("profile-feedback-link")

            Divider()
                .padding(.leading, 76)
        }
    }
}

#Preview {
    VStack(spacing: 0) {
        SupportLinkRow()
    }
}
