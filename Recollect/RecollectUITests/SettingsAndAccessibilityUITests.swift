import XCTest

final class SettingsAndAccessibilityUITests: RecollectUITestCase {
    func testAmbientModeOptInToggleControlsCaptureModeVisibility() {
        let robot = launchClean(seed: false, ambientEnabled: false)

        // Ambient Mode C must be hidden by default
        XCTAssertFalse(robot.capture.ambientModeButton.exists)

        // Enable in Settings
        let settings = robot.openSettings()
        settings.toggleAmbientMode()
        settings.close()

        // Ambient Mode pill now visible on Capture screen
        XCTAssertTrue(robot.capture.ambientModeButton.waitForExistence(timeout: 4))

        // Disable again in Settings -> hidden once more
        robot.openSettings()
        settings.toggleAmbientMode()
        settings.close()
        XCTAssertFalse(robot.capture.ambientModeButton.exists)
    }

    func testMacHubURLConfigurationPersistsAcrossSettingsReopen() {
        let robot = launchClean(seed: false)

        let settings = robot.openSettings()
        XCTAssertTrue(settings.hubURLField.waitForExistence(timeout: 5))
        settings.hubURLField.tap()
        settings.hubURLField.typeText("https://harsha-mba.tailnet.ts.net")
        settings.close()

        robot.openSettings()
        XCTAssertEqual(settings.hubURLField.value as? String, "https://harsha-mba.tailnet.ts.net")
        settings.close()
    }
}
