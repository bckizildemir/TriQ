/// Whether Profile may raise its own error alert. While the upgrade form lies over Profile it may
/// not: the form shows its errors itself, and an alert from underneath closes the form.
enum ProfileErrorAlert {
  static func shouldShow(upgradeFormIsUp: Bool, hasError: Bool) -> Bool {
    hasError && !upgradeFormIsUp
  }
}
