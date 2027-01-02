@preconcurrency import PostHog

/// The seam between `PostHogAnalyticsService` and the PostHog SDK, so tests can use a fake.
@MainActor
protocol AnalyticsBackend {
    /// Sets the SDK up. Called only after the user allowed analytics: `setup` itself fetches remote
    /// config and feature flags from the network even for an opted-out client.
    func start(_ configuration: AnalyticsConfiguration)
    func optIn()
    func optOut()
    func reset()
    func capture(_ name: String, properties: [String: AnalyticsValue])
}

/// The live backend. It only forwards: no identify, no person properties, no replay.
@MainActor
struct PostHogBackend: AnalyticsBackend {
    func start(_ configuration: AnalyticsConfiguration) {
        let config = PostHogConfig(projectToken: configuration.projectKey, host: configuration.host.absoluteString)
        config.optOut = false
        // Autocapture: taps and screens, never the text of a control (labels can hold user content).
        config.enableSwizzling = true
        config.captureElementInteractions = true
        config.captureSwiftUIElementInteractions = true
        config.captureAutocaptureElementText = false
        config.captureScreenViews = true
        config.captureApplicationLifecycleEvents = true
        // Crashes belong to Sentry (`CrashReporting`). Two crash handlers in one process get in each
        // other's way, so PostHog's stays off.
        config.errorTrackingConfig.autoCapture = false
        // The app uses no feature flags and no surveys, so no request for them.
        config.preloadFeatureFlags = false
        config.sendFeatureFlagEvent = false
        config.surveys = false
        // Swizzling the push hooks would send the APNs token.
        config.capturePushNotificationSubscriptions = false
        config.capturePushNotificationOpened = false
        // No session replay: answers and photos are personal.
        config.sessionReplay = false
        // The server derives a location from the IP by default; this turns that off.
        config.disableGeoIp = true
        PostHogSDK.shared.setup(config)
    }

    func optIn() { PostHogSDK.shared.optIn() }
    func optOut() { PostHogSDK.shared.optOut() }
    func reset() { PostHogSDK.shared.reset() }

    func capture(_ name: String, properties: [String: AnalyticsValue]) {
        PostHogSDK.shared.capture(name, properties: properties.mapValues(\.sdkValue))
    }
}
