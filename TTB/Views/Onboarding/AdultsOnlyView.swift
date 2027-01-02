import SwiftUI

/// What someone under 18 sees instead of the app. The only way out is the support page, so an account made earlier can
/// still be deleted.
struct AdultsOnlyView: View {
    var body: some View {
        AgeNoticeLayout(title: .ageGateAdultsOnlyTitle, message: .ageGateAdultsOnlyMessage) {
            if let supportURL = AppConfig.supportURL {
                Link(destination: supportURL) {
                    Text(.ageGateAdultsOnlySupport)
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("age-gate-support-link")
            }
        }
        .accessibilityIdentifier("age-gate-adults-only")
    }
}

#Preview {
    AdultsOnlyView()
}
