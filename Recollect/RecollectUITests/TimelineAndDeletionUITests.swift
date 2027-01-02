import XCTest

final class TimelineAndDeletionUITests: RecollectUITestCase {
    func testEmptyTimelineCanLoadSampleArchive() {
        let robot = launchClean(seed: false)

        robot.openTab("Timeline")
        XCTAssertTrue(app.staticTexts["Your Timeline Is Empty"].waitForExistence(timeout: 5))

        robot.timeline.tapLoadSampleArchive()
        XCTAssertTrue(app.staticTexts["Post-sync recap with Rohan"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Evening walk — Indiranagar lease & run notes"].exists)
    }

    func testNonDestructiveTranscriptEditOverlayPersists() {
        let robot = launchClean(seed: true)

        robot.openTab("Timeline")
        let detail = robot.timeline.openSession(titled: "Post-sync recap with Rohan")

        detail.openEditTranscript(segmentId: "seg-001")
        // Verify immutable raw ASR section is displayed in sheet
        XCTAssertTrue(app.staticTexts["ORIGINAL ASR (IMMUTABLE TIER 1)"].waitForExistence(timeout: 3)
            || app.staticTexts["Original ASR (Immutable Tier 1)"].waitForExistence(timeout: 3))

        detail.appendTranscriptCorrection(" [confirmed]")
        XCTAssertTrue(app.staticTexts["Edited"].waitForExistence(timeout: 4))
    }

    func testHardDeleteSessionRemovesFromTimelineAndOfflineAskSearch() {
        let robot = launchClean(seed: true)

        robot.openTab("Timeline")
        let detail = robot.timeline.openSession(titled: "Evening walk — Indiranagar lease & run notes")
        detail.deleteSessionPermanently()

        // Session must be gone from Timeline
        XCTAssertTrue(app.staticTexts["Post-sync recap with Rohan"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Evening walk — Indiranagar lease & run notes"].exists)

        // And completely purged from offline FTS5 search
        robot.openTab("Ask")
        robot.ask.search("Indiranagar")
        XCTAssertTrue(
            app.staticTexts["No matching recordings found in your local mirror."].waitForExistence(timeout: 4)
        )
    }
}
