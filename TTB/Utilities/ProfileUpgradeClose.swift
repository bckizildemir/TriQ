/// Whether Profile closes itself when the upgrade over it ends: the form gone and no call running (owner, 2026-11-12, #136:
/// after a guest upgrade Profile closes and Home shows).
enum ProfileUpgradeClose {
  static func shouldClose(wasBusy: Bool, isBusy: Bool, isAnonymous: Bool, hasError: Bool) -> Bool {
    wasBusy && !isBusy && !isAnonymous && !hasError
  }
}
