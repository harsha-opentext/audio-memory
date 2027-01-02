import XCTest

final class TriageWorkflowUITests: RecollectUITestCase {
    func testConfirmAndRetractProvisionalMemoryItems() {
        let robot = launchClean(seed: true)

        robot.openTab("Triage")

        // Confirm mem-001 (Priya architecture deck commitment)
        robot.triage.confirm(itemId: "mem-001")
        XCTAssertFalse(app.buttons["triage.confirm.mem-001"].waitForExistence(timeout: 2))

        // Retract mem-004 (knee tightness claim)
        robot.triage.retract(itemId: "mem-004")
        XCTAssertFalse(app.buttons["triage.retract.mem-004"].waitForExistence(timeout: 2))

        // Switch to Confirmed filter -> mem-001 present, retracted mem-004 absent
        robot.triage.selectFilter("Confirmed")
        XCTAssertTrue(app.staticTexts["Send updated architecture deck to Priya"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["Right knee felt tight after 8 km run"].exists)
    }

    func testConfirmingAllProvisionalItemsShowsAllCaughtUpState() {
        let robot = launchClean(seed: true)

        robot.openTab("Triage")
        robot.triage.confirm(itemId: "mem-001")
        robot.triage.confirm(itemId: "mem-002")
        robot.triage.retract(itemId: "mem-004")

        XCTAssertTrue(app.staticTexts["All Caught Up"].waitForExistence(timeout: 4))
    }
}
