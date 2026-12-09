import XCTest

/// The approve sheet opens by itself once per prompt, closes with Later or a swipe, and the bar opens it again.
@MainActor
final class ApproveSheetTests: UIDriver {
    private var later: XCUIElement { app.buttons["Later"] }
    private var bar: XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'approval'")).firstMatch }

    private func assertStaysShut(_ step: String, file: StaticString = #filePath, line: UInt = #line) {
        // Gone, and still gone a few polls later (no re-present).
        let gone = NSPredicate(format: "exists == false")
        let exp = expectation(for: gone, evaluatedWith: later)
        wait(for: [exp], timeout: 5)
        sleep(4)
        snap("approve_\(step)")
        XCTAssertFalse(later.exists, "the sheet came back after \(step)", file: file, line: line)
    }

    func testLaterClosesTheSheetAndTheBarReopensIt() {
        launch(["-herdzPreviewChat", "-herdzPreviewPrompt", "note"])
        XCTAssertTrue(later.waitForExistence(timeout: 8), "the sheet didn't open by itself")
        snap("approve_open")
        later.tap()
        assertStaysShut("later")
        XCTAssertTrue(bar.waitForExistence(timeout: 3))
        bar.tap()
        XCTAssertTrue(later.waitForExistence(timeout: 5), "the bar didn't open the sheet")
        sleep(1)
        later.tap()
        assertStaysShut("later_again")
    }

    func testSwipeDownClosesTheSheet() {
        launch(["-herdzPreviewChat", "-herdzPreviewPrompt", "note"])
        XCTAssertTrue(later.waitForExistence(timeout: 8), "the sheet didn't open by itself")
        sleep(1)
        let top = app.navigationBars["Claude needs you"].firstMatch
        let start = top.exists ? top.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            : app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        assertStaysShut("swipe")
    }
}

/// Against a real blocked Claude session on this Mac: `TEST_RUNNER_HERDZ_LIVE_CHAT=<terminal id>` (skipped otherwise). Shots go to $HERDZ_SHOTS.
@MainActor
final class LiveApproveTests: UIDriver {
    private var later: XCUIElement { app.buttons["Later"] }

    private var chat: String? { ProcessInfo.processInfo.environment["HERDZ_LIVE_CHAT"] }

    func testLiveLaterClosesTheSheet() throws {
        guard let id = chat else { throw XCTSkip("set TEST_RUNNER_HERDZ_LIVE_CHAT") }
        launch(["-herdzDebugConnect", "127.0.0.1", "22", "neel", "-herdzDebugOpenChat", id])
        XCTAssertTrue(later.waitForExistence(timeout: 30), "the sheet didn't open by itself")
        sleep(2)
        snap("live_open")
        dumpTree("live_open")
        later.tap()
        sleep(1)
        snap("live_after_later_1s")
        sleep(5)
        snap("live_after_later_6s")
        dumpTree("live_after_later")
        XCTAssertFalse(later.exists, "the sheet is still up (or came back) after Later")
    }

    /// Taps `TEST_RUNNER_HERDZ_LIVE_TAP` (default Allow) on the open sheet: it closes and stays closed.
    func testLiveAnswerClosesTheSheet() throws {
        guard let id = chat else { throw XCTSkip("set TEST_RUNNER_HERDZ_LIVE_CHAT") }
        let tap = ProcessInfo.processInfo.environment["HERDZ_LIVE_TAP"] ?? "Allow"
        launch(["-herdzDebugConnect", "127.0.0.1", "22", "neel", "-herdzDebugOpenChat", id])
        XCTAssertTrue(later.waitForExistence(timeout: 30), "the sheet didn't open by itself")
        sleep(2)
        snap("live_answer_open")
        dumpTree("live_answer_open")
        app.buttons[tap].firstMatch.tap()
        sleep(1)
        snap("live_answer_1s")
        sleep(5)
        snap("live_answer_6s")
        dumpTree("live_answer_6s")
        XCTAssertFalse(later.exists, "the sheet is still up (or came back) after \(tap)")
    }

    /// As on the phone: the chat is open and idle, you send a message, Claude stops on a prompt while you watch.
    func testLivePromptWhileWatching() throws {
        guard let id = chat else { throw XCTSkip("set TEST_RUNNER_HERDZ_LIVE_CHAT") }
        let message = ProcessInfo.processInfo.environment["HERDZ_LIVE_MESSAGE"] ?? "Run the shell command: touch b.txt"
        launch(["-herdzDebugConnect", "127.0.0.1", "22", "neel", "-herdzDebugOpenChat", id])
        let field = app.textFields["Message"]
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        sleep(2)
        if field.isEnabled {
            field.tap()
            field.typeText(message)
            app.buttons["Send"].firstMatch.tap()
        }
        snap("live_watch_sent")
        let opened = later.waitForExistence(timeout: 90)
        snap("live_watch_prompt")
        dumpTree("live_watch_prompt")
        XCTAssertTrue(opened, "the sheet didn't open by itself")
        if !opened {
            app.buttons["Needs your approval"].tap()
            XCTAssertTrue(later.waitForExistence(timeout: 5), "the bar didn't open the sheet")
        }
        sleep(2)
        later.tap()
        sleep(1)
        snap("live_watch_later_1s")
        sleep(6)
        snap("live_watch_later_7s")
        dumpTree("live_watch_later_7s")
        XCTAssertFalse(later.exists, "the sheet is still up (or came back) after Later")
        let bar = app.buttons["Needs your approval"]
        XCTAssertTrue(bar.waitForExistence(timeout: 3))
        bar.tap()
        XCTAssertTrue(later.waitForExistence(timeout: 5), "the bar didn't open the sheet")
        sleep(2)
        snap("live_watch_reopened")
        dumpTree("live_watch_reopened")
        later.tap()
        sleep(6)
        snap("live_watch_later2")
        XCTAssertFalse(later.exists, "the sheet is still up (or came back) after the second Later")
    }

    /// A swipe down on the request itself (not the bar) closes the full-height sheet.
    func testLiveSwipeOnContentClosesTheSheet() throws {
        guard let id = chat else { throw XCTSkip("set TEST_RUNNER_HERDZ_LIVE_CHAT") }
        launch(["-herdzDebugConnect", "127.0.0.1", "22", "neel", "-herdzDebugOpenChat", id])
        XCTAssertTrue(later.waitForExistence(timeout: 30), "the sheet didn't open by itself")
        sleep(2)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        sleep(1)
        snap("live_swipe_1s")
        sleep(5)
        snap("live_swipe_6s")
        XCTAssertFalse(later.exists, "the sheet is still up (or came back) after a swipe down")
    }

    /// A prompt that came while you typed (no sheet by itself), opened with the bar and put off with Later,
    /// stays put off when the app comes back from the background (the link reconnects).
    func testLiveLaterSurvivesAReconnect() throws {
        guard let id = chat else { throw XCTSkip("set TEST_RUNNER_HERDZ_LIVE_CHAT") }
        launch(["-herdzDebugConnect", "127.0.0.1", "22", "neel", "-herdzDebugOpenChat", id])
        let field = app.textFields["Message"]
        XCTAssertTrue(field.waitForExistence(timeout: 30))
        sleep(3)
        // HERDZ_LIVE_CONTROL: keep the prompt already open (the sheet opened by itself, so it was claimed).
        if ProcessInfo.processInfo.environment["HERDZ_LIVE_CONTROL"] == nil {
            if later.exists { app.buttons["Allow"].firstMatch.tap(); sleep(6) }
            XCTAssertTrue(field.isEnabled, "still blocked")
            field.tap()
            field.typeText(ProcessInfo.processInfo.environment["HERDZ_LIVE_MESSAGE"] ?? "Run the shell command: touch d.txt")
            app.buttons["Send"].firstMatch.tap()
        }
        let bar = app.buttons["Needs your approval"]
        XCTAssertTrue(bar.waitForExistence(timeout: 90))
        sleep(2)
        snap("live_reconnect_blocked")
        if !later.exists {
            bar.tap()
            XCTAssertTrue(later.waitForExistence(timeout: 5), "the bar didn't open the sheet")
            sleep(2)
        }
        later.tap()
        sleep(3)
        XCTAssertFalse(later.exists, "Later didn't close the sheet")
        XCUIDevice.shared.press(.home)
        sleep(9)
        app.activate()
        sleep(10)
        snap("live_reconnect_back")
        dumpTree("live_reconnect_back")
        XCTAssertFalse(later.exists, "the sheet came back after a reconnect, though you had put it off")
    }

    /// A prompt that comes while the chat is covered by its Terminal: Back shows the sheet or the bar, and the bar opens it.
    /// Send the prompt from the Mac while the Terminal is up (`HERDZ_LIVE_COVERED`).
    func testLivePromptWhileCovered() throws {
        guard let id = chat, ProcessInfo.processInfo.environment["HERDZ_LIVE_COVERED"] != nil else { throw XCTSkip("live only") }
        launch(["-herdzDebugConnect", "127.0.0.1", "22", "neel", "-herdzDebugOpenChat", id])
        XCTAssertTrue(app.textFields["Message"].waitForExistence(timeout: 30))
        sleep(2)
        app.buttons["More"].tap()
        app.buttons["Terminal"].firstMatch.tap()
        sleep(40)                                   // the prompt opens meanwhile
        snap("live_covered_terminal")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        sleep(4)
        snap("live_covered_back")
        dumpTree("live_covered_back")
        if !later.exists {
            let bar = app.buttons["Needs your approval"]
            XCTAssertTrue(bar.waitForExistence(timeout: 5))
            bar.tap()
            XCTAssertTrue(later.waitForExistence(timeout: 5), "the bar didn't open the sheet")
        }
        later.tap()
        sleep(5)
        snap("live_covered_later")
        XCTAssertFalse(later.exists, "the sheet came back after Later")
    }

    /// A dialog open on the Mac when the chat opens shows the chip; closed on the Mac meanwhile, the chip goes too.
    /// Open one on the Mac before (`HERDZ_LIVE_DIALOG`), close it there while this waits.
    func testLiveDialogChipGoesWhenClosedOnTheMac() throws {
        guard let id = chat, ProcessInfo.processInfo.environment["HERDZ_LIVE_DIALOG"] != nil else { throw XCTSkip("live only") }
        launch(["-herdzDebugConnect", "127.0.0.1", "22", "neel", "-herdzDebugOpenChat", id])
        let chip = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'open on your Mac'")).firstMatch
        XCTAssertTrue(chip.waitForExistence(timeout: 30), "no dialog chip")
        snap("live_dialog_chip")
        sleep(40)                                   // closed on the Mac meanwhile
        snap("live_dialog_after_close")
        XCTAssertFalse(chip.exists, "the chip stayed after the dialog closed on the Mac")
    }
}
