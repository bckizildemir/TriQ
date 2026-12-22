import XCTest

// nonisolated keeps the inherited XCTestCase initializers nonisolated; the tests run in the @MainActor extension below.
nonisolated final class ProfileSheetPresentationUITests: XCTestCase {
    private let profileHarnessArgument = "-ui-test-profile-harness"
    private let profileAnonymousHarnessArgument = "-ui-test-profile-anonymous-harness"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }
}

@MainActor
extension ProfileSheetPresentationUITests {
    func testProfileSheetsStayPresented() {
        let app = XCUIApplication()
        app.launchArguments += [
            profileHarnessArgument,
            "-AppleLanguages",
            "(en)",
            "-AppleLocale",
            "en_US",
        ]
        app.launch()

        let photoButton = app.buttons["profile-photo-button"]
        XCTAssertTrue(photoButton.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil(timeout: 5) { photoButton.isHittable })
        photoButton.tap()

        let photoSheet = app.descendants(matching: .any)["profile-photo-sheet"]
        XCTAssertTrue(photoSheet.waitForExistence(timeout: 5))
        waitForSheetStability()
        XCTAssertTrue(photoSheet.exists)

        app.buttons["profile-photo-close-button"].tap()
        XCTAssertTrue(waitUntil(timeout: 5) { !photoSheet.exists })

        let statisticsSection = app.descendants(matching: .any)["profile-statistics-section"]
        XCTAssertTrue(scrollUntilHittable(statisticsSection, in: app))
        statisticsSection.tap()

        let statisticsSheet = app.descendants(matching: .any)["profile-statistics-sheet"]
        XCTAssertTrue(statisticsSheet.waitForExistence(timeout: 5))
        waitForSheetStability()
        XCTAssertTrue(statisticsSheet.exists)

        app.buttons["profile-statistics-close-button"].tap()
        XCTAssertTrue(waitUntil(timeout: 5) { !statisticsSheet.exists })

        let editButton = app.buttons["profile-edit-button"]
        XCTAssertTrue(scrollUntilHittable(editButton, in: app))
        editButton.tap()

        let editSheet = app.descendants(matching: .any)["profile-edit-sheet"]
        XCTAssertTrue(editSheet.waitForExistence(timeout: 5))
        waitForSheetStability()
        XCTAssertTrue(editSheet.exists)

        app.buttons["Cancel editing profile"].tap()
        XCTAssertTrue(waitUntil(timeout: 5) { !editSheet.exists })

        // The badge detail sheet is deliberately not covered here. `BadgeModel.loadBadges()`
        // reads `Auth.auth().currentUser` directly rather than the injected auth model, and the
        // harness signs in with a mock, so `badgeModel.badges` is always empty and
        // `BadgesSectionView` renders its empty state — no `profile-badge-*` element can ever
        // exist under this harness. Restoring this coverage needs an injectable badge source
        // (see the harness-seam candidate in the architecture deepening audit, owner's private notes),
        // not a change to this test.
    }

    func testGuestUpgradeSheetStaysPresented() {
        let app = XCUIApplication()
        app.launchArguments += [
            profileAnonymousHarnessArgument,
            "-AppleLanguages",
            "(en)",
            "-AppleLocale",
            "en_US",
        ]
        app.launch()

        let upgradeButton = app.buttons["profile-guest-upgrade-button"]
        XCTAssertTrue(upgradeButton.waitForExistence(timeout: 5))
        XCTAssertTrue(waitUntil(timeout: 5) { upgradeButton.isHittable })
        upgradeButton.tap()

        let upgradeSheet = app.descendants(matching: .any)["guest-upgrade-sheet"]
        XCTAssertTrue(upgradeSheet.waitForExistence(timeout: 5))
        waitForSheetStability()
        XCTAssertTrue(upgradeSheet.exists)
    }

    /// Edit Profile offers "Remove photo" only while a photo exists (#71). The harness remover
    /// needs no Firebase, so this covers the control and the shared-model update, not the backend.
    func testRemovePhotoIsOfferedOnlyWithAPhoto() {
        let app = launchProfileHarness(extraArguments: ["-ui-test-profile-photo"])
        openEditProfile(in: app)

        let removeButton = app.buttons["profile-edit-remove-photo-button"]
        XCTAssertTrue(removeButton.waitForExistence(timeout: 5))
        removeButton.tap()

        let confirmButton = app.buttons["Remove Photo"]
        XCTAssertTrue(confirmButton.waitForExistence(timeout: 5))
        confirmButton.tap()

        XCTAssertTrue(waitUntil(timeout: 5) { !removeButton.exists })
    }

    func testRemovePhotoIsHiddenWithoutAPhoto() {
        let app = launchProfileHarness(extraArguments: [])
        openEditProfile(in: app)

        XCTAssertTrue(app.buttons["Change profile photo"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["profile-edit-remove-photo-button"].exists)
    }

    /// A guest whose deletion fails gets "Couldn't Delete Account" with Try Again and Cancel (#88).
    func testGuestDeletionFailureOffersTryAgain() {
        let app = launchProfileHarness(
            extraArguments: ["-ui-test-account-deletion-fails"],
            harnessArgument: profileAnonymousHarnessArgument
        )

        let deleteRow = app.buttons["Delete Account"]
        XCTAssertTrue(scrollUntilHittable(deleteRow, in: app))
        deleteRow.tap()

        let confirmButton = app.buttons["Delete Guest Account"]
        XCTAssertTrue(confirmButton.waitForExistence(timeout: 5))
        confirmButton.tap()

        let alert = app.alerts["Couldn't Delete Account"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        XCTAssertTrue(alert.staticTexts["Couldn't delete your account. Try again."].exists)

        // Try Again runs the deletion again; it fails again, so the alert comes back.
        alert.buttons["Try Again"].tap()
        XCTAssertTrue(waitUntil(timeout: 5) { !alert.exists })
        XCTAssertTrue(app.alerts["Couldn't Delete Account"].waitForExistence(timeout: 5))

        app.alerts["Couldn't Delete Account"].buttons["Cancel"].tap()
        XCTAssertTrue(waitUntil(timeout: 5) { !app.alerts.firstMatch.exists })
    }

    /// An email user whose deletion fails sees the error inside the password sheet (#88).
    func testEmailDeletionFailureShowsTheErrorInThePasswordSheet() {
        let app = launchProfileHarness(extraArguments: ["-ui-test-account-deletion-fails"])
        openEditProfile(in: app)

        let deleteButton = app.buttons["Delete Account"]
        XCTAssertTrue(deleteButton.waitForExistence(timeout: 5))
        deleteButton.tap()

        let confirmButton = app.buttons["Delete My Account Permanently"]
        XCTAssertTrue(confirmButton.waitForExistence(timeout: 5))
        confirmButton.tap()

        let passwordSheet = app.descendants(matching: .any)["profile-delete-password-sheet"]
        XCTAssertTrue(passwordSheet.waitForExistence(timeout: 5))
        waitForSheetStability()

        let passwordField = app.secureTextFields.firstMatch
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText("secret")

        app.buttons["Delete My Account Permanently"].tap()

        XCTAssertTrue(app.staticTexts["Couldn't delete your account. Try again."].waitForExistence(timeout: 5))
        XCTAssertTrue(passwordSheet.exists)
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    private func launchProfileHarness(
        extraArguments: [String],
        harnessArgument: String? = nil
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += [harnessArgument ?? profileHarnessArgument] + extraArguments + [
            "-AppleLanguages",
            "(en)",
            "-AppleLocale",
            "en_US",
        ]
        app.launch()
        return app
    }

    private func openEditProfile(in app: XCUIApplication) {
        let editButton = app.buttons["profile-edit-button"]
        XCTAssertTrue(scrollUntilHittable(editButton, in: app))
        editButton.tap()

        let editSheet = app.descendants(matching: .any)["profile-edit-sheet"]
        XCTAssertTrue(editSheet.waitForExistence(timeout: 5))
        waitForSheetStability()
    }

    private func waitForSheetStability() {
        RunLoop.current.run(until: Date().addingTimeInterval(1.25))
    }

    private func scrollUntilHittable(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        guard element.waitForExistence(timeout: 5) else { return false }
        for _ in 0..<8 {
            if element.isHittable { return true }
            app.swipeUp()
        }
        return element.isHittable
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
