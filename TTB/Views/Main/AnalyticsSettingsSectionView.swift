import SwiftUI

/// The Profile switch for anonymous usage data. Turning it off stops sending at once and forgets
/// the anonymous id (`AnalyticsConsentModel` calls `optOut` and `reset` through the service).
struct AnalyticsSettingsSectionView: View {
    @EnvironmentObject private var analyticsConsent: AnalyticsConsentModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "profile.section.analytics"))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.horizontal, 20)

            VStack(spacing: 0) {
                Toggle(isOn: toggleBinding) {
                    Text(String(localized: "profile.analytics.share"))
                        .font(.body)
                }
                .toggleStyle(.switch)
                .padding(.vertical, 12)
                .padding(.horizontal, 20)
                .accessibilityIdentifier("profile-analytics-toggle")
            }
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 16)

            Text(String(localized: "profile.analytics.footer"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 20)
        }
    }

    private var toggleBinding: Binding<Bool> {
        Binding(
            get: { analyticsConsent.isGranted },
            set: { newValue in
                if newValue {
                    analyticsConsent.allow()
                } else {
                    analyticsConsent.decline()
                }
            }
        )
    }
}
