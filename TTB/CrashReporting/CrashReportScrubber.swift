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
        for stacktrace in stacktraces(of: event) {
            // A register can hold a short string as raw bytes.
            stacktrace.registers = [:]
            for frame in stacktrace.frames {
                frame.package = frame.package.map(fileName)
            }
        }
        for image in event.debugMeta ?? [] {
            image.codeFile = image.codeFile.map(fileName)
        }
        return event
    }

    private static func stacktraces(of event: Event) -> [SentryStacktrace] {
        let exceptions = (event.exceptions ?? []).compactMap(\.stacktrace)
        let threads = (event.threads ?? []).compactMap(\.stacktrace)
        return exceptions + threads + [event.stacktrace].compactMap(\.self)
    }

    /// A binary's full path names the app's container, and on a simulator the developer's account. Sentry finds
    /// symbols by the image's debug id and address, not by its path.
    private static func fileName(_ path: String) -> String {
        URL(filePath: path).lastPathComponent
    }
}
