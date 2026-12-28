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
        let resting = try buttonBars(of: window)
        #expect(try buttonBars(of: window) == resting, "Two pictures of a resting page are the same")

        step.next == nil ? viewModel.goBack() : viewModel.goToNextStep()
        viewModel.commit(step)
        try await settle()
        let moving = try buttonBars(of: window)
        #expect(moving.top != resting.top, "Back and Skip")
        #expect(moving.bottom != resting.bottom, "Continue, Allow, Not now")

        viewModel.finishStepChange()
        try await settle()
        #expect(try buttonBars(of: window) == resting)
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

    private struct ButtonBars: Equatable {
        let top: Data
        let bottom: Data
    }

    /// The strip with Back and Skip, and the strip with the buttons under the page.
    private func buttonBars(of window: UIWindow) throws -> ButtonBars {
        let bounds = window.bounds
        let top = CGRect(x: 0, y: window.safeAreaInsets.top + 30, width: bounds.width, height: 60)
        let bottom = CGRect(x: 0, y: bounds.maxY - 190, width: bounds.width, height: 190)
        return ButtonBars(top: try picture(of: window, in: top), bottom: try picture(of: window, in: bottom))
    }

    private func picture(of window: UIWindow, in rect: CGRect) throws -> Data {
        let image = UIGraphicsImageRenderer(bounds: rect).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return try #require(image.pngData())
    }
}
