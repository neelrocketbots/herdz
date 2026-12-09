import XCTest

/// Shared helpers for driving the app in the Simulator. Screenshots go to $HERDZ_SHOTS (or /Users/neel/Dev/herdz/.worktrees/_bench/shots).
/// Run one test: xcodebuild test -scheme HerdzUI -only-testing:HerdzUITests/<Class>/<test> ...
class UIDriver: XCTestCase {
    var app: XCUIApplication!
    var shotDir: String {
        (ProcessInfo.processInfo.environment["HERDZ_SHOTS"] ?? "/Users/neel/Dev/herdz/.worktrees/_bench/shots") + "/"
    }

    override func setUp() {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(atPath: shotDir, withIntermediateDirectories: true)
    }

    /// Launch with launch arguments, e.g. ["-herdzPreview", "-herdzPreviewChat"] or ["-herdzDebugConnect", "127.0.0.1", "22", "neel"].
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
        launch(["-herdzPreview", "-herdzPreviewInbox"])
        snap("smoke_inbox")
        dumpTree("smoke_inbox")
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    }
}

/// The chat's top bar and composer: More offers Stop while Claude works; the mic and Add are reachable.
final class ChatLookTests: UIDriver {
    func testMoreMenuOffersStopWhileWorking() {
        launch(["-herdzPreviewChat", "-herdzPreviewIdle", "-herdzPreviewWorking", "-herdzPreviewBack"])
        XCTAssertTrue(app.buttons["Dictate"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Add"].exists)
        app.buttons["More"].tap()
        XCTAssertTrue(app.buttons["Stop Claude"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Terminal"].exists)
        sleep(1)
        snap("chat_more_menu")
    }
}
