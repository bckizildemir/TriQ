import XCTest

// nonisolated keeps the inherited XCTestCase initializers nonisolated; the tests run in the @MainActor extension below.
nonisolated final class QuestionListQuestionPickerRowTapUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }
}

@MainActor
extension QuestionListQuestionPickerRowTapUITests {
    /// A tap on the empty middle of an Add Questions picker row must toggle the question.
    /// `row.tap()` is not enough: XCTest can land on the question text or the plus/check mark, which already work.
    func testTapOnEmptyMiddleOfPickerRowTogglesMembership() {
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

        let profileButton = app.buttons["Profile"]
        XCTAssertTrue(profileButton.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil(timeout: 5) { profileButton.isHittable })
        profileButton.tap()

        let questionListsRow = app.staticTexts["Question Lists"]
        XCTAssertTrue(questionListsRow.waitForExistence(timeout: 5))
        questionListsRow.tap()

        let ownedList = app.descendants(matching: .any)["question-list-row"]
        XCTAssertTrue(ownedList.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil(timeout: 5) { ownedList.isHittable })
        ownedList.tap()

        let addButton = app.buttons["question-list-detail-add-button"]
        XCTAssertTrue(addButton.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil(timeout: 5) { addButton.isHittable && addButton.isEnabled })
        addButton.tap()

        let pickerSheet = app.descendants(matching: .any)["question-list-picker-sheet"]
        XCTAssertTrue(pickerSheet.waitForExistence(timeout: 5))

        // The Home card behind the sheet uses the same question text. The picker row
        // label is "<question>, <category>", which the card does not use.
        let selectedRow = app.buttons["What are 3 conversation topics you dislike?, Career"]
        XCTAssertTrue(selectedRow.waitForExistence(timeout: 5))
        XCTAssertTrue(selectedRow.images["checkmark.circle.fill"].waitForExistence(timeout: 2))

        // 0.5 sits on the question text. 0.8 is the empty gap before the check mark.
        selectedRow.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)).tap()

        XCTAssertTrue(
            selectedRow.images["plus.circle"].waitForExistence(timeout: 5),
            "Tapping the empty middle of the picker row should remove the question from the list."
        )
        XCTAssertFalse(selectedRow.images["checkmark.circle.fill"].exists)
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
