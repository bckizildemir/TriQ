import Foundation
import Testing
@testable import TTB

@MainActor
struct AgeGateModelTests {
    private let defaults: UserDefaults

    init() throws {
        defaults = try #require(UserDefaults(suiteName: "AgeGateModelTests-\(UUID().uuidString)"))
    }

    /// A new model on the same storage, as after the app was quit and opened again.
    private func launch(legalVersion: String = "2027-01") -> AgeGateModel {
        AgeGateModel(legalVersion: legalVersion, defaults: defaults)
    }

    @Test func aFreshInstallIsAsked() {
        #expect(launch().answer == nil)
    }

    @Test func someoneWhoConfirmedIsNotAskedAgain() {
        let firstLaunch = launch()
        firstLaunch.confirmAdult()
        #expect(firstLaunch.answer == .adult)

        #expect(launch().answer == .adult)
    }

    @Test func aRelaunchIsNoWayPastTheRefusal() {
        let firstLaunch = launch()
        firstLaunch.declareUnderAge()
        #expect(firstLaunch.answer == .underAge)

        let secondLaunch = launch()
        #expect(secondLaunch.answer == .underAge)
        secondLaunch.confirmAdult()
        #expect(secondLaunch.answer == .underAge)
        #expect(launch().answer == .underAge)
    }

    @Test func aNewLegalVersionAsksOnceMore() {
        launch(legalVersion: "2027-01").confirmAdult()

        #expect(launch(legalVersion: "2027-06").answer == nil)
    }
}
