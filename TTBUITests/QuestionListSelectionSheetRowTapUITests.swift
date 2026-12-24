import XCTest

// nonisolated keeps the inherited XCTestCase initializers nonisolated; the tests run in the @MainActor extension below.
nonisolated final class QuestionListSelectionSheetRowTapUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }
}

@MainActor
extension QuestionListSelectionSheetRowTapUITests {
    /// A tap on the empty middle of a Question Lists sheet row must toggle the list (#373).
    /// `row.tap()` is not enough: XCTest can land on the name or the check mark, which already work.
    func testTapOnEmptyMiddleOfListRowTogglesMembership() {
        let app = XCUIApplication()
        app.launchArguments += [
            "-ui-test-home-profile-question-list-harness",
            "-AppleLanguages",
            "(en)",
            "-AppleLocale",
            "en_US",
        ]
        app.launch()

        // The harness rewrites the fixture list every 250 ms for 20 s. A toggle during that
        // window is overwritten, so wait until the churn label reaches its last value.
        let churnFinished = app.staticTexts["home-profile-harness-80"]
        XCTAssertTrue(churnFinished.waitForExistence(timeout: 25))

        let listButton = app.buttons["question-card-list-home.today-ui-test-home-profile-question"]
        XCTAssertTrue(listButton.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil(timeout: 5) { listButton.isHittable })
        listButton.tap()

        let selectedRow = app.buttons["Home Profile Fixture, 1 question"]
        XCTAssertTrue(selectedRow.waitForExistence(timeout: 5))
        XCTAssertTrue(app.images["checkmark.circle.fill"].waitForExistence(timeout: 2))

        // 0.5 sits next to the list name. 0.7 is the empty gap before the check mark.
        selectedRow.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)).tap()

        let clearedRow = app.buttons["Home Profile Fixture, 0 questions"]
        XCTAssertTrue(
            clearedRow.waitForExistence(timeout: 5),
            "Tapping the empty middle of the list row should remove the question from the list."
        )
        XCTAssertTrue(app.images["circle"].waitForExistence(timeout: 2))
    }

    private func waitUntil(timeout: TimeInterval, condition: @escaping () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }
}
