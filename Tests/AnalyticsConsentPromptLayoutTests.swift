import SwiftUI
import Testing
import UIKit
@testable import TTB

/// The question can open over the last intro page, under a finger that is still tapping its button.
/// Both screens hang their buttons on the bottom edge, so the heights tell where they lie.
@MainActor
struct AnalyticsConsentPromptLayoutTests {
    nonisolated private static let phoneWidths: [CGFloat] = [320, 390, 440]

    @Test(arguments: DynamicTypeSize.allCases, phoneWidths)
    func noAnswerLiesWhereTheLastIntroButtonWas(size: DynamicTypeSize, width: CGFloat) throws {
        let introButtonTop = try heightOfLastIntroFooter(size: size, width: width) - 16
        let introButtonBottom = introButtonTop - AuthFormMetrics.primaryButtonHeight
        let prompt = AnalyticsConsentPromptFooter(onAllow: {}, onDecline: {})

        let answersTop = height(of: prompt, size: size, width: width) - AnalyticsConsentPromptFooter.topPadding
        let answersBottom = answersTop - AuthFormMetrics.primaryButtonHeight * 2 - OnboardingFooterMetrics.spacing

        #expect(answersBottom >= introButtonTop || answersTop <= introButtonBottom)
    }

    private func heightOfLastIntroFooter(size: DynamicTypeSize, width: CGFloat) throws -> CGFloat {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let consent = AnalyticsConsentModel(
            store: AnalyticsConsentStore(userDefaults: defaults), service: NoOpAnalyticsService()
        )
        let viewModel = OnboardingViewModel()
        viewModel.currentStep = .permissions
        return height(of: OnboardingFooter(viewModel: viewModel).environmentObject(consent), size: size, width: width)
    }

    private func height(of view: some View, size: DynamicTypeSize, width: CGFloat) -> CGFloat {
        UIHostingController(rootView: view.dynamicTypeSize(size))
            .sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude))
            .height
    }
}
