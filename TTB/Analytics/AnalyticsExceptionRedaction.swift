import Foundation

/// Removes what must not leave the device from an event before the SDK stores or sends it.
///
/// An exception message can hold a Firestore path or an id that names the user, so every
/// `value` in `$exception_list` is blanked, and the second copy of a signal's message is removed.
/// The type, the mechanism and the stack stay. A list id in a tapped control's identifier is cut too.
enum AnalyticsExceptionRedaction {
    static let exceptionEventName = "$exception"

    /// `properties` with every `questionList.<list id>` cut to `questionList`: autocapture sends the
    /// identifier of a tapped control, and a list's cards carry the list's id in theirs.
    nonisolated static func redactingListIDs(in properties: [String: Any]) -> [String: Any] {
        guard let chain = properties["$elements_chain"] as? String else { return properties }
        var redacted = properties
        redacted["$elements_chain"] = chain.replacing(/questionList\.[^"]*/, with: "questionList")
        return redacted
    }

    /// `properties` of an `$exception` event with every exception message blanked.
    nonisolated static func redactingMessages(in properties: [String: Any]) -> [String: Any] {
        guard var exceptions = properties["$exception_list"] as? [[String: Any]] else { return properties }
        for index in exceptions.indices {
            if exceptions[index]["value"] != nil {
                exceptions[index]["value"] = ""
            }
            if var mechanism = exceptions[index]["mechanism"] as? [String: Any],
               var meta = mechanism["meta"] as? [String: Any],
               var signal = meta["signal"] as? [String: Any] {
                signal["crash_info_message"] = nil
                meta["signal"] = signal
                mechanism["meta"] = meta
                exceptions[index]["mechanism"] = mechanism
            }
        }
        var redacted = properties
        redacted["$exception_list"] = exceptions
        return redacted
    }
}
