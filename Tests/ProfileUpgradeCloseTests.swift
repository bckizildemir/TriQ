import Testing

@testable import TTB

struct ProfileUpgradeCloseTests {
  @Test func closesOnceTheUpgradeSheetLeftAnUpgradedAccount() {
    #expect(ProfileUpgradeClose.shouldClose(wasBusy: true, isBusy: false, isAnonymous: false, hasError: false))
  }

  @Test func staysWhenTheGuestCancels() {
    #expect(!ProfileUpgradeClose.shouldClose(wasBusy: true, isBusy: false, isAnonymous: true, hasError: false))
  }

  @Test func staysWhileTheSheetIsStillUp() {
    #expect(!ProfileUpgradeClose.shouldClose(wasBusy: false, isBusy: true, isAnonymous: false, hasError: false))
  }

  @Test func staysToShowAnErrorFromTheUpgrade() {
    #expect(!ProfileUpgradeClose.shouldClose(wasBusy: true, isBusy: false, isAnonymous: false, hasError: true))
  }
}
