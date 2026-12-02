import Foundation

/// Removes the free text from a crash or error report before the SDK stores or sends it.
///
/// An exception message can hold a Firestore path or an id that names the user, so every
/// `value` in `$exception_list` is blanked. The type, the mechanism and the stack stay.
enum AnalyticsExceptionRedaction {
    static let exceptionEventName = "$exception"

    /// `properties` of an `$exception` event with every exception message blanked.
    nonisolated static func redactingMessages(in properties: [String: Any]) -> [String: Any] {
        guard var exceptions = properties["$exception_list"] as? [[String: Any]] else { return properties }
        for index in exceptions.indices where exceptions[index]["value"] != nil {
            exceptions[index]["value"] = ""
        }
        var redacted = properties
        redacted["$exception_list"] = exceptions
        return redacted
    }
}
