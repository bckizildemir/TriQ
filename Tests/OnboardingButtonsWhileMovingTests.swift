import SwiftUI
import Testing
import UIKit
@testable import TTB

/// While a page moves the intro drops every tap, so every button has to look switched off.
@MainActor
struct OnboardingButtonsWhileMovingTests {
    @Test(arguments: [OnboardingStep.welcome, .example, .value, .analytics, .permissions])
    func everyPageDimsItsButtonsWhileItMoves(step: OnboardingStep) async throws {
        let viewModel = OnboardingViewModel()
        viewModel.currentStep = step
        viewModel.hasAcceptedLegal = true
        let window = try show(viewModel)
        defer { window.isHidden = true }
        try await settle()
        let resting = try buttonPictures(of: window, on: step)
        #expect(try buttonPictures(of: window, on: step) == resting, "Two pictures of a resting page are the same")

        step.next == nil ? viewModel.goBack() : viewModel.goToNextStep()
        viewModel.commit(step)
        try await settle()
        let moving = try buttonPictures(of: window, on: step)
        for (name, picture) in resting {
            #expect(moving[name] != picture, "\(name) looks the same while the page moves")
        }

        viewModel.finishStepChange()
        try await settle()
        #expect(try buttonPictures(of: window, on: step) == resting)
    }

    private func show(_ viewModel: OnboardingViewModel) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
        let consent = AnalyticsConsentModel(
            store: AnalyticsConsentStore(userDefaults: defaults), service: NoOpAnalyticsService()
        )
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(
            rootView: OnboardingFlowView(viewModel: viewModel).environmentObject(consent)
        )
        window.isHidden = false
        return window
    }

    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(300))
    }

    /// One picture for each button, so that one button that changes cannot hide another that does not.
    private func buttonPictures(of window: UIWindow, on step: OnboardingStep) throws -> [String: Data] {
        let bounds = window.bounds
        let headerY = window.safeAreaInsets.top + 30
        let height = AuthFormMetrics.primaryButtonHeight
        let lowestY = bounds.maxY - window.safeAreaInsets.bottom - OnboardingFooterMetrics.bottomPadding - height
        let lowest = CGRect(x: 0, y: lowestY, width: bounds.width, height: height)

        var places: [String: CGRect] = [:]
        if step != .welcome { places["Back"] = CGRect(x: 0, y: headerY, width: 100, height: 60) }
        if step != .permissions {
            places["Skip"] = CGRect(x: bounds.maxX - 100, y: headerY, width: 100, height: 60)
        }
        switch step {
        case .analytics:
            places["Not now"] = lowest
            places["Allow"] = lowest.offsetBy(dx: 0, dy: -height - OnboardingFooterMetrics.spacing)
        case .permissions:
            // Above the legal row, whose height depends on the language.
            places["Continue"] = CGRect(x: 0, y: bounds.maxY - 190, width: bounds.width, height: 190)
        default:
            places["Continue"] = lowest
        }
        return try places.mapValues { try picture(of: window, in: $0) }
    }

    private func picture(of window: UIWindow, in rect: CGRect) throws -> Data {
        let image = UIGraphicsImageRenderer(bounds: rect).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return try #require(image.pngData())
    }
}
