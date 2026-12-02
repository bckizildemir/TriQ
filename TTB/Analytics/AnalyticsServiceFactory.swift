import Foundation

/// Picks the analytics service for this process.
enum AnalyticsServiceFactory {
    /// Live only in a Release build, outside the unit-test host, with a valid key and host.
    /// Everything else (Debug, UI tests, unit tests, CI, a build with no key) gets the no-op service.
    @MainActor
    static func make(
        info: [String: Any]? = Bundle.main.infoDictionary,
        consentStore: AnalyticsConsentStore = AnalyticsConsentStore(),
        isReleaseBuild: Bool = Self.isReleaseBuild,
        isHostingUnitTests: Bool = UnitTestHost.isHostingUnitTests,
        backend: any AnalyticsBackend = PostHogBackend()
    ) -> any AnalyticsService {
        guard isReleaseBuild, !isHostingUnitTests,
              let configuration = AnalyticsConfiguration(info: info)
        else { return NoOpAnalyticsService() }

        let service = PostHogAnalyticsService(
            configuration: configuration,
            consentStore: consentStore,
            backend: backend
        )
        service.startIfConsented()
        return service
    }

    static var isReleaseBuild: Bool {
        #if DEBUG
        false
        #else
        true
        #endif
    }
}
