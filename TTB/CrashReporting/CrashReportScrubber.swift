import Sentry

/// Removes everything that can name the user or carry their text from a report before it leaves the phone.
///
/// An exception message or a `fatalError` text can hold a Firestore path with the user id, or an answer,
/// so every message is blanked. The type, the stack, the device model and the app and iOS versions stay.
/// `user.userId` is the SDK's random installation id: the app never calls `SentrySDK.setUser`.
enum CrashReportScrubber {
    /// The context blocks the SDK fills from the system. Any other block (an `NSException`'s `userInfo`,
    /// for one) is dropped.
    private static let keptContexts: Set<String> = ["app", "culture", "device", "os", "runtime", "trace"]

    static func scrub(_ event: Event) -> Event {
        if let user = event.user {
            let installation = User()
            installation.userId = user.userId
            event.user = installation
        }
        event.message = nil
        event.breadcrumbs = nil
        event.extra = nil
        event.tags = nil
        event.request = nil
        event.serverName = nil
        event.context = event.context?.filter { keptContexts.contains($0.key) }
        // The SDK's own hash of this device. The installation id already counts the devices.
        event.context?["app"]?["device_app_hash"] = nil
        for exception in event.exceptions ?? [] {
            exception.value = ""
            exception.mechanism?.desc = nil
            exception.mechanism?.data = nil
        }
        return event
    }
}
