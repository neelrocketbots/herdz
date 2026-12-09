import XCTest

/// The chat keeps showing new records while Claude works, whatever the list went through meanwhile.
@MainActor
final class ChatStreamTests: UIDriver {
    /// The highest `Streamed reply N` laid out inside the visible part of the list (not under the bars, not
    /// below the end of the viewport), and the highest one loaded at all.
    private func newestReply() -> (visible: Int, loaded: Int) {
        // One snapshot of the list, so rows arriving meanwhile can't break the walk.
        guard let root = try? app.scrollViews["chatList"].snapshot() else { return (-1, -1) }
        var visible = -1, loaded = -1
        func walk(_ e: XCUIElementSnapshot) {
            if e.elementType == .staticText, e.label.hasPrefix("Streamed reply "), let n = Int(e.label.dropFirst("Streamed reply ".count)) {
                loaded = max(loaded, n)
                if root.frame.contains(CGPoint(x: e.frame.midX, y: e.frame.midY)) { visible = max(visible, n) }
            }
            e.children.forEach(walk)
        }
        walk(root)
        return (visible, loaded)
    }

    private func assertStillStreaming(_ step: String, file: StaticString = #filePath, line: UInt = #line) {
        sleep(2)
        let before = newestReply()
        sleep(4)   // a record every 0.7 s: at least one more reply by now
        let after = newestReply()
        let jump = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Jump to latest'")).firstMatch.exists
        snap("stream_\(step)")
        XCTAssertGreaterThan(after.loaded, before.loaded, "rows stopped arriving after \(step) (\(before) -> \(after))", file: file, line: line)
        XCTAssertGreaterThan(after.visible, before.visible, "new rows not on screen after \(step) (\(before) -> \(after), jump \(jump))", file: file, line: line)
    }

    /// Back to the end the way a person would after scrolling up: the jump button, when it shows.
    private func backToTheEnd() {
        let jump = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Jump to latest'")).firstMatch
        if jump.waitForExistence(timeout: 2) { jump.tap() }
    }

    func testRowsKeepArrivingAfterScrollingAndKeyboard() {
        launch(["-herdzPreview", "-herdzPreviewChat", "-herdzPreviewStream"])
        let list = app.scrollViews["chatList"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        assertStillStreaming("launch")
        // A small drag at the end (bounces back).
        list.swipeUp(velocity: .slow)
        assertStillStreaming("dragAtEnd")
        // A fling up and back down.
        list.swipeDown(velocity: .fast)
        list.swipeUp(velocity: .fast); list.swipeUp(velocity: .fast); list.swipeUp(velocity: .fast)
        assertStillStreaming("fling")
        // The keyboard shows and hides. With it up the list's middle is under the keyboard, so swipes don't
        // reach the list: the jump button takes it back to the end.
        let composer = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        composer.tap()
        sleep(1)
        list.swipeDown(velocity: .slow)
        backToTheEnd()
        assertStillStreaming("keyboard")
        list.swipeDown(velocity: .fast)   // dismisses interactively
        backToTheEnd()
        assertStillStreaming("keyboardDismissed")
    }

    /// The jump button from far up the list: its scroll can stop short (rows on the way measured taller than
    /// estimated). It must still end on the newest row, with the button gone.
    func testJumpToLatestReachesTheEnd() {
        launch(["-herdzPreview", "-herdzPreviewChat", "-herdzPreviewStream"])
        let list = app.scrollViews["chatList"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        sleep(8)   // a dozen streamed rows, so the end is well below the top
        let jump = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Jump to latest'")).firstMatch
        for i in 0..<3 {
            for _ in 0..<4 { list.swipeDown(velocity: .fast) }
            XCTAssertTrue(jump.waitForExistence(timeout: 4), "no jump button after scrolling up (\(i))")
            jump.tap()
            sleep(2)
            let shown = newestReply()
            snap("stream_jump\(i)")
            XCTAssertFalse(jump.exists, "jump button still up after the jump (\(i), \(shown))")
            // A row may have landed in the last moment: within one of the newest loaded.
            XCTAssertGreaterThanOrEqual(shown.visible, shown.loaded - 1, "jump stopped short of the end (\(i), \(shown))")
            assertStillStreaming("jump\(i)")
        }
    }

    /// The app leaves the foreground and comes back while rows arrive (each new row scrolls to the end, animated).
    func testRowsKeepArrivingAfterBackgrounding() {
        launch(["-herdzPreview", "-herdzPreviewChat", "-herdzPreviewStream"])
        XCTAssertTrue(app.scrollViews["chatList"].waitForExistence(timeout: 5))
        assertStillStreaming("launch")
        for i in 0..<8 {
            usleep(UInt32(250_000 + i * 170_000))
            XCUIDevice.shared.press(.home)
            sleep(1)
            app.activate()
            assertStillStreaming("background\(i)")
        }
    }

    /// A fling stopped by a touch: UIKit ends the deceleration without saying so.
    func testRowsKeepArrivingAfterAFlingIsCaught() {
        launch(["-herdzPreview", "-herdzPreviewChat", "-herdzPreviewStream"])
        let list = app.scrollViews["chatList"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        assertStillStreaming("launch")
        for i in 0..<3 {
            // Back to the end, then a fast fling up the list caught by a touch mid-flight.
            list.swipeUp(velocity: .fast); list.swipeUp(velocity: .fast)
            sleep(2)
            let start = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            start.press(forDuration: 0.01, thenDragTo: list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)),
                        withVelocity: .fast, thenHoldForDuration: 0)
            list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            sleep(1)
            // Back down by the jump button, which scrolls without a drag.
            let jump = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Jump to latest'")).firstMatch
            if jump.waitForExistence(timeout: 2) { jump.tap() }
            assertStillStreaming("caught\(i)")
        }
    }

    /// Claude stops on prompts while it writes: the status flips to blocked and back, so the bar under the list
    /// comes and goes and resizes it, sometimes mid-scroll to the end.
    func testRowsKeepArrivingAcrossApproveSheets() {
        launch(["-herdzPreview", "-herdzPreviewChat", "-herdzPreviewStream", "-herdzPreviewStreamPrompts"])
        XCTAssertTrue(app.scrollViews["chatList"].waitForExistence(timeout: 5))
        for i in 0..<4 {
            sleep(5)   // mid-prompt
            snap("stream_prompt\(i)_blocked")
            sleep(4)   // working again
            assertStillStreaming("prompt\(i)")
        }
    }

    /// A long press on a reply opens its Copy menu; the touch never becomes a scroll.
    func testRowsKeepArrivingAfterALongPress() {
        launch(["-herdzPreview", "-herdzPreviewChat", "-herdzPreviewStream"])
        XCTAssertTrue(app.scrollViews["chatList"].waitForExistence(timeout: 5))
        assertStillStreaming("launch")
        let reply = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Streamed reply '")).firstMatch
        reply.press(forDuration: 1.2)
        sleep(1)
        snap("stream_menu")
        // Closed by a tap outside it, as a person would.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        assertStillStreaming("longPress")
    }

    /// A tap on the list (it dismisses the keyboard) is a touch that never becomes a scroll.
    func testRowsKeepArrivingAfterTaps() {
        launch(["-herdzPreview", "-herdzPreviewChat", "-herdzPreviewStream"])
        let list = app.scrollViews["chatList"]
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        assertStillStreaming("launch")
        for _ in 0..<3 { list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); usleep(400_000) }
        assertStillStreaming("taps")
    }

    /// Nobody touches the phone: the chat follows the end as rows arrive.
    func testRowsFollowTheEndUntouched() {
        launch(["-herdzPreview", "-herdzPreviewChat", "-herdzPreviewStream"])
        XCTAssertTrue(app.scrollViews["chatList"].waitForExistence(timeout: 5))
        for i in 0..<6 { assertStillStreaming("untouched\(i)") }
    }
}
