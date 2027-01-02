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
    let configuration: AnalyticsConfiguration
    let service: PostHogAnalyticsService
    let model: AnalyticsConsentModel

    init() throws {
        let suite = "AnalyticsTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        store = AnalyticsConsentStore(userDefaults: defaults)
        configuration = try #require(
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

    @Test func withdrawalOptsOutAndSendsNothingElse() throws {
        let harness = try Harness()
        harness.model.allow()
        let callsBefore = harness.backend.calls
        harness.model.set(.denied)
        harness.service.capture(.logout)
        // Only `optOut()`: `reset()` would reload feature flags and send a request after the withdrawal.
        #expect(Array(harness.backend.calls.dropFirst(callsBefore.count)) == ["optOut"])
        #expect(harness.backend.captured.map(\.name) == ["analytics_consent_changed"])
        #expect(harness.backend.captured.first?.properties == ["granted": .bool(true)])
    }

    @Test func notNowAfterAllowSendsNothingElseEvenAfterARelaunch() throws {
        let harness = try Harness()
        harness.model.allow()
        let callsBefore = harness.backend.calls

        harness.model.postpone()
        harness.service.capture(.logout)
        harness.service.resetIdentity()
        #expect(Array(harness.backend.calls.dropFirst(callsBefore.count)) == ["optOut"])

        let relaunchedBackend = FakeAnalyticsBackend()
        let relaunched = PostHogAnalyticsService(
            configuration: harness.configuration,
            consentStore: harness.store,
            backend: relaunchedBackend
        )
        relaunched.startIfConsented()
        relaunched.capture(.logout)
        #expect(relaunchedBackend.calls.isEmpty)
    }

    @Test func resetIdentityAfterWithdrawalSendsNothing() throws {
        let harness = try Harness()
        harness.model.allow()
        harness.model.set(.denied)
        let callsBefore = harness.backend.calls
        harness.service.resetIdentity()
        #expect(harness.backend.calls == callsBefore)
        #expect(Array(harness.backend.calls.suffix(1)) == ["optOut"])
    }

    @Test func allowAfterWithdrawalOptsInThenResetsForAFreshId() throws {
        let harness = try Harness()
        harness.model.allow()
        harness.model.set(.denied)
        let callsBefore = harness.backend.calls
        harness.model.allow()
        #expect(Array(harness.backend.calls.dropFirst(callsBefore.count).prefix(2)) == ["optIn", "reset"])
    }

    /// A reset on the first Allow gave "Application Installed" and everything after it two ids.
    @Test func theFirstAllowKeepsTheAnonymousId() throws {
        let harness = try Harness()
        harness.model.allow()
        #expect(harness.backend.calls == ["start", "optIn", "capture"])
    }

    @Test func allowAfterAWithdrawalAndARelaunchResetsOnce() throws {
        let harness = try Harness()
        harness.model.allow()
        harness.model.set(.denied)

        let backend = FakeAnalyticsBackend()
        let relaunched = PostHogAnalyticsService(
            configuration: harness.configuration,
            consentStore: harness.store,
            backend: backend
        )
        let model = AnalyticsConsentModel(store: harness.store, service: relaunched)
        model.allow()
        relaunched.consentDidChange(to: .granted)
        #expect(backend.calls.filter { $0 == "reset" } == ["reset"])
    }

    /// The app can be closed between saving the new Allow and the reset: the launch finishes the job.
    @Test func aLaunchFinishesAnOwedReset() throws {
        let harness = try Harness()
        harness.store.save(.granted)
        harness.store.save(.denied)
        harness.store.save(.granted)
        harness.service.startIfConsented()
        #expect(harness.backend.calls == ["start", "optIn", "reset"])
    }

    @Test func accountDeletionResetsOnlyAStartedConsentedService() throws {
        let harness = try Harness()
        harness.service.resetIdentity()
        #expect(harness.backend.calls.isEmpty)
        harness.model.allow()
        let callsBefore = harness.backend.calls.count
        harness.service.resetIdentity()
        #expect(Array(harness.backend.calls.dropFirst(callsBefore)) == ["reset"])
    }

    @Test func exceptionMessagesAreBlankedButTypeAndStackStay() {
        let properties: [String: Any] = [
            "$exception_level": "fatal",
            "$exception_list": [
                [
                    "type": "NSInternalInconsistencyException",
                    "value": "No document at users/abc123/answers/q1",
                    "stacktrace": ["frames": [["function": "save"]]]
                ] as [String: Any],
                ["type": "Cause", "value": "users/abc123"] as [String: Any]
            ]
        ]
        let redacted = AnalyticsExceptionRedaction.redactingMessages(in: properties)
        let list = redacted["$exception_list"] as? [[String: Any]]
        #expect(list?.count == 2)
        #expect(list?.compactMap { $0["value"] as? String } == ["", ""])
        #expect(list?.first?["type"] as? String == "NSInternalInconsistencyException")
        #expect(list?.first?["stacktrace"] != nil)
        #expect(redacted["$exception_level"] as? String == "fatal")
    }

    /// A Swift trap's message is stored twice by the SDK: both copies go.
    @Test func theSignalCopyOfACrashMessageIsRemoved() throws {
        let properties: [String: Any] = [
            "$exception_list": [
                [
                    "type": "Fatal error",
                    "value": "Fatal error: users/abc123",
                    "mechanism": [
                        "type": "signal",
                        "meta": ["signal": ["name": "SIGTRAP", "crash_info_message": "Fatal error: users/abc123"]]
                    ] as [String: Any]
                ] as [String: Any]
            ]
        ]
        let redacted = AnalyticsExceptionRedaction.redactingMessages(in: properties)
        let list = try #require(redacted["$exception_list"] as? [[String: Any]])
        let mechanism = try #require(list.first?["mechanism"] as? [String: Any])
        let signal = try #require((mechanism["meta"] as? [String: Any])?["signal"] as? [String: Any])
        #expect(signal["crash_info_message"] == nil)
        #expect(signal["name"] as? String == "SIGTRAP")
    }

    /// A card in a list has the list's id in its accessibility identifier, which autocapture sends.
    @Test func listIDsAreCutFromTheElementChain() {
        let chain = #"button:attr_id="question-card-share-questionList.1B2C-3D4E-q-17"attr__aria-label="question-card-share-questionList.1B2C-3D4E-q-17";UIView;button:attr_id="question-card-favorites-q-17""#
        let redacted = AnalyticsExceptionRedaction.redactingListIDs(in: ["$elements_chain": chain])
        #expect(
            redacted["$elements_chain"] as? String
                == #"button:attr_id="question-card-share-questionList"attr__aria-label="question-card-share-questionList";UIView;button:attr_id="question-card-favorites-q-17""#
        )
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

    /// The property keys each event may send, written out here on purpose and not read from the
    /// production allow-list: a new property on an event fails this test until someone approves it.
    private static let expectedKeysByEvent: [(event: AnalyticsEvent, name: String, keys: Set<String>)] = [
        (.onboardingCompleted, "onboarding_completed", []),
        (.signUpCompleted, "sign_up_completed", []),
        (.loginCompleted, "login_completed", []),
        (.logout, "logout", []),
        (.accountDeleted, "account_deleted", []),
        (.questionCardOpened, "question_card_opened", []),
        (.answerSaved(hasImage: true), "answer_saved", ["has_image"]),
        (.answerImageAdded, "answer_image_added", []),
        (.answerImageRemoved, "answer_image_removed", []),
        (.findImageUsed, "find_image_used", []),
        (.favoriteAdded, "favorite_added", []),
        (.favoriteRemoved, "favorite_removed", []),
        (.listCreated, "list_created", []),
        (.listRenamed, "list_renamed", []),
        (.listDeleted, "list_deleted", []),
        (.listShared, "list_shared", []),
        (.shareAccepted, "share_accepted", []),
        (.trioComposerOpened, "trio_composer_opened", []),
        (.trioCreated, "trio_created", []),
        (.aiQuickAnswersRequested, "ai_quick_answers_requested", []),
        (.aiDailyLimitReached, "ai_daily_limit_reached", []),
        (.cardShared, "card_shared", []),
        (.deepLinkOpened(type: .question), "deep_link_opened", ["type"]),
        (.notificationsToggled(enabled: false), "notifications_toggled", ["enabled"]),
        (.analyticsConsentChanged(granted: true), "analytics_consent_changed", ["granted"]),
        (.errorShown(kind: .network), "error_shown", ["kind"])
    ]

    @Test func everyEventSendsOnlyTheExpectedKeys() {
        let samples = Self.expectedKeysByEvent
        #expect(Set(samples.map(\.name)).count == samples.count)
        for sample in samples {
            #expect(sample.event.name == sample.name)
            #expect(Set(sample.event.properties.keys) == sample.keys, "\(sample.name) properties")
            #expect(Set(sample.event.sanitizedProperties.keys) == sample.keys, "\(sample.name) sanitized")
            #expect(sample.event.allowedPropertyKeys == sample.keys, "\(sample.name) allow-list")
        }
        #expect(AnalyticsEvent.answerSaved(hasImage: true).sanitizedProperties == ["has_image": .bool(true)])
        #expect(AnalyticsEvent.listCreated.sanitizedProperties.isEmpty)
    }
}
