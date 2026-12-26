import Foundation
import SwiftUI
import Testing
@testable import TTB

/// List sharing is off in the app. The harnesses turn it on to keep the hidden screens under test.
@MainActor
struct ListSharingTests {
    @Test func aScreenOffersNoSharingUnlessItsEnvironmentSaysSo() {
        #expect(EnvironmentValues().isListSharingEnabled == false)
    }

    @Test func aHarnessStillShowsTheSharingScreens() throws {
        let suite = "ListSharingTests-\(UUID().uuidString)"
        let storage = try #require(UserDefaults(suiteName: suite))
        defer { storage.removePersistentDomain(forName: suite) }

        let environment = AppEnvironment.uiTest(
            storage: storage,
            authModel: UITestAuthModelFactory.permanentUser(uid: "list-sharing-test-user"),
            questionModel: QuestionModel(localQuestions: [])
        )

        #expect(environment.isListSharingEnabled)
    }
}
