import XCTest

/// Shared helpers for driving the app in the Simulator. Screenshots go to $HERDIE_SHOTS (or /Users/neel/Dev/herdie/.worktrees/_bench/shots).
/// Run one test: xcodebuild test -scheme HerdieUI -only-testing:HerdieUITests/<Class>/<test> ...
class UIDriver: XCTestCase {
    var app: XCUIApplication!
    var shotDir: String {
        (ProcessInfo.processInfo.environment["HERDIE_SHOTS"] ?? "/Users/neel/Dev/herdie/.worktrees/_bench/shots") + "/"
    }

    override func setUp() {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(atPath: shotDir, withIntermediateDirectories: true)
    }

    /// Launch with launch arguments, e.g. ["-herdiePreview", "-herdiePreviewChat"] or ["-herdieDebugConnect", "127.0.0.1", "22", "neel"].
    func launch(_ args: [String], size: String = "UICTContentSizeCategoryL") {
        app = XCUIApplication()
        app.launchArguments = args + ["-UIPreferredContentSizeCategoryName", size]
        app.launch()
        sleep(2)
    }

    func snap(_ name: String) {
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: shotDir + name + ".png"))
    }

    /// The accessibility tree, to find identifiers and labels.
    func dumpTree(_ name: String) {
        try? app.debugDescription.write(toFile: shotDir + name + ".txt", atomically: true, encoding: .utf8)
    }
}

final class SmokeTests: UIDriver {
    func testPreviewInboxLaunches() {
        launch(["-herdiePreview", "-herdiePreviewInbox"])
        snap("smoke_inbox")
        dumpTree("smoke_inbox")
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    }
}
