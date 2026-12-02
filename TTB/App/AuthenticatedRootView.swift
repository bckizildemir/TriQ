import SwiftUI
import UIKit

struct AuthenticatedRootView: View {
  /// Tells `AppRootView` whether the onboarding state is still loading, so its one launch logo
  /// stays over this view until there is a real screen to show.
  @Binding var isLoading: Bool

  @EnvironmentObject private var authModel: AuthModel
  @EnvironmentObject private var deepLinkRouter: AppDeepLinkRouter
  @StateObject private var onboardingViewModel = OnboardingViewModel()

  private var isOnboardingActive: Bool {
    onboardingViewModel.isLoading || onboardingViewModel.shouldShowOnboarding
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
        MainTabView()
      }
    }
    .onChange(of: onboardingViewModel.isLoading, initial: true) { _, newValue in
      isLoading = newValue
    }
    // A list invite waits while onboarding runs (or while we still find out whether it must), and
    // opens once the main screen shows. See `AppDeepLinkRouter.isOnboardingActive`.
    .onChange(of: isOnboardingActive, initial: true) { _, isActive in
      deepLinkRouter.isOnboardingActive = isActive
    }
    .onDisappear {
      deepLinkRouter.isOnboardingActive = false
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
