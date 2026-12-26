import Testing

@testable import TTB

struct ProfileErrorAlertTests {
  @Test func staysQuietUnderTheUpgradeForm() {
    #expect(!ProfileErrorAlert.shouldShow(upgradeFormIsUp: true, hasError: true))
  }

  @Test func showsAnErrorWhenNoFormCoversProfile() {
    #expect(ProfileErrorAlert.shouldShow(upgradeFormIsUp: false, hasError: true))
  }
}
