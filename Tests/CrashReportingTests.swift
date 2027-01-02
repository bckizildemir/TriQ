import Foundation
import Sentry
import Testing
@testable import TTB

struct CrashReportingConfigurationTests {
    private static let dsn = "https://publickey@o1.ingest.de.sentry.io/42"

    private func configuration(
        dsn: String? = Self.dsn,
        isReleaseBuild: Bool = false,
        isSimulator: Bool = false,
        debugOptIn: Bool = false
    ) -> CrashReportingConfiguration? {
        CrashReportingConfiguration(
            info: dsn.map { ["SENTRY_DSN": $0] },
            isReleaseBuild: isReleaseBuild,
            isSimulator: isSimulator,
            debugOptIn: debugOptIn
        )
    }

    @Test func releaseReportsAsProduction() {
        #expect(configuration(isReleaseBuild: true)?.environment == "production")
    }

    @Test func debugOnAPhoneReportsAsStaging() {
        #expect(configuration()?.environment == "staging")
    }

    @Test func debugOnASimulatorSendsNothingUnlessAsked() {
        #expect(configuration(isSimulator: true) == nil)
        #expect(configuration(isSimulator: true, debugOptIn: true)?.environment == "staging")
    }

    @Test(arguments: [
        nil,
        "",
        "$(SENTRY_DSN)",
        "https:",
        "http://publickey@o1.ingest.de.sentry.io/42",
        "https://o1.ingest.de.sentry.io/42",
        "https://publickey@o1.ingest.de.sentry.io/"
    ])
    func aMissingOrBrokenKeySendsNothing(dsn: String?) {
        #expect(configuration(dsn: dsn, isReleaseBuild: true) == nil)
    }
}

struct CrashReportScrubberTests {
    private func crashEvent() -> Event {
        let event = Event(level: .fatal)
        let user = User()
        user.userId = "installation-id"
        user.email = "someone@example.com"
        user.username = "someone"
        user.name = "Some One"
        user.ipAddress = "203.0.113.7"
        user.data = ["answer": "my secret answer"]
        event.user = user
        let exception = Exception(value: "No document at users/abc123: my secret answer", type: "EXC_BREAKPOINT")
        let mechanism = Mechanism(type: "nsexception")
        mechanism.desc = "my secret answer"
        mechanism.data = ["reason": "my secret answer"]
        exception.mechanism = mechanism
        exception.stacktrace = SentryStacktrace(frames: [Frame()], registers: [:])
        event.exceptions = [exception]
        event.message = SentryMessage(formatted: "my secret answer")
        event.breadcrumbs = [Breadcrumb(level: .info, category: "ui")]
        event.extra = ["answer": "my secret answer"]
        event.tags = ["answer": "my secret answer"]
        event.serverName = "Someone's iPhone"
        event.context = [
            "device": ["model": "iPhone13,1"],
            "os": ["version": "27.0"],
            "user info": ["answer": "my secret answer"]
        ]
        return event
    }

    @Test func dropsEverythingThatNamesTheUserButTheInstallationID() throws {
        let user = try #require(CrashReportScrubber.scrub(crashEvent()).user)
        #expect(user.userId == "installation-id")
        #expect(user.email == nil)
        #expect(user.username == nil)
        #expect(user.name == nil)
        #expect(user.ipAddress == nil)
        #expect(user.data == nil)
    }

    @Test func blanksMessagesAndKeepsTheTypeAndStack() throws {
        let scrubbed = CrashReportScrubber.scrub(crashEvent())
        let exception = try #require(scrubbed.exceptions?.first)
        #expect(exception.value == "")
        #expect(exception.type == "EXC_BREAKPOINT")
        #expect(exception.stacktrace?.frames.count == 1)
        #expect(exception.mechanism?.desc == nil)
        #expect(exception.mechanism?.data == nil)
    }

    @Test func keepsOnlySystemContextAndNoFreeText() {
        let scrubbed = CrashReportScrubber.scrub(crashEvent())
        #expect(scrubbed.context?.keys.sorted() == ["device", "os"])
        #expect(scrubbed.message == nil)
        #expect(scrubbed.breadcrumbs == nil)
        #expect(scrubbed.extra == nil)
        #expect(scrubbed.tags == nil)
        #expect(scrubbed.serverName == nil)
    }

    /// A binary's path names the app's container (on a simulator, the developer), and a register can hold a
    /// short string as raw bytes.
    @Test func keepsOnlyTheFileNameOfABinaryAndNoRegisters() throws {
        let path = "/private/var/containers/Bundle/Application/CONTAINER-ID/TTB.app/TTB"
        func stack() -> SentryStacktrace {
            let frame = Frame()
            frame.package = path
            return SentryStacktrace(frames: [frame], registers: ["x0": "0x7465726365732079"])
        }
        let event = crashEvent()
        event.exceptions?.first?.stacktrace = stack()
        let thread = SentryThread(threadId: 0)
        thread.stacktrace = stack()
        event.threads = [thread]
        event.stacktrace = stack()
        let image = DebugMeta()
        image.codeFile = path
        event.debugMeta = [image]

        let scrubbed = CrashReportScrubber.scrub(event)

        #expect(scrubbed.debugMeta?.first?.codeFile == "TTB")
        #expect(scrubbed.exceptions?.first?.stacktrace?.frames.first?.package == "TTB")
        let data = try JSONSerialization.data(withJSONObject: scrubbed.serialize())
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(!json.contains("CONTAINER-ID"))
        #expect(!json.contains("0x7465726365732079"))
    }

    /// The installation id is the one identifier a report carries.
    @Test func dropsTheSDKsHashOfTheDevice() throws {
        let event = crashEvent()
        event.context = ["app": ["app_version": "1.0", "device_app_hash": "cb90e06374e9"]]
        let app = try #require(CrashReportScrubber.scrub(event).context?["app"])
        #expect(app["device_app_hash"] == nil)
        #expect(app["app_version"] as? String == "1.0")
    }

    /// The text must be gone from what the SDK would actually put on the wire.
    @Test func serializedReportHoldsNoneOfTheText() throws {
        let serialized = CrashReportScrubber.scrub(crashEvent()).serialize()
        let data = try JSONSerialization.data(withJSONObject: serialized)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(!json.contains("secret answer"))
        #expect(!json.contains("abc123"))
        #expect(!json.contains("someone@example.com"))
    }
}
