import Foundation

enum OnboardingStep: Int, CaseIterable {
  case welcome
  case example
  case value
  case sharing
  /// Asks once whether to share anonymous usage data. Not now leaves the answer undetermined.
  case analytics
  case permissions

  /// The pages the intro shows, in order.
  private static var shown: [OnboardingStep] {
    ListSharing.isEnabled ? allCases : allCases.filter { $0 != .sharing }
  }

  var progressValue: Double {
    let shown = Self.shown
    guard let index = shown.firstIndex(of: self) else { return 0 }
    return Double(index + 1) / Double(shown.count)
  }

  var isFinalStep: Bool {
    self == .permissions
  }

  var canSkip: Bool {
    !isFinalStep
  }

  var next: OnboardingStep? {
    Self.shown.first { $0.rawValue > rawValue }
  }

  var previous: OnboardingStep? {
    Self.shown.last { $0.rawValue < rawValue }
  }
}
