import Foundation

/// The live analytics service: gated by the consent store, anonymous, and lazy.
///
/// The SDK is not set up until the user has allowed analytics (`setup` makes network requests even
/// when opted out). After that, `capture` still re-reads consent on every call, so a revoke takes
/// effect at once.
@MainActor
final class PostHogAnalyticsService: AnalyticsService {
    private let configuration: AnalyticsConfiguration
    private let consentStore: AnalyticsConsentStore
    private let backend: any AnalyticsBackend
    private var isStarted = false

    init(
        configuration: AnalyticsConfiguration,
        consentStore: AnalyticsConsentStore,
        backend: any AnalyticsBackend = PostHogBackend()
    ) {
        self.configuration = configuration
        self.consentStore = consentStore
        self.backend = backend
    }

    /// Call once at launch: a user who already allowed analytics starts recording again.
    func startIfConsented() {
        guard consentStore.consent == .granted else { return }
        startAndOptIn()
    }

    func capture(_ event: AnalyticsEvent) {
        guard isStarted, consentStore.consent == .granted else { return }
        backend.capture(event.name, properties: event.sanitizedProperties)
    }

    func consentDidChange(to consent: AnalyticsConsent) {
        switch consent {
        case .granted:
            startAndOptIn()
        case .denied, .undetermined:
            guard isStarted else { return }
            backend.optOut()
            backend.reset()
        }
    }

    func resetIdentity() {
        guard isStarted else { return }
        backend.reset()
    }

    /// `optIn()` always follows the setup: an earlier revoke is stored by the SDK and outranks the
    /// config, and `optIn()` does nothing when the client is not opted out.
    private func startAndOptIn() {
        if !isStarted {
            backend.start(configuration)
            isStarted = true
        }
        backend.optIn()
    }
}
