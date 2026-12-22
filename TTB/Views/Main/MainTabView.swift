import SwiftUI

enum TabSelection: Int {
    case home = 0
    case mostAnswered = 1
    case ai = 2
}

struct MainTabView: View {
    @EnvironmentObject private var deepLinkRouter: AppDeepLinkRouter
    @EnvironmentObject private var notificationService: NotificationService
    @EnvironmentObject private var analyticsConsent: AnalyticsConsentModel
    @State private var selectedTab: TabSelection = .home
    @State private var isShowingAITabDisclosure = false
    private let aiTabDisclosureStore = AITabDisclosureStore()

    /// True from the consent prompt appearing until its dismissal has completed. Answering lowers
    /// `needsDecision` at once, but UIKit is still dismissing the prompt then; the signed-in root
    /// reads this to keep a list invite waiting until the prompt is really gone. A harness that
    /// has no such root passes nothing.
    @Binding private var isConsentPromptOnScreen: Bool

    init(isConsentPromptOnScreen: Binding<Bool> = .constant(false)) {
        _isConsentPromptOnScreen = isConsentPromptOnScreen
    }

    var body: some View {
        TabView(selection: $selectedTab) {
            Tab(String(localized: "main.tabs.home"), systemImage: "lanyardcard.fill", value: TabSelection.home) {
                HomeView()
            }

            Tab(String(localized: "main.tabs.bestOf"), systemImage: "medal.star.fill", value: TabSelection.mostAnswered) {
                MostAnsweredView {
                    selectedTab = .home
                }
            }

            Tab(String(localized: "main.tabs.trio"), systemImage: "sparkles", value: TabSelection.ai) {
                AIView()
            }
        }
        .backport.minimizesTabBarOnScrollDown()
        .background(Color.theme.background)
        .fullScreenCover(isPresented: $isShowingAITabDisclosure) {
            AITabDisclosureView {
                aiTabDisclosureStore.markSeen()
                isShowingAITabDisclosure = false
            }
        }
        .sheet(
            isPresented: Binding(
                get: { notificationService.presentedReleaseID != nil },
                set: { isPresented in
                    if !isPresented {
                        notificationService.presentedReleaseID = nil
                    }
                }
            )
        ) {
            if let releaseID = notificationService.presentedReleaseID {
                ContentReleaseDetailView(releaseID: releaseID)
            }
        }
        .sheet(
            isPresented: Binding(
                get: { shouldShowAnalyticsPrompt },
                set: { _ in }
            ),
            onDismiss: {
                DeepLinkLog.logger.notice("consent prompt dismissed")
                isConsentPromptOnScreen = false
            }
        ) {
            AnalyticsConsentPromptView()
                .onAppear {
                    DeepLinkLog.logger.notice("consent prompt appeared")
                    isConsentPromptOnScreen = true
                }
        }
        // The tab view leaving (a guest linking an account rebuilds it) takes the prompt with it
        // without an `onDismiss`, so the flag must not stay raised.
        .onDisappear {
            isConsentPromptOnScreen = false
        }
        .onAppear {
            // The opaque bar is for before iOS 26; iOS 26 keeps the Liquid Glass bar.
            if #unavailable(iOS 26.0) {
                let appearance = UITabBarAppearance()
                appearance.configureWithOpaqueBackground()
                appearance.backgroundColor = UIColor.secondarySystemBackground

                UITabBar.appearance().standardAppearance = appearance
                UITabBar.appearance().scrollEdgeAppearance = appearance
            }
        }
        .onChange(of: selectedTab) { _, newValue in
            presentAITabDisclosureIfNeeded(for: newValue)
        }
        .onChange(of: deepLinkRouter.acceptedQuestionListShareDetail) { _, request in
            guard request != nil else { return }
            selectedTab = .home
        }
        .tint(.accentColor)
    }

    /// The consent question waits while the AI disclosure or a release sheet is up: two modals on
    /// one view would drop one of them. Both buttons record an answer, so the sheet closes itself.
    private var shouldShowAnalyticsPrompt: Bool {
        analyticsConsent.needsDecision
            && !isShowingAITabDisclosure
            && notificationService.presentedReleaseID == nil
    }

    private func presentAITabDisclosureIfNeeded(for tab: TabSelection) {
        guard tab == .ai else { return }
        guard !isShowingAITabDisclosure else { return }
        guard !aiTabDisclosureStore.hasSeenCurrentVersion else { return }

        isShowingAITabDisclosure = true
    }
}

struct MainTabView_Previews: PreviewProvider {
    static var previews: some View {
        MainTabView()
            .environmentObject(QuestionModel())
            .environmentObject(AnswerModel())
            .environmentObject(FavoriteStore.previews)
            .environmentObject(GuestFavoriteModel())
            .environmentObject(AuthModel())
            .environmentObject(AppDeepLinkRouter())
            .environmentObject(NotificationService.shared)
            .environmentObject(
                AnalyticsConsentModel(
                    store: AnalyticsConsentStore(userDefaults: UserDefaults(suiteName: "analytics.preview") ?? .standard),
                    service: NoOpAnalyticsService(),
                    asksUser: false
                )
            )
    }
}
