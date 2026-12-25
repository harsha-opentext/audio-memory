import XCTest

final class RecollectUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp(seed: Bool = true, ambientEnabled: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        var args = ["--uitesting"]
        if seed { args.append("--uitesting-seed") }
        if ambientEnabled { args.append("--uitesting-ambient-enabled") }
        app.launchArguments = args
        app.launch()
        return app
    }

    /// UI E2E 1: Session mode consent guardrail displays explicit reminder banner for "With Others (Consented)".
    func testSessionModeDisplaysConsentReminderBanner() {
        let app = launchApp(seed: false)

        let sessionBtn = app.buttons["capture.mode.session"]
        XCTAssertTrue(sessionBtn.waitForExistence(timeout: 5))
        sessionBtn.tap()

        let consentedBtn = app.buttons["capture.consent.consented_group"]
        XCTAssertTrue(consentedBtn.waitForExistence(timeout: 3))
        consentedBtn.tap()

        XCTAssertTrue(
            app.staticTexts["Confirm everyone present knows recording is active."].waitForExistence(timeout: 3),
            "Consent reminder banner must appear when recording with others."
        )
    }

    /// UI E2E 2: Timeline -> Session Detail -> Tier 1 non-destructive transcript edit overlay.
    func testTimelineSessionDetailAndTranscriptEditOverlay() {
        let app = launchApp(seed: true)

        app.tabBars.buttons["Timeline"].tap()
        let sessionCard = app.staticTexts["Post-sync recap with Rohan"]
        XCTAssertTrue(sessionCard.waitForExistence(timeout: 5))
        sessionCard.tap()

        let editBtn = app.buttons["session.editSegment.seg-001"]
        XCTAssertTrue(editBtn.waitForExistence(timeout: 5))
        editBtn.tap()

        let editor = app.textViews["session.editTextEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 3))
        editor.tap()
        editor.typeText(" (verified)")

        app.navigationBars["Fix Transcript"].buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts["Edited"].waitForExistence(timeout: 3))
    }

    /// UI E2E 3: Offline FTS5 Search works while MacBook Air is offline and surfaces evidence hits.
    func testAskTabOfflineSearchFindsEvidenceHits() {
        let app = launchApp(seed: true)

        app.tabBars.buttons["Ask"].tap()
        let searchField = app.textFields["ask.searchField"]
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        searchField.tap()
        searchField.typeText("Indiranagar")

        XCTAssertTrue(
            app.staticTexts["Evening walk — Indiranagar lease & run notes"].waitForExistence(timeout: 5),
            "Offline FTS5 mirror should surface matching session hits."
        )
    }

    /// UI E2E 4: Triage flow confirms a provisional commitment and moves it to Confirmed.
    func testTriageConfirmMovesProvisionalItemToConfirmed() {
        let app = launchApp(seed: true)

        app.tabBars.buttons["Triage"].tap()
        let confirmBtn = app.buttons["triage.confirm.mem-001"]
        XCTAssertTrue(confirmBtn.waitForExistence(timeout: 5))
        confirmBtn.tap()

        // Item disappears from Needs Review and appears under Confirmed
        XCTAssertFalse(confirmBtn.waitForExistence(timeout: 2))
        app.buttons["Confirmed"].tap()
        XCTAssertTrue(app.staticTexts["Send updated architecture deck to Priya"].waitForExistence(timeout: 3))
    }

    /// UI E2E 5: Opt-in Bounded Ambient Mode toggle in Settings reveals Mode C on Capture screen.
    func testSettingsAmbientOptInRevealsAmbientCaptureMode() {
        let app = launchApp(seed: false, ambientEnabled: false)

        XCTAssertFalse(app.buttons["capture.mode.ambient"].exists)

        app.buttons["nav.settingsButton"].tap()
        let ambientToggle = app.switches["settings.ambientToggle"]
        XCTAssertTrue(ambientToggle.waitForExistence(timeout: 5))
        ambientToggle.tap()

        app.navigationBars["Settings"].buttons["Done"].tap()
        XCTAssertTrue(app.buttons["capture.mode.ambient"].waitForExistence(timeout: 3))
    }
}
