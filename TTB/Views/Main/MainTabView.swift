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
            )
        ) {
            AnalyticsConsentPromptView()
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
