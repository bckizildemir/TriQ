import Foundation

/// What the consent screens, the Home prompt and the Profile toggle read and change.
///
/// It shares one `AnalyticsConsentStore` with the live service: the service re-reads the store on
/// every capture, so what this model saves is what the service obeys.
@MainActor
final class AnalyticsConsentModel: ObservableObject {
    @Published private(set) var consent: AnalyticsConsent

    private let store: AnalyticsConsentStore
    private let service: any AnalyticsService
    /// False in a harness: it must never raise the consent prompt over the screen under test.
    private let asksUser: Bool

    init(store: AnalyticsConsentStore, service: any AnalyticsService, asksUser: Bool = true) {
        self.store = store
        self.service = service
        self.asksUser = asksUser
        consent = store.consent
    }

    var isGranted: Bool { consent == .granted }

    /// True while the user has not answered: the Home prompt shows once per launch until they do.
    var needsDecision: Bool { asksUser && consent == .undetermined }

    func allow() { set(.granted) }
    func decline() { set(.denied) }

    func set(_ new: AnalyticsConsent) {
        guard new != consent else { return }
        // The revoke event is the last one sent under the consent that is ending.
        if new == .denied, consent == .granted {
            service.capture(.analyticsConsentChanged(granted: false))
        }
        store.save(new)
        consent = new
        service.consentDidChange(to: new)
        if new == .granted {
            service.capture(.analyticsConsentChanged(granted: true))
        }
    }
}
