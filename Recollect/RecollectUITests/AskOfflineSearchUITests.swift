import XCTest

final class AskOfflineSearchUITests: RecollectUITestCase {
    func testOfflineSearchSurfacesEvidenceHitsAndAbstainsOnUnknownQuery() {
        let robot = launchClean(seed: true)

        robot.openTab("Ask")
        // Mac hub is unconfigured/offline in UI tests -> offline mirror banner must show
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "MacBook Air offline")).firstMatch
                .waitForExistence(timeout: 5)
        )

        // Query matching seeded Indiranagar session
        robot.ask.search("Indiranagar")
        XCTAssertTrue(app.staticTexts["Evening walk — Indiranagar lease & run notes"].waitForExistence(timeout: 4))

        // Query with zero matches must show honest abstention state
        robot.ask.search("zzzznonexistenttoken")
        XCTAssertTrue(
            app.staticTexts["No matching recordings found in your local mirror."].waitForExistence(timeout: 4)
        )
    }
}
