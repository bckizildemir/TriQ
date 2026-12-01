import Foundation

extension Error {
    /// True when the server refused an AI call because the caller's own daily limit is spent.
    var isAIDailyLimitRefusal: Bool {
        if case .refused(.dailyLimit)? = self as? AIServiceError { return true }
        return false
    }
}
