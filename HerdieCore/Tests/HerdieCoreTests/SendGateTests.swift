import Testing
@testable import HerdieCore

@Test func checksOnlyWhenIdleOrADialogIsKnown() {
    #expect(SendGate.shouldCheck(working: false, blocked: false, dialogKnown: false))
    #expect(!SendGate.shouldCheck(working: true, blocked: false, dialogKnown: false))     // a queued send
    #expect(!SendGate.shouldCheck(working: false, blocked: true, dialogKnown: false))     // hc refuses blocked sends itself
    #expect(!SendGate.shouldCheck(working: false, blocked: true, dialogKnown: true))
    #expect(SendGate.shouldCheck(working: true, blocked: false, dialogKnown: true))
    // A `/` sent lately may have opened a dialog the status doesn't show.
    #expect(SendGate.shouldCheck(working: true, blocked: false, dialogKnown: false, recentSlash: true))
    #expect(!SendGate.shouldCheck(working: false, blocked: true, dialogKnown: false, recentSlash: true))
}

@Test func failsClosedOnlyWhenADialogIsLikely() {
    #expect(!SendGate.failsClosed(dialogKnown: false, recentSlash: false))
    #expect(SendGate.failsClosed(dialogKnown: true, recentSlash: false))
    #expect(SendGate.failsClosed(dialogKnown: false, recentSlash: true))
    #expect(SendGate.slashWindow == .seconds(60))
}

@Test func keyChangeWaitIsAboutFourSeconds() {
    #expect(SendGate.changePoll * SendGate.changeChecks >= .seconds(4))
    #expect(SendGate.changePoll * SendGate.changeChecks < .seconds(5))
}

@Test func verdictSendsUnlessADialogIsOnScreen() {
    #expect(SendGate.verdict(screen: nil) == .send)
    #expect(SendGate.verdict(screen: claudeScreen([""])) == .send)
    #expect(SendGate.verdict(screen: claudeScreen(["fix the bug"])) == .send)
    #expect(SendGate.verdict(screen: "\n\n") == .send)                                    // blank: can't tell, send
    guard case .dialog(let lines) = SendGate.verdict(screen: "Usage\n  Total cost: $1\n  Esc to cancel") else { Issue.record(); return }
    #expect(lines.contains("  Total cost: $1"))
}

@Test func recordedDialogsAreDialogs() throws {
    for name in ["cost", "status", "model", "resume", "help", "config", "usage", "permissions"] {
        guard case .dialog = SendGate.verdict(screen: try Fixture.text("screen-dialog-\(name).txt")) else { Issue.record("\(name)"); continue }
    }
    #expect(SendGate.verdict(screen: try Fixture.text("screen-dialog-context.txt")) == .send)
    #expect(SendGate.verdict(screen: try Fixture.text("screen-empty.txt")) == .send)
}

@Test func escapeIsPressedAtMostFourTimes() {
    #expect(SendGate.maxEscapes == 4)
    #expect(SendGate.slashChecks == [.seconds(1), .seconds(2)])
    #expect(SendGate.readTimeout == .seconds(2))
}
