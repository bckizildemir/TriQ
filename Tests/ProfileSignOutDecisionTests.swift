import Testing
@testable import TTB

/// Guest Sign Out asks first, because the guest's answers and favorites are lost (#263).
/// A permanent account signs out at once.
struct ProfileSignOutDecisionTests {
    @Test func aGuestMustConfirmBecauseTheDataIsLost() {
        #expect(ProfileSignOutDecision(isAnonymous: true) == .confirmGuestDataLoss)
    }

    @Test func aPermanentAccountSignsOutAtOnce() {
        #expect(ProfileSignOutDecision(isAnonymous: false) == .immediate)
    }
}
