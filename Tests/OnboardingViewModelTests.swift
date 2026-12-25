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
}
