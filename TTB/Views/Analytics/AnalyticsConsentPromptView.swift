import SwiftUI

/// The one-time question shown on Home to people who have not answered yet (existing users, and
/// anyone who chose Not now in onboarding). It cannot be swiped away: both buttons record an answer.
struct AnalyticsConsentPromptView: View {
  @EnvironmentObject private var analyticsConsent: AnalyticsConsentModel
  @State private var tapFilter = HurriedTapFilter(screenAppearedAt: .now)

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        Text("analytics.prompt.title")
          .font(.title.bold())
          .foregroundStyle(Color.theme.text)
          .fixedSize(horizontal: false, vertical: true)

        Text("analytics.consent.body")
          .font(.title3)
          .foregroundStyle(.secondary)
          .fixedSize(horizontal: false, vertical: true)

        AnalyticsConsentDetailsView()
      }
      .padding(24)
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      VStack(spacing: 10) {
        AuthPrimaryChipButton(
          title: String(localized: "onboarding.analytics.allow"),
          isLoading: false,
          loadingAccessibilityLabel: String(localized: "onboarding.analytics.allow"),
          isEnabled: true
        ) {
          // The question opens over the end of the intro, under a finger that may still be tapping.
          if tapFilter.accepts(tapAt: .now) { analyticsConsent.allow() }
        }
        .accessibilityIdentifier("analytics-prompt-allow-button")

        Button(String(localized: "analytics.prompt.decline")) {
          analyticsConsent.decline()
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(.secondary)
        .frame(minHeight: 44)
        .accessibilityIdentifier("analytics-prompt-decline-button")
      }
      .padding(.horizontal, 24)
      .padding(.vertical, 12)
      .background(Color.theme.background)
    }
    .background(Color.theme.background)
    .onAppear { tapFilter = HurriedTapFilter(screenAppearedAt: .now) }
    .interactiveDismissDisabled()
  }
}
