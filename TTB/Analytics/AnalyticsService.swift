import SwiftUI

/// What the app uses to record anonymous product analytics.
///
/// Callers never check consent or the build configuration: the implementation does. The default
/// everywhere is `NoOpAnalyticsService`, so a screen outside the app root records nothing.
@MainActor
protocol AnalyticsService {
    /// Records one event, if the user has allowed analytics and the service is live.
    func capture(_ event: AnalyticsEvent)

    /// Applies a changed consent answer: start and opt in on `granted`, opt out and reset on `denied`.
    func consentDidChange(to consent: AnalyticsConsent)

    /// Forgets the anonymous identity (account deletion). Never identifies anyone.
    func resetIdentity()
}

/// The service for Debug builds, unit tests, UI tests and a build with no key: it does nothing.
struct NoOpAnalyticsService: AnalyticsService {
    func capture(_ event: AnalyticsEvent) {}
    func consentDidChange(to consent: AnalyticsConsent) {}
    func resetIdentity() {}
}

extension EnvironmentValues {
    /// The analytics service a screen records to. No-op by default; the app root installs the live one.
    @Entry var analytics: any AnalyticsService = NoOpAnalyticsService()
}
