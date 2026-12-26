/// Whether Profile closes itself when the upgrade sheet over it goes away (owner, 2026-11-12, #136:
/// after a guest upgrade Profile closes and Home shows).
enum ProfileUpgradeClose {
  static func shouldClose(sheetWasUp: Bool, sheetIsUp: Bool, isAnonymous: Bool, hasError: Bool) -> Bool {
    sheetWasUp && !sheetIsUp && !isAnonymous && !hasError
  }
}
