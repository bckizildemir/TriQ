import Foundation

/// What Profile does when the user taps Sign Out (#263).
///
/// A guest has no credentials, so signing out drops the account and everything on it (answers,
/// favorites) for good. That needs a warning and an offer to create an account first. A permanent
/// account signs back in, so it signs out at once.
enum ProfileSignOutDecision: Equatable {
  /// Sign out without asking.
  case immediate
  /// Ask first: the guest's data is lost on sign-out.
  case confirmGuestDataLoss

  init(isAnonymous: Bool) {
    self = isAnonymous ? .confirmGuestDataLoss : .immediate
  }
}
