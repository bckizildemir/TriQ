import Foundation
import Testing
@testable import TTB

@MainActor
struct OnboardingViewModelTests {
    @Test func analyticsStepSitsBetweenSharingAndPermissions() {
        #expect(OnboardingStep.sharing.next == .analytics)
        #expect(OnboardingStep.analytics.next == .permissions)
        #expect(OnboardingStep.analytics.isFinalStep == false)
        #expect(OnboardingStep.analytics.canSkip)
    }

    @Test(arguments: [OnboardingStep.welcome, .example, .value, .sharing, .analytics])
    func continueIsEnabledOnEarlierStepsWithoutLegalAcceptance(step: OnboardingStep) {
        let viewModel = OnboardingViewModel()
        viewModel.currentStep = step

        #expect(viewModel.hasAcceptedLegal == false)
        #expect(viewModel.isPrimaryActionEnabled)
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

        #expect(viewModel.pendingStep == .sharing)
        #expect(viewModel.isMovingBack == false)
        #expect(viewModel.currentStep == .value)

        viewModel.commit(.sharing)

        #expect(viewModel.currentStep == .sharing)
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

        #expect(viewModel.pendingStep == .sharing)
        #expect(viewModel.isMovingBack == false)

        // Still dropped after the commit, until the slide ends.
        viewModel.commit(.sharing)
        viewModel.goBack()
        #expect(viewModel.pendingStep == nil)

        viewModel.finishStepChange()
        viewModel.goBack()
        #expect(viewModel.pendingStep == .value)
        #expect(viewModel.isMovingBack)
    }

    @Test("Not now after Allow and Back takes the permission back", .bug("https://github.com/bckizildemir/TriQ/issues/372"))
    func notNowAfterAllowAndBackTakesThePermissionBack() throws {
        let store = try makeConsentStore()
        let consent = AnalyticsConsentModel(store: store, service: NoOpAnalyticsService())
        let viewModel = OnboardingViewModel()
        viewModel.currentStep = .analytics
        consent.allow()

        viewModel.postponeAnalytics(consent)

        #expect(store.consent == .undetermined)
        #expect(consent.isGranted == false)
        #expect(consent.needsDecision, "Home asks once more")
        #expect(viewModel.pendingStep == .permissions)
    }

    /// The answer belongs to the device, so a new guest can reach this step with an old "no" saved.
    @Test func notNowKeepsAnEarlierFirmNo() throws {
        let store = try makeConsentStore()
        let consent = AnalyticsConsentModel(store: store, service: NoOpAnalyticsService())
        let viewModel = OnboardingViewModel()
        viewModel.currentStep = .analytics
        consent.decline()

        viewModel.postponeAnalytics(consent)

        #expect(store.consent == .denied)
        #expect(consent.needsDecision == false, "Home must not ask again")
        #expect(viewModel.pendingStep == .permissions)
    }

    private func makeConsentStore() throws -> AnalyticsConsentStore {
        let defaults = try #require(UserDefaults(suiteName: "OnboardingViewModelTests-\(UUID().uuidString)"))
        return AnalyticsConsentStore(userDefaults: defaults)
    }
}
