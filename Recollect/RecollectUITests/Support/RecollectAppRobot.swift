import XCTest

/// Screen/Robot abstractions keeping UI automation readable and resilient to copy tweaks.
public struct RecollectAppRobot {
    public let app: XCUIApplication

    public var capture: CaptureRobot { CaptureRobot(app: app) }
    public var timeline: TimelineRobot { TimelineRobot(app: app) }
    public var ask: AskRobot { AskRobot(app: app) }
    public var triage: TriageRobot { TriageRobot(app: app) }
    public var settings: SettingsRobot { SettingsRobot(app: app) }

    public func openTab(_ name: String) {
        let tab = app.tabBars.buttons[name]
        XCTAssertTrue(tab.waitForExistence(timeout: 5), "Tab '\(name)' not found")
        tab.tap()
    }

    @discardableResult
    public func openSettings() -> SettingsRobot {
        let btn = app.buttons["nav.settingsButton"]
        XCTAssertTrue(btn.waitForExistence(timeout: 5), "Settings button not found")
        btn.tap()
        return settings
    }
}

public struct CaptureRobot {
    public let app: XCUIApplication

    public var recordButton: XCUIElement { app.buttons["capture.recordButton"] }
    public var forgetMenu: XCUIElement { app.buttons["capture.forgetRecentMenu"] }
    public var ambientModeButton: XCUIElement { app.buttons["capture.mode.ambient"] }
    public var consentReminderText: XCUIElement {
        app.staticTexts["Confirm everyone present knows recording is active."]
    }

    public func selectMode(_ modeRawValue: String) {
        let btn = app.buttons["capture.mode.\(modeRawValue)"]
        XCTAssertTrue(btn.waitForExistence(timeout: 5), "Capture mode '\(modeRawValue)' not found")
        btn.tap()
    }

    public func selectConsent(_ consentRawValue: String) {
        let btn = app.buttons["capture.consent.\(consentRawValue)"]
        XCTAssertTrue(btn.waitForExistence(timeout: 5), "Consent pill '\(consentRawValue)' not found")
        btn.tap()
    }

    public func triggerForgetRecent(minutes: Int) {
        XCTAssertTrue(forgetMenu.waitForExistence(timeout: 5))
        forgetMenu.tap()
        let menuItem = app.buttons["Forget Last \(minutes) Minutes"]
        XCTAssertTrue(menuItem.waitForExistence(timeout: 4))
        menuItem.tap()
    }

    public func confirmDeleteImmediately() {
        let confirm = app.buttons["Delete Immediately"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        confirm.tap()
    }
}

public struct TimelineRobot {
    public let app: XCUIApplication

    public var loadSampleButton: XCUIElement { app.buttons["timeline.loadSampleButton"] }

    public func tapLoadSampleArchive() {
        XCTAssertTrue(loadSampleButton.waitForExistence(timeout: 5))
        loadSampleButton.tap()
    }

    @discardableResult
    public func openSession(titled title: String) -> SessionDetailRobot {
        let card = app.staticTexts[title]
        XCTAssertTrue(card.waitForExistence(timeout: 5), "Session '\(title)' not found")
        card.tap()
        return SessionDetailRobot(app: app)
    }
}

public struct SessionDetailRobot {
    public let app: XCUIApplication

    public func openEditTranscript(segmentId: String) {
        let btn = app.buttons["session.editSegment.\(segmentId)"]
        XCTAssertTrue(btn.waitForExistence(timeout: 5), "Edit button for \(segmentId) not found")
        btn.tap()
    }

    public func appendTranscriptCorrection(_ suffix: String) {
        let editor = app.textViews["session.editTextEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 4))
        editor.tap()
        editor.typeText(suffix)
        app.navigationBars["Fix Transcript"].buttons["Save"].tap()
    }

    public func deleteSessionPermanently() {
        let trash = app.buttons["session.deleteButton"]
        XCTAssertTrue(trash.waitForExistence(timeout: 5))
        trash.tap()
        let confirm = app.buttons["Delete Permanently"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 4))
        confirm.tap()
    }
}

public struct AskRobot {
    public let app: XCUIApplication

    public var searchField: XCUIElement { app.textFields["ask.searchField"] }

    public func search(_ text: String) {
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        searchField.tap()
        if let existing = searchField.value as? String, !existing.isEmpty, existing != "Search transcripts or ask a question…" {
            let deleteStr = String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count)
            searchField.typeText(deleteStr)
        }
        searchField.typeText(text)
    }
}

public struct TriageRobot {
    public let app: XCUIApplication

    public func selectFilter(_ title: String) {
        let btn = app.buttons["triage.filter.\(title)"]
        XCTAssertTrue(btn.waitForExistence(timeout: 5), "Filter '\(title)' not found")
        btn.tap()
    }

    public func confirm(itemId: String) {
        let btn = app.buttons["triage.confirm.\(itemId)"]
        XCTAssertTrue(btn.waitForExistence(timeout: 5), "Confirm button for \(itemId) not found")
        btn.tap()
    }

    public func retract(itemId: String) {
        let btn = app.buttons["triage.retract.\(itemId)"]
        XCTAssertTrue(btn.waitForExistence(timeout: 5), "Retract button for \(itemId) not found")
        btn.tap()
    }
}

public struct SettingsRobot {
    public let app: XCUIApplication

    public var ambientToggle: XCUIElement { app.switches["settings.ambientToggle"] }
    public var hubURLField: XCUIElement { app.textFields["settings.hubURLField"] }
    public var doneButton: XCUIElement { app.buttons["settings.doneButton"] }

    public func toggleAmbientMode() {
        XCTAssertTrue(ambientToggle.waitForExistence(timeout: 5))
        ambientToggle.tap()
    }

    public func close() {
        XCTAssertTrue(doneButton.waitForExistence(timeout: 4))
        doneButton.tap()
    }
}
