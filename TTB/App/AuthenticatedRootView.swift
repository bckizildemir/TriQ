import SwiftUI
import UIKit

struct AuthenticatedRootView: View {
  /// Tells `AppRootView` whether the onboarding state is still loading, so its one launch logo
  /// stays over this view until there is a real screen to show.
  @Binding var isLoading: Bool

  @EnvironmentObject private var authModel: AuthModel
  @EnvironmentObject private var deepLinkRouter: AppDeepLinkRouter
  @EnvironmentObject private var analyticsConsent: AnalyticsConsentModel
  @StateObject private var onboardingViewModel = OnboardingViewModel()
  /// Set by `MainTabView` while its consent prompt is on screen, including while it leaves.
  @State private var isConsentPromptOnScreen = false

  private var onboardingPhase: AppDeepLinkRouter.OnboardingPhase {
    AppDeepLinkRouter.OnboardingPhase(
      isLoading: onboardingViewModel.isLoading,
      shouldShowOnboarding: onboardingViewModel.shouldShowOnboarding,
      needsConsentDecision: analyticsConsent.needsDecision,
      isConsentPromptOnScreen: isConsentPromptOnScreen
    )
  }

  var body: some View {
    // No animation on these swaps. A guest who links an account changes `rootTaskID`, which
    // reloads and rebuilds `MainTabView`; a crossfade there could show two tab views at once.
    Group {
      if onboardingViewModel.isLoading {
        // `AppRootView`'s logo covers this.
        Color.theme.background
          .ignoresSafeArea()
      } else if onboardingViewModel.shouldShowOnboarding {
        OnboardingFlowView(viewModel: onboardingViewModel)
      } else {
        MainTabView(isConsentPromptOnScreen: $isConsentPromptOnScreen)
      }
    }
    .onChange(of: onboardingViewModel.isLoading, initial: true) { _, newValue in
      isLoading = newValue
    }
    // A list invite waits while onboarding runs (or while we still find out whether it must), and
    // opens once the main screen shows and its consent prompt, if due, is answered: the prompt and
    // the invite sheet would otherwise present from the same controller at once. See
    // `AppDeepLinkRouter.onboardingPhase`. No `onDisappear`
    // reset: a full-screen question cover removes this view while onboarding is still on screen.
    // `AppRootView` resets the phase when the user really leaves the authenticated root.
    .onChange(of: onboardingPhase, initial: true) { _, phase in
      DeepLinkLog.logger.notice(
        "root phase=\(String(describing: phase), privacy: .public) loading=\(onboardingViewModel.isLoading, privacy: .public) onboarding=\(onboardingViewModel.shouldShowOnboarding, privacy: .public) needsConsent=\(analyticsConsent.needsDecision, privacy: .public) promptOnScreen=\(isConsentPromptOnScreen, privacy: .public)"
      )
      deepLinkRouter.onboardingPhase = phase
    }
    .task(id: rootTaskID) {
      await onboardingViewModel.loadState(
        for: authModel.currentUserId,
        isAnonymous: authModel.isAnonymous
      )
    }
  }

  private var rootTaskID: String {
    "\(authModel.currentUserId ?? "none")-\(authModel.isAnonymous)"
  }
}
