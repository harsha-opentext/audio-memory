import XCTest

/// Base class for Recollect manual UI automation suites.
/// Launches the app with an isolated temporary SQLite directory (`--uitesting`)
/// and attaches full-screen failure screenshots automatically to the `.xcresult` bundle.
open class RecollectUITestCase: XCTestCase {
    public var app: XCUIApplication!

    open override func setUpWithError() throws {
        continueAfterFailure = false
    }

    open override func tearDownWithError() throws {
        if let testRun, testRun.failureCount > 0 {
            attachScreenshot(named: "Failure-\(name)")
        }
        app?.terminate()
        app = nil
    }

    @discardableResult
    public func launchClean(
        seed: Bool = true,
        ambientEnabled: Bool = false
    ) -> RecollectAppRobot {
        let application = XCUIApplication()
        var args = ["--uitesting"]
        if seed { args.append("--uitesting-seed") }
        if ambientEnabled { args.append("--uitesting-ambient-enabled") }
        application.launchArguments = args
        application.launch()
        self.app = application
        return RecollectAppRobot(app: application)
    }

    public func attachScreenshot(named name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
