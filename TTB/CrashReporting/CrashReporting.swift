import Foundation
import Sentry

/// Starts Sentry. Crashes and errors only: no tracing, replay, screenshots, view hierarchy, breadcrumbs,
/// sessions or swizzling, so nothing the user sees or types is collected. `CrashReportScrubber` cleans
/// what is left.
enum CrashReporting {
    static func start() {
        let environment = ProcessInfo.processInfo.environment
        guard let configuration = CrashReportingConfiguration(
            info: Bundle.main.infoDictionary,
            isReleaseBuild: isReleaseBuild,
            isSimulator: isSimulator,
            debugOptIn: environment["TRIQ_SENTRY_DEBUG"] == "1"
        ) else { return }

        SentrySDK.start { options in
            options.dsn = configuration.dsn
            options.environment = configuration.environment
            options.sendDefaultPii = false
            options.attachScreenshot = false
            options.attachViewHierarchy = false
            options.sessionReplay.sessionSampleRate = 0
            options.sessionReplay.onErrorSampleRate = 0
            options.tracesSampleRate = 0
            options.enableAutoPerformanceTracing = false
            options.enableAutoSessionTracking = false
            options.enableAppHangTracking = false
            options.enableAutoBreadcrumbTracking = false
            options.enableNetworkBreadcrumbs = false
            options.enableNetworkTracking = false
            options.enableCaptureFailedRequests = false
            options.enableSwizzling = false
            options.sendClientReports = false
            // Sentry calls this on its own queues, so it must not inherit an actor.
            options.beforeSend = { @Sendable event in CrashReportScrubber.scrub(event) }
        }

        #if DEBUG
        if environment["TRIQ_SENTRY_TEST_CRASH"] == "1" {
            crashForTest()
        }
        #endif
    }

    #if DEBUG
    /// Proves the whole path (capture, send on the next launch, symbolication) on a staging build.
    private static func crashForTest() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            fatalError("TriQ Sentry test crash")
        }
    }
    #endif

    private static var isReleaseBuild: Bool {
        #if DEBUG
        false
        #else
        true
        #endif
    }

    private static var isSimulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }
}
