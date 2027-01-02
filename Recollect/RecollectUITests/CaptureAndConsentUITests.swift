import XCTest

final class CaptureAndConsentUITests: RecollectUITestCase {
    func testModeSwitchAndSessionConsentGuardrailBanner() {
        let robot = launchClean(seed: false)

        // Default Voice Note mode should not show group consent controls
        XCTAssertTrue(robot.capture.recordButton.waitForExistence(timeout: 5))
        XCTAssertFalse(robot.capture.consentReminderText.exists)

        // Switch to Session -> select With Others (Consented) -> banner must appear
        robot.capture.selectMode("session")
        robot.capture.selectConsent("consented_group")
        XCTAssertTrue(robot.capture.consentReminderText.waitForExistence(timeout: 3))

        // Switch back to Solo -> reminder banner must disappear
        robot.capture.selectConsent("solo")
        XCTAssertFalse(robot.capture.consentReminderText.exists)

        // Switch back to Voice Note -> session consent toggles disappear
        robot.capture.selectMode("voice_note")
        XCTAssertFalse(app.buttons["capture.consent.consented_group"].exists)
    }

    func testForgetRecentRedactionConfirmationAndFeedback() {
        let robot = launchClean(seed: false)

        robot.capture.triggerForgetRecent(minutes: 5)
        XCTAssertTrue(app.staticTexts["Forget the last 5 minutes?"].waitForExistence(timeout: 3))
        robot.capture.confirmDeleteImmediately()

        XCTAssertTrue(
            app.staticTexts["Forgot last 5m locally. Zero synced chunks affected."].waitForExistence(timeout: 4),
            "Redaction feedback pill should confirm immediate local wipe."
        )
    }

    func testBookmarkDisabledWhenIdleAndQuickTagsSelectable() {
        let robot = launchClean(seed: false)

        let bookmark = app.buttons["Bookmark"]
        XCTAssertTrue(bookmark.waitForExistence(timeout: 5))
        XCTAssertFalse(bookmark.isEnabled, "Bookmark should be disabled when not actively recording.")

        let workTag = app.buttons["#work"]
        XCTAssertTrue(workTag.waitForExistence(timeout: 3))
        workTag.tap()
        workTag.tap()
    }
}
