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

    /// `optIn()` always follows the setup: an earlier revoke is stored by the SDK and outranks the
    /// config, and `optIn()` does nothing when the client is not opted out.
    private func startAndOptIn() {
        if !isStarted {
            backend.start(configuration)
            isStarted = true
        }
        backend.optIn()
        // A user who allows again after a withdrawal starts under a new anonymous id: the old one
        // stays in the SDK's storage while it is opted out. The reset comes after `optIn()`, so its
        // request goes out under consent. Not on a first Allow: the SDK has then already recorded
        // the install, and a reset would split one person into two. Here, and not only on a new
        // answer, so a launch finishes a reset the app was closed before.
        if consentStore.needsNewIdentity {
            backend.reset()
            consentStore.clearNeedsNewIdentity()
        }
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
            // Only `optOut()`: `reset()` reloads feature flags with no opt-out check, so it would
            // send a request after the withdrawal.
            backend.optOut()
        }
    }

    func resetIdentity() {
        guard isStarted, consentStore.consent == .granted else { return }
        backend.reset()
    }
}
