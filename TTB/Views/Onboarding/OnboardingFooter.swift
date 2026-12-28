import SwiftUI

enum OnboardingFooterMetrics {
  static let spacing: CGFloat = 10
  static let horizontalPadding: CGFloat = 24
  static let bottomPadding: CGFloat = 8
}

/// The buttons under every onboarding step.
struct OnboardingFooter: View {
  @ObservedObject var viewModel: OnboardingViewModel
  @EnvironmentObject private var analyticsConsent: AnalyticsConsentModel
  @Environment(\.analytics) private var analytics

  var body: some View {
    VStack(spacing: OnboardingFooterMetrics.spacing) {
      if viewModel.currentStep == .analytics {
        AuthPrimaryChipButton(
          title: String(localized: "onboarding.analytics.allow"),
          isLoading: false,
          loadingAccessibilityLabel: String(localized: "onboarding.analytics.allow"),
          isEnabled: !viewModel.isChangingStep
        ) {
          viewModel.allowAnalytics(analyticsConsent)
        }
        .accessibilityIdentifier("onboarding-analytics-allow-button")

        // Fills the place Continue has on the other pages: a user who keeps tapping there never allows.
        Button {
          viewModel.postponeAnalytics(analyticsConsent)
        } label: {
          Text("onboarding.analytics.notNow")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.secondary)
            .opacity(viewModel.isChangingStep ? 0.4 : 1)
            .frame(maxWidth: .infinity, minHeight: AuthFormMetrics.primaryButtonHeight)
            .contentShape(.rect)
        }
        .disabled(viewModel.isChangingStep)
        .accessibilityIdentifier("onboarding-analytics-not-now-button")
      } else {
        AuthPrimaryChipButton(
          title: viewModel.primaryButtonTitle,
          isLoading: viewModel.isCompleting,
          loadingAccessibilityLabel: String(localized: "onboarding.primaryButton.final"),
          isEnabled: viewModel.isPrimaryActionEnabled
        ) {
          handlePrimaryAction()
        }
        .accessibilityIdentifier("onboarding-continue-button")
      }

      if viewModel.currentStep.isFinalStep {
        OnboardingLegalConsentRow(
          isAccepted: $viewModel.hasAcceptedLegal,
          termsURL: viewModel.termsURL,
          privacyURL: viewModel.privacyURL
        )
      }
    }
    .padding(.horizontal, OnboardingFooterMetrics.horizontalPadding)
    .padding(.top, 16)
    .padding(.bottom, OnboardingFooterMetrics.bottomPadding)
  }

  private func handlePrimaryAction() {
    if viewModel.currentStep.isFinalStep {
      let analytics = analytics
      Task {
        await viewModel.completeOnboarding()
        if !viewModel.shouldShowOnboarding { analytics.capture(.onboardingCompleted) }
      }
    } else {
      viewModel.goToNextStep()
    }
  }
}

struct OnboardingLegalConsentRow: View {
  static let checkboxSize: CGFloat = 24

  @Binding var isAccepted: Bool
  let termsURL: URL?
  let privacyURL: URL?

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Button {
        isAccepted.toggle()
      } label: {
        Image(systemName: isAccepted ? "checkmark.circle.fill" : "circle")
          .font(.body)
          .foregroundStyle(isAccepted ? Color.accentColor : .secondary)
          .frame(width: Self.checkboxSize, height: Self.checkboxSize)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(String(localized: "onboarding.legal.toggleAccessibility"))

      consentText
        .frame(maxWidth: .infinity, alignment: .leading)
        .multilineTextAlignment(.leading)
    }
  }

  private var consentText: some View {
    ViewThatFits(in: .horizontal) {
      inlineLine
      VStack(alignment: .leading, spacing: 4) {
        Text(OnboardingContent.legalInlinePrefix)
          .font(.caption)
          .foregroundStyle(.secondary)
        HStack(spacing: 4) {
          links
        }
        .font(.caption)
      }
    }
  }

  private var inlineLine: some View {
    HStack(spacing: 0) {
      Text(OnboardingContent.legalInlinePrefix + " ")
        .font(.caption)
        .foregroundStyle(.secondary)
      links
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var links: some View {
    HStack(spacing: 4) {
      if let termsURL {
        Link(String(localized: "onboarding.legal.terms"), destination: termsURL)
          .font(.caption.weight(.semibold))
      }

      Text(OnboardingContent.legalMiddle)
        .font(.caption)
        .foregroundStyle(.secondary)

      HStack(spacing: 0) {
        if let privacyURL {
          Link(String(localized: "onboarding.legal.privacy"), destination: privacyURL)
            .font(.caption.weight(.semibold))
        }

        Text(OnboardingContent.legalInlineSuffix)
          .font(.caption)
          .foregroundStyle(.secondary)
      }
    }
  }
}
