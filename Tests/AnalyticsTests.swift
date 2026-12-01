import Foundation
import Testing
@testable import TTB

@MainActor
private final class FakeAnalyticsBackend: AnalyticsBackend {
    private(set) var calls: [String] = []
    private(set) var captured: [(name: String, properties: [String: AnalyticsValue])] = []

    func start(_ configuration: AnalyticsConfiguration) { calls.append("start") }
    func optIn() { calls.append("optIn") }
    func optOut() { calls.append("optOut") }
    func reset() { calls.append("reset") }
    func capture(_ name: String, properties: [String: AnalyticsValue]) {
        calls.append("capture")
        captured.append((name, properties))
    }
}

@MainActor
private struct Harness {
    let backend = FakeAnalyticsBackend()
    let store: AnalyticsConsentStore
    let service: PostHogAnalyticsService
    let model: AnalyticsConsentModel

    init() throws {
        let suite = "AnalyticsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        store = AnalyticsConsentStore(userDefaults: defaults)
        let configuration = try #require(
            AnalyticsConfiguration(info: ["POSTHOG_API_KEY": "phc_test", "POSTHOG_HOST": "https://eu.i.posthog.com"])
        )
        service = PostHogAnalyticsService(configuration: configuration, consentStore: store, backend: backend)
        model = AnalyticsConsentModel(store: store, service: service)
    }
}

@MainActor
struct AnalyticsTests {
    @Test func nothingIsCapturedBeforeConsent() throws {
        let harness = try Harness()
        harness.service.startIfConsented()
        harness.service.capture(.logout)
        #expect(harness.backend.calls.isEmpty)
        #expect(harness.model.needsDecision)
    }

    @Test func declineKeepsTheSdkUntouched() throws {
        let harness = try Harness()
        harness.model.decline()
        harness.service.capture(.logout)
        #expect(harness.backend.calls.isEmpty)
        #expect(harness.store.consent == .denied)
        #expect(!harness.model.needsDecision)
    }

    @Test func allowStartsOptsInAndThenCaptures() throws {
        let harness = try Harness()
        harness.model.allow()
        harness.service.capture(.favoriteAdded)
        #expect(Array(harness.backend.calls.prefix(2)) == ["start", "optIn"])
        #expect(harness.backend.captured.map(\.name) == ["analytics_consent_changed", "favorite_added"])
    }

    @Test func aStoredGrantStartsAtLaunch() throws {
        let harness = try Harness()
        harness.store.save(.granted)
        harness.service.startIfConsented()
        #expect(harness.backend.calls == ["start", "optIn"])
    }

    @Test func revokeOptsOutAndResets() throws {
        let harness = try Harness()
        harness.model.allow()
        harness.model.set(.denied)
        harness.service.capture(.logout)
        let calls = harness.backend.calls
        #expect(Array(calls.suffix(2)) == ["optOut", "reset"])
        #expect(!harness.backend.captured.map(\.name).contains("logout"))
    }

    @Test func accountDeletionResetsOnlyAStartedService() throws {
        let harness = try Harness()
        harness.service.resetIdentity()
        #expect(harness.backend.calls.isEmpty)
        harness.model.allow()
        harness.service.resetIdentity()
        #expect(harness.backend.calls.last == "reset")
    }

    @Test func missingOrInvalidKeyAndHostMakeAConfigurationNil() {
        #expect(AnalyticsConfiguration(info: nil) == nil)
        #expect(AnalyticsConfiguration(info: ["POSTHOG_API_KEY": "", "POSTHOG_HOST": ""]) == nil)
        #expect(AnalyticsConfiguration(info: ["POSTHOG_API_KEY": "phx_personal", "POSTHOG_HOST": "https://eu.i.posthog.com"]) == nil)
        #expect(AnalyticsConfiguration(info: ["POSTHOG_API_KEY": "phc_x", "POSTHOG_HOST": "http://eu.i.posthog.com"]) == nil)
        #expect(AnalyticsConfiguration(info: ["POSTHOG_API_KEY": "phc_x", "POSTHOG_HOST": "https:"]) == nil)
    }

    @Test func factoryGivesTheNoOpServiceWithoutKeyOrOutsideRelease() throws {
        let validInfo: [String: Any] = ["POSTHOG_API_KEY": "phc_x", "POSTHOG_HOST": "https://eu.i.posthog.com"]
        #expect(AnalyticsServiceFactory.make(info: [:], isReleaseBuild: true, isHostingUnitTests: false) is NoOpAnalyticsService)
        #expect(AnalyticsServiceFactory.make(info: validInfo, isReleaseBuild: false, isHostingUnitTests: false) is NoOpAnalyticsService)
        #expect(AnalyticsServiceFactory.make(info: validInfo, isReleaseBuild: true, isHostingUnitTests: true) is NoOpAnalyticsService)
        let backend = FakeAnalyticsBackend()
        let live = AnalyticsServiceFactory.make(
            info: validInfo,
            consentStore: AnalyticsConsentStore(userDefaults: try #require(UserDefaults(suiteName: "AnalyticsTests-\(UUID().uuidString)"))),
            isReleaseBuild: true,
            isHostingUnitTests: false,
            backend: backend
        )
        #expect(live is PostHogAnalyticsService)
        #expect(backend.calls.isEmpty)
    }

    @Test func everyEventSendsOnlyAllowListedKeys() {
        let samples: [AnalyticsEvent] = [
            .onboardingCompleted, .logout, .answerSaved(hasImage: true), .deepLinkOpened(type: .question),
            .notificationsToggled(enabled: false), .analyticsConsentChanged(granted: true),
            .errorShown(kind: .network), .listCreated, .cardShared
        ]
        for event in samples {
            #expect(Set(event.properties.keys).isSubset(of: event.allowedPropertyKeys), "\(event.name)")
            #expect(event.sanitizedProperties == event.properties, "\(event.name)")
        }
        #expect(AnalyticsEvent.answerSaved(hasImage: true).sanitizedProperties == ["has_image": .bool(true)])
        #expect(AnalyticsEvent.listCreated.sanitizedProperties.isEmpty)
    }
}
