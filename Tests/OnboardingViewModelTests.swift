import Foundation
import Testing
@testable import TTB

@MainActor
struct OnboardingViewModelTests {
    @Test func introShowsFiveStepsWithoutTheSharingPage() {
        let steps = Array(sequence(first: OnboardingStep.welcome, next: \.next))

        #expect(steps == [.welcome, .example, .value, .analytics, .permissions])
        #expect(steps.map(\.progressValue) == [0.2, 0.4, 0.6, 0.8, 1.0])
    }

    @Test func goingBackFromAnalyticsSkipsTheSharingPage() {
        #expect(OnboardingStep.analytics.previous == .value)
        #expect(OnboardingStep.welcome.previous == nil)
    }

    @Test func analyticsStepSitsBetweenValueAndPermissions() {
        #expect(OnboardingStep.value.next == .analytics)
        #expect(OnboardingStep.analytics.next == .permissions)
        #expect(OnboardingStep.analytics.isFinalStep == false)
        #expect(OnboardingStep.analytics.canSkip)
    }

    @Test(arguments: [OnboardingStep.welcome, .example, .value, .analytics])
    func continueIsEnabledOnEarlierStepsWithoutLegalAcceptance(step: OnboardingStep) {
        let viewModel = OnboardingViewModel()
        viewModel.currentStep = step

        #expect(viewModel.hasAcceptedLegal == false)
        #expect(viewModel.isPrimaryActionEnabled)
    }

    /// Seen on a restarted phone: the app stayed on the launch logo for good.
    @Test(.timeLimit(.minutes(1)))
    func loadingEndsWhileTheSystemNeverAnswersAboutNotifications() async {
        let question = TestGate()
        let viewModel = OnboardingViewModel(readNotificationStatus: {
            await question.pass()
            return .authorized
        })

        await viewModel.loadState(for: nil, isAnonymous: false)

        #expect(viewModel.isLoading == false)
        #expect(viewModel.notificationStatus == nil)

        await question.waitUntilStarted()
        question.open()
        while viewModel.notificationStatus != .authorized { await Task.yield() }
    }

    @Test func aLateAnswerDoesNotReplaceANewerOne() async {
        let question = TestGate()
        var answers: [OnboardingPermissionStatus] = [.denied, .authorized]
        let viewModel = OnboardingViewModel(readNotificationStatus: {
            let answer = answers.removeFirst()
            if answer == .denied { await question.pass() }
            return answer
        })
        let first = Task { await viewModel.refreshPermissionStatuses() }
        await question.waitUntilStarted()
        await viewModel.refreshPermissionStatuses()

        question.open()
        await first.value

        #expect(viewModel.notificationStatus == .authorized)
    }

    @Test func finalStepNeedsLegalAcceptance() {
        let viewModel = OnboardingViewModel()
        viewModel.currentStep = .permissions

        #expect(viewModel.isPrimaryActionEnabled == false)

        viewModel.hasAcceptedLegal = true

        #expect(viewModel.isPrimaryActionEnabled)
    }

    @Test func nextPublishesTheTargetAndDirectionWithoutMovingYet() {
        let viewModel = OnboardingViewModel()
        viewModel.currentStep = .value

        viewModel.goToNextStep()

        #expect(viewModel.pendingStep == .analytics)
        #expect(viewModel.isMovingBack == false)
        #expect(viewModel.currentStep == .value)

        viewModel.commit(.analytics)

        #expect(viewModel.currentStep == .analytics)
        #expect(viewModel.pendingStep == nil)
    }

    @Test func skipTargetsPermissionsForward() {
        let viewModel = OnboardingViewModel()

        viewModel.skipToPermissions()

        #expect(viewModel.pendingStep == .permissions)
        #expect(viewModel.isMovingBack == false)
    }

    @Test func backPublishesABackwardsDirection() {
        let viewModel = OnboardingViewModel()
        viewModel.currentStep = .value

        viewModel.goBack()

        #expect(viewModel.pendingStep == .example)
        #expect(viewModel.isMovingBack)
        #expect(viewModel.currentStep == .value)
    }

    @Test func aSecondRequestBeforeTheChangeFinishesIsDropped() {
        let viewModel = OnboardingViewModel()
        viewModel.currentStep = .value

        viewModel.goToNextStep()
        viewModel.goBack()

        #expect(viewModel.pendingStep == .analytics)
        #expect(viewModel.isMovingBack == false)

        // Still dropped after the commit, until the slide ends.
        viewModel.commit(.analytics)
        viewModel.goBack()
        #expect(viewModel.pendingStep == nil)

        viewModel.finishStepChange()
        viewModel.goBack()
        #expect(viewModel.pendingStep == .value)
        #expect(viewModel.isMovingBack)
    }

    /// The slide's end is reported by the view, so a view that goes away meanwhile never reports it.
    @Test func aNewViewEndsTheSlideOfTheFormerOne() {
        let viewModel = OnboardingViewModel()
        viewModel.goToNextStep()

        viewModel.endStepChangeOfFormerView()
        #expect(viewModel.isChangingStep, "The requested step is not shown yet")
        #expect(viewModel.pendingStep == .example)

        viewModel.commit(.example)
        viewModel.endStepChangeOfFormerView()
        #expect(viewModel.isChangingStep == false)
    }

    /// Two fast taps on Continue: the second one landed on Allow while the usage-data page slid in.
    @Test func aTapDuringThePageChangeGivesNoConsent() throws {
        let suite = "OnboardingViewModelTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AnalyticsConsentStore(userDefaults: defaults)
        let consentModel = AnalyticsConsentModel(store: store, service: NoOpAnalyticsService())
        let viewModel = OnboardingViewModel()
        viewModel.currentStep = .value

        viewModel.goToNextStep()
        viewModel.allowAnalytics(consentModel)
        #expect(store.consent == .undetermined, "The usage-data page is not shown yet")

        viewModel.commit(.analytics)
        viewModel.allowAnalytics(consentModel)
        #expect(store.consent == .undetermined, "The usage-data page is still sliding in")

        viewModel.finishStepChange()
        viewModel.allowAnalytics(consentModel)
        #expect(store.consent == .granted)
        #expect(viewModel.pendingStep == .permissions)
    }

    @Test func aTapDuringThePageChangeTakesNoConsentBack() throws {
        let suite = "OnboardingViewModelTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AnalyticsConsentStore(userDefaults: defaults)
        store.save(.granted)
        let consentModel = AnalyticsConsentModel(store: store, service: NoOpAnalyticsService())
        let viewModel = OnboardingViewModel()
        viewModel.currentStep = .value
        viewModel.goToNextStep()
        viewModel.commit(.analytics)

        viewModel.postponeAnalytics(consentModel)
        #expect(store.consent == .granted, "The usage-data page is still sliding in")

        viewModel.finishStepChange()
        viewModel.postponeAnalytics(consentModel)
        #expect(store.consent == .undetermined)
    }

    @Test(arguments: OnboardingStep.allCases.filter { $0 != .analytics })
    func noOtherPageGivesConsent(step: OnboardingStep) throws {
        let suite = "OnboardingViewModelTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AnalyticsConsentStore(userDefaults: defaults)
        let viewModel = OnboardingViewModel()
        viewModel.currentStep = step

        viewModel.allowAnalytics(AnalyticsConsentModel(store: store, service: NoOpAnalyticsService()))

        #expect(store.consent == .undetermined)
        #expect(viewModel.pendingStep == nil)
    }

    /// The answer belongs to the device, so a new guest can reach this step with an old one saved.
    @Test(
        "Not now takes back an Allow, and changes no other saved answer",
        .bug("https://github.com/bckizildemir/TriQ/issues/372"),
        arguments: [
            (saved: AnalyticsConsent.granted, expected: AnalyticsConsent.undetermined, homeAsks: true),
            (saved: .undetermined, expected: .undetermined, homeAsks: true),
            (saved: .denied, expected: .denied, homeAsks: false)
        ]
    )
    func notNowTakesBackOnlyAnAllow(saved: AnalyticsConsent, expected: AnalyticsConsent, homeAsks: Bool) throws {
        let suite = "OnboardingViewModelTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AnalyticsConsentStore(userDefaults: defaults)
        let consentModel = AnalyticsConsentModel(store: store, service: NoOpAnalyticsService())
        consentModel.set(saved)
        let viewModel = OnboardingViewModel()
        viewModel.currentStep = .analytics

        viewModel.postponeAnalytics(consentModel)

        #expect(store.consent == expected)
        #expect(consentModel.isGranted == false)
        #expect(consentModel.needsDecision == homeAsks)
        #expect(viewModel.pendingStep == .permissions)
    }
}
