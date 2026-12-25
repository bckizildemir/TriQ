import Foundation

/// Cancels a blocked-people subscription. Safe to call more than once.
protocol BlockedPeopleListenerHandle: Sendable {
    func cancel()
}
