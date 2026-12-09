import XCTest

/// Against a real Claude session with a subagent: `TEST_RUNNER_HERDZ_LIVE_CHAT=<terminal id>`,
/// `TEST_RUNNER_HERDZ_LIVE_SUBAGENT=<text in its row>`, `TEST_RUNNER_HERDZ_LIVE_RELAY=<message>` (skipped otherwise).
@MainActor
final class LiveRelayTests: UIDriver {
    func testLiveRelayToSubagent() throws {
        let env = ProcessInfo.processInfo.environment
        guard let id = env["HERDZ_LIVE_CHAT"], let sub = env["HERDZ_LIVE_SUBAGENT"], let text = env["HERDZ_LIVE_RELAY"],
              let tag = env["HERDZ_LIVE_TAG"] else { throw XCTSkip("set the live env") }
        launch(["-herdzDebugConnect", "127.0.0.1", "22", "neel", "-herdzDebugOpenChat", id])
        XCTAssertTrue(app.textFields["Message"].waitForExistence(timeout: 30))
        sleep(4)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", sub)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "no subagent row")
        dumpTree("relay_\(tag)_chat")
        row.tap()
        let field = app.textFields["Message subagent"]
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no relay composer")
        sleep(2)
        snap("relay_\(tag)_screen")
        field.tap()
        field.typeText(text)
        app.buttons["Send via the main agent"].tap()
        sleep(3)
        snap("relay_\(tag)_sent")
        sleep(40)
        snap("relay_\(tag)_after40s")
        dumpTree("relay_\(tag)_after40s")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(3)
        snap("relay_\(tag)_chat_after")
    }
}
