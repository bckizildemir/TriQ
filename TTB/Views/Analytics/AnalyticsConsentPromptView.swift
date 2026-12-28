import SwiftUI

/// The one-time question shown on Home to people who have not answered yet (existing users, and
/// anyone who chose Not now in onboarding). It cannot be swiped away: both buttons record an answer.
struct AnalyticsConsentPromptView: View {
  @EnvironmentObject private var analyticsConsent: AnalyticsConsentModel
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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

        AnalyticsConsentDetailsView(showsFootnote: dynamicTypeSize.isAccessibilitySize)
      }
      .padding(24)
    }
    .safeAreaInset(edge: .bottom, spacing: 0) {
      AnalyticsConsentPromptFooter(onAllow: analyticsConsent.allow, onDecline: analyticsConsent.decline)
        .background(Color.theme.background)
    }
    .background(Color.theme.background)
    .interactiveDismissDisabled()
  }
}

/// Two answers of the same size, clear of the place of the last intro button: the question can open
/// under a finger that is still tapping there, and that tap must not answer it.
struct AnalyticsConsentPromptFooter: View {
  static let topPadding: CGFloat = 12
  let onAllow: () -> Void
  let onDecline: () -> Void
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    ClearOfLastIntroButtonLayout {
      answers

      OnboardingLegalConsentRow(
        isAccepted: .constant(false), termsURL: AppConfig.termsURL, privacyURL: AppConfig.privacyURL
      )
      .hidden()

      if !dynamicTypeSize.isAccessibilitySize {
        AnalyticsConsentFootnote()
          .multilineTextAlignment(.center)
      }
    }
    .padding(.horizontal, OnboardingFooterMetrics.horizontalPadding)
    .padding(.top, Self.topPadding)
    .padding(.bottom, OnboardingFooterMetrics.bottomPadding)
  }

  private var answers: some View {
    VStack(spacing: OnboardingFooterMetrics.spacing) {
      AuthPrimaryChipButton(
        title: String(localized: "onboarding.analytics.allow"),
        isLoading: false,
        loadingAccessibilityLabel: String(localized: "onboarding.analytics.allow"),
        action: onAllow
      )
      .accessibilityIdentifier("analytics-prompt-allow-button")

      Button(action: onDecline) {
        Text("analytics.prompt.decline")
          .font(.headline)
          .lineLimit(1)
          .minimumScaleFactor(0.7)
          .foregroundStyle(Color.theme.text)
          .padding(.horizontal, 16)
          .frame(maxWidth: .infinity)
          .frame(height: AuthFormMetrics.primaryButtonHeight)
          .background(Color.theme.secondaryBackground, in: .capsule)
          .contentShape(.capsule)
      }
      .accessibilityIdentifier("analytics-prompt-decline-button")
    }
    // One size for both. Beyond it the longer answer alone would shrink to fit its line.
    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
  }
}

/// Lays out the answers, the legal row of the last intro page (hidden, for its height) and an optional
/// note. The answers go above the place of the last intro button and the note into it. When the text is
/// so large that the answers fit under the button and its legal checkbox, they go there.
private struct ClearOfLastIntroButtonLayout: Layout {
  private struct Measure {
    let answers: CGFloat
    let below: CGFloat
  }

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width = proposal.replacingUnspecifiedDimensions().width
    let measure = measure(subviews, width: width)
    return CGSize(width: width, height: measure.answers + measure.below)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let measure = measure(subviews, width: bounds.width)
    let width = ProposedViewSize(width: bounds.width, height: nil)
    let noteTop = bounds.minY + measure.answers + OnboardingFooterMetrics.spacing
    subviews[0].place(at: bounds.origin, proposal: width)
    subviews[1].place(at: CGPoint(x: bounds.minX, y: noteTop), proposal: width)
    subviews.dropFirst(2).first?.place(at: CGPoint(x: bounds.midX, y: noteTop), anchor: .top, proposal: width)
  }

  private func measure(_ subviews: Subviews, width: CGFloat) -> Measure {
    let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
    let spacing = OnboardingFooterMetrics.spacing
    let legalRow = heights[1]
    if heights[0] + spacing + OnboardingLegalConsentRow.checkboxSize <= legalRow {
      return Measure(answers: heights[0], below: 0)
    }
    let note = heights.dropFirst(2).first ?? 0
    let introButtonPlace = AuthFormMetrics.primaryButtonHeight + spacing + legalRow
    return Measure(answers: heights[0], below: spacing + max(introButtonPlace, note))
  }
}
