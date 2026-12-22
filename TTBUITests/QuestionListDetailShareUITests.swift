import XCTest

// nonisolated keeps the inherited XCTestCase initializers nonisolated; the tests run in the @MainActor extension below.
nonisolated final class QuestionListDetailShareUITests: XCTestCase {
    private let harnessArgument = "-ui-test-question-list-detail-share-harness"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }
}

@MainActor
extension QuestionListDetailShareUITests {
    func testShareListSheetStaysPresentedFromDetailToolbar() {
        let app = XCUIApplication()
        app.launchArguments += [
            harnessArgument,
            "-AppleLanguages",
            "(en)",
            "-AppleLocale",
            "en_US",
        ]
        app.launch()

        let listRow = app.staticTexts["Owned Fixture"]
        XCTAssertTrue(listRow.waitForExistence(timeout: 5))
        listRow.tap()

        let shareButton = app.buttons["question-list-detail-share-button"]
        XCTAssertTrue(shareButton.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil(timeout: 5) { shareButton.isHittable && shareButton.isEnabled })
        shareButton.tap()

        let shareSheet = app.descendants(matching: .any)["question-list-share-sheet"]
        XCTAssertTrue(shareSheet.waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["Include my text answers"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["question-list-share-dismiss-button"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["question-list-share-toolbar-share-button"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["Create Share Link"].exists)

        RunLoop.current.run(until: Date().addingTimeInterval(1))

        XCTAssertTrue(shareSheet.exists)
        XCTAssertTrue(app.switches["Include my text answers"].exists)
        XCTAssertTrue(app.buttons["question-list-share-dismiss-button"].exists)
        XCTAssertTrue(app.buttons["question-list-share-toolbar-share-button"].exists)
        XCTAssertFalse(app.buttons["Create Share Link"].exists)
    }

    /// The link is made for the answer choice at the moment of the tap. If the switch could still be
    /// turned off while the link is being made, the sheet would say "no answers" and the link that
    /// opens would carry them (#305).
    func testAnswerChoiceCannotChangeWhileTheLinkIsBeingMade() {
        let app = XCUIApplication()
        app.launchArguments += [
            harnessArgument,
            "-ui-test-slow-share-create",
            "-AppleLanguages",
            "(en)",
            "-AppleLocale",
            "en_US",
        ]
        app.launch()

        let listRow = app.staticTexts["Owned Fixture"]
        XCTAssertTrue(listRow.waitForExistence(timeout: 5))
        listRow.tap()

        let openSheetButton = app.buttons["question-list-detail-share-button"]
        XCTAssertTrue(openSheetButton.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil(timeout: 5) { openSheetButton.isHittable && openSheetButton.isEnabled })
        openSheetButton.tap()

        let answersSwitch = app.switches["Include my text answers"]
        XCTAssertTrue(answersSwitch.waitForExistence(timeout: 5))
        XCTAssertTrue(answersSwitch.isEnabled)
        XCTAssertEqual(answersSwitch.value as? String, "1")

        // By label: the sheet's own identifier hides the button's identifier from the tree.
        let shareLinkButton = app.buttons["Share link"]
        XCTAssertTrue(shareLinkButton.waitForExistence(timeout: 2))
        shareLinkButton.tap()
        XCTAssertTrue(waitUntil(timeout: 3) { !shareLinkButton.isEnabled }, "the link should be in the making")

        // The knob sits at the trailing edge; a tap on the row's text does not flip a switch.
        answersSwitch.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()

        XCTAssertFalse(shareLinkButton.isEnabled, "the link must still be in the making for this check to count")
        XCTAssertEqual(
            answersSwitch.value as? String,
            "1",
            "the switch turned off while a link with the answers was being made"
        )
    }

    private func waitUntil(
        timeout: TimeInterval,
        condition: @escaping () -> Bool
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return condition()
    }
}
