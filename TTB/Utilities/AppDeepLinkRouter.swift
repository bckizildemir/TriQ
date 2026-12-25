import Foundation
import os

struct SharedQuestionDeepLink: Identifiable, Equatable {
    let questionId: String

    var id: String {
        questionId
    }
}

struct SharedQuestionListDeepLink: Identifiable, Equatable {
    let shareCode: String

    var id: String {
        shareCode
    }
}

struct AcceptedQuestionListShareNavigationRequest: Identifiable, Equatable {
    let shareId: String

    var id: String {
        shareId
    }
}

@MainActor
final class AppDeepLinkRouter: ObservableObject {
    /// Which web hosts this router opens links from (`AppWebHost.acceptedHosts(for:)`).
    let environment: FirebaseEnvironment
    private let opensListLinks: Bool

    init(environment: FirebaseEnvironment = .current, opensListLinks: Bool = ListSharing.isEnabled) {
        self.environment = environment
        self.opensListLinks = opensListLinks
    }

    /// The link on screen. Presentation binds to these two; only one is ever set at a time.
    @Published var sharedQuestion: SharedQuestionDeepLink? {
        didSet {
            promotePendingLinkIfIdle(closed: oldValue.map(PendingLink.question))
        }
    }
    @Published var sharedQuestionList: SharedQuestionListDeepLink? {
        didSet {
            if oldValue != sharedQuestionList {
                let code = DeepLinkLog.shortCode(sharedQuestionList?.shareCode ?? oldValue?.shareCode ?? "")
                let verb = sharedQuestionList == nil ? "cleared" : "set"
                DeepLinkLog.logger.notice("list sheet item \(verb, privacy: .public) code=\(code, privacy: .public)")
            }
            promotePendingLinkIfIdle(closed: oldValue.map(PendingLink.questionList))
        }
    }
    @Published var acceptedQuestionListShareDetail: AcceptedQuestionListShareNavigationRequest?

    /// A list invite that arrived during onboarding, or was open when onboarding began. It is kept,
    /// not shown: accepting a list in the middle of onboarding is not allowed. It opens the moment
    /// onboarding ends. The latest invite wins. Kept in memory only, so quitting the app drops it.
    private(set) var heldQuestionList: SharedQuestionListDeepLink?

    /// Where the signed-in root is on its way into the main screen. `AuthenticatedRootView` sets it.
    enum OnboardingPhase: Equatable {
        /// The main screen is up, or no one is signed in.
        case idle
        /// The root still loads whether onboarding must run (a launch, or a guest linking an account).
        case loading
        /// The onboarding flow is on screen.
        case running
        /// The main screen is up, but it still has a screen of its own to show: the analytics consent
        /// prompt, a `.sheet` of `MainTabView`. UIKit lets a root controller present one modal at a
        /// time, so a list sheet released in the same moment races that prompt, and the one that
        /// loses is dropped (or taken along when the other closes). The invite waits until the
        /// prompt has been answered AND has finished leaving the screen: the answer lowers
        /// `needsConsentDecision` at once, but UIKit is still dismissing the prompt for a moment, and
        /// a sheet presented in that moment is refused or carried off with it.
        case settling

        /// The phase the signed-in root is in, from the facts it knows. `isConsentPromptOnScreen`
        /// stays true from the prompt appearing until its dismissal has completed.
        init(
            isLoading: Bool,
            shouldShowOnboarding: Bool,
            needsConsentDecision: Bool,
            isConsentPromptOnScreen: Bool
        ) {
            if isLoading {
                self = .loading
            } else if shouldShowOnboarding {
                self = .running
            } else if needsConsentDecision || isConsentPromptOnScreen {
                self = .settling
            } else {
                self = .idle
            }
        }
    }

    /// List invites wait while this is not `.idle`; question links do not. A list sheet already open
    /// closes only when the phase becomes `.running`: while it merely loads (a guest linking an
    /// account) or settles, the user is not in onboarding, so the open sheet stays.
    var onboardingPhase = OnboardingPhase.idle {
        didSet {
            guard oldValue != onboardingPhase else { return }
            DeepLinkLog.logger.notice(
                "phase \(String(describing: oldValue), privacy: .public) -> \(String(describing: self.onboardingPhase), privacy: .public)"
            )
            switch onboardingPhase {
            case .idle:
                releaseHeldQuestionList()
            case .running:
                holdOpenQuestionList()
            case .loading, .settling:
                break
            }
        }
    }

    private var isOnboardingActive: Bool {
        onboardingPhase != .idle
    }

    private enum PendingLink: Equatable {
        case question(SharedQuestionDeepLink)
        case questionList(SharedQuestionListDeepLink)
    }

    /// A link that arrived while another one was on screen. The latest one wins.
    private var pendingLink: PendingLink?

    /// A link that arrives while another is on screen waits here, so the open screen is never torn
    /// down under the user (its draft guard needs a normal close). It shows when that one closes.
    func handle(_ url: URL) {
        if let shareCode = Self.questionListShareCode(from: url, environment: environment) {
            guard opensListLinks else { return }
            present(.questionList(SharedQuestionListDeepLink(shareCode: shareCode)))
            return
        }

        guard let questionId = Self.questionId(from: url, environment: environment) else { return }
        present(.question(SharedQuestionDeepLink(questionId: questionId)))
    }

    /// A list sheet already on screen when onboarding starts (a link opened on the sign-in screen,
    /// then the user signed up) closes and waits, so Accept is never live over onboarding.
    private func holdOpenQuestionList() {
        guard let openList = sharedQuestionList else { return }
        DeepLinkLog.logger.notice("hold: open list sheet code=\(DeepLinkLog.shortCode(openList.shareCode), privacy: .public)")
        heldQuestionList = openList
        sharedQuestionList = nil
    }

    private func releaseHeldQuestionList() {
        guard let link = heldQuestionList else { return }
        heldQuestionList = nil
        // A link parked behind an open screen arrived after the held one (a link only parks while
        // something is open, and a list is only held while nothing was), so the newest wins.
        guard pendingLink == nil else {
            DeepLinkLog.logger.notice("release: held list dropped, a newer link is parked")
            return
        }
        DeepLinkLog.logger.notice("release: held list code=\(DeepLinkLog.shortCode(link.shareCode), privacy: .public)")
        present(.questionList(link))
    }

    private func present(_ link: PendingLink) {
        // The same link again is already on screen. Parking it would re-show it the moment the
        // user closes it, in the same call, where the presentation cannot restart.
        switch link {
        case .question(let deepLink) where deepLink == sharedQuestion:
            return
        case .questionList(let deepLink) where deepLink == sharedQuestionList:
            return
        default:
            break
        }
        if sharedQuestion != nil || sharedQuestionList != nil {
            pendingLink = link
            return
        }
        show(link)
    }

    private func show(_ link: PendingLink) {
        switch link {
        case .question(let deepLink):
            sharedQuestion = deepLink
        case .questionList(let deepLink):
            // Every route to the screen (a fresh link, a promoted pending one) ends here.
            if isOnboardingActive {
                DeepLinkLog.logger.notice(
                    "hold: list link code=\(DeepLinkLog.shortCode(deepLink.shareCode), privacy: .public) phase=\(String(describing: self.onboardingPhase), privacy: .public)"
                )
                heldQuestionList = deepLink
            } else {
                sharedQuestionList = deepLink
            }
        }
    }

    private func promotePendingLinkIfIdle(closed: PendingLink?) {
        guard sharedQuestion == nil, sharedQuestionList == nil, let link = pendingLink else { return }
        pendingLink = nil
        // Never bring back the link that just closed: the property would be set again within the
        // same call, so the presentation would not restart and the link would hold the router.
        guard link != closed else { return }
        show(link)
    }

    func requestAcceptedQuestionListShareDetail(shareId: String) {
        let shareId = shareId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !shareId.isEmpty else { return }
        acceptedQuestionListShareDetail = AcceptedQuestionListShareNavigationRequest(shareId: shareId)
    }

    func consumeAcceptedQuestionListShareDetail(_ request: AcceptedQuestionListShareNavigationRequest) {
        guard acceptedQuestionListShareDetail == request else { return }
        acceptedQuestionListShareDetail = nil
    }

    static func questionId(from url: URL, environment: FirebaseEnvironment = .current) -> String? {
        guard isSupportedWebHost(url.host, environment: environment) || url.scheme == "ttbp" else {
            return nil
        }

        let components = routeComponents(from: url)
        guard components.count >= 2, components[0] == "q" else {
            return nil
        }

        let questionId = components[1].trimmingCharacters(in: .whitespacesAndNewlines)
        return questionId.isEmpty ? nil : questionId
    }

    static func questionListShareCode(from url: URL, environment: FirebaseEnvironment = .current) -> String? {
        guard isSupportedWebHost(url.host, environment: environment) || url.scheme == "ttbp" else {
            return nil
        }

        let components = routeComponents(from: url)
        let rawShareCode: String?
        if components.count >= 3, components[0] == "share", components[1] == "lists" {
            rawShareCode = components[2]
        } else if components.count >= 2, components[0] == "l" {
            rawShareCode = components[1]
        } else {
            rawShareCode = nil
        }

        let shareCode = (rawShareCode?.removingPercentEncoding ?? rawShareCode ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return shareCode.isEmpty ? nil : shareCode
    }

    /// A Release build opens `triq.web.app` and the two older production hosts; a Debug build opens
    /// only the staging site (`AppWebHost`).
    private static func isSupportedWebHost(_ host: String?, environment: FirebaseEnvironment) -> Bool {
        guard let host else { return false }
        return AppWebHost.acceptedHosts(for: environment).contains(host)
    }

    private static func routeComponents(from url: URL) -> [String] {
        var components = url.pathComponents.filter { $0 != "/" }
        if url.scheme == "ttbp", let host = url.host, !host.isEmpty {
            components.insert(host, at: 0)
        }
        return components
    }
}
