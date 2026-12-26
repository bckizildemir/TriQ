import Testing

@testable import TTB

struct ProfileUpgradeCloseTests {
  @Test func closesOnceTheUpgradeSheetLeftAnUpgradedAccount() {
    #expect(ProfileUpgradeClose.shouldClose(sheetWasUp: true, sheetIsUp: false, isAnonymous: false, hasError: false))
  }

  @Test func staysWhenTheGuestCancels() {
    #expect(!ProfileUpgradeClose.shouldClose(sheetWasUp: true, sheetIsUp: false, isAnonymous: true, hasError: false))
  }

  @Test func staysWhileTheSheetIsStillUp() {
    #expect(!ProfileUpgradeClose.shouldClose(sheetWasUp: false, sheetIsUp: true, isAnonymous: false, hasError: false))
  }

  @Test func staysToShowAnErrorFromTheUpgrade() {
    #expect(!ProfileUpgradeClose.shouldClose(sheetWasUp: true, sheetIsUp: false, isAnonymous: false, hasError: true))
  }
}
