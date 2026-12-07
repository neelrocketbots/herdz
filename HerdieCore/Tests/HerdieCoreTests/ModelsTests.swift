import Testing
@testable import HerdieCore

@Test func decodesClaudeTerminal() throws {
    let t = try Fixture.json("terminal-claude.json").decode(Terminal.self)
    #expect(t.address == "t16")
    #expect(t.turn == 251)
    #expect(t.statusMs == 1_796_618_234_731)
    #expect(t.status?.phase == .done)
    #expect(t.foreground?.pid == 1888)
    #expect(t.isClaudeAgent)
    #expect(t.displayName == "Dev / 1")
    #expect(t.spaceID == "spae80a80b187091f89e82a46d84c31a27")
}

@Test func shellTerminalIsNotAgent() throws {
    let t = try Fixture.json("terminal-shell.json").decode(Terminal.self)
    #expect(!t.isClaudeAgent)
    #expect(t.status == nil)
}

@Test func claudeByArgvWhenNoStatus() throws {
    let v = try JSONValue(parsing: #"{"address":"t9","state":"live","labels":{},"foreground":{"argv":["/opt/bin/claude","--resume"],"cwd":"/x","name":"2.1","pid":5}}"#)
    #expect(try v.decode(Terminal.self).isClaudeAgent)
}

@Test func finishedTerminalIsNotAgent() throws {
    var v = try Fixture.json("terminal-claude.json")
    v = v.merging(["state": .string("finished")])
    #expect(!(try v.decode(Terminal.self)).isClaudeAgent)
}

@Test func statusPhases() {
    let s = { (w: String) in AgentStatus(state: w).phase }
    #expect(s("blocked") == .blocked)
    #expect(s("working") == .working)
    #expect(s("idle") == .idle)
    #expect(s("error") == .error)
    #expect(s("thinking") == .other("thinking"))
}

@Test func decodesLayout() throws {
    let layout = try HerdrLayout(doc: Fixture.json("herdr-app-doc.json"))
    #expect(layout.spaces.count == 2)
    #expect(layout.spaces[0].displayName == "acme-web")   // empty name → folder name
    #expect(layout.spaces[1].displayName == "Mobile")
    #expect(layout.spaces[0].tabs[0].root.terminalIDs == ["t16", "t2v"])
    guard case .split(_, let axis, _, let children) = layout.spaces[0].tabs[0].root else { Issue.record("root not split"); return }
    #expect(axis == .row)
    guard case .split(_, .column, _, let inner) = children[0] else { Issue.record("inner not column"); return }
    guard case .pane(_, "t16", let w) = inner[0] else { Issue.record("pane"); return }
    #expect(abs(w - 1.493) < 0.001)
}

@Test func emptyDocIsEmptyLayout() throws {
    #expect(try HerdrLayout(doc: .null) == .empty)
}

@Test func versionCompare() {
    #expect(HCVersion.isSupported("0.1.23"))
    #expect(HCVersion.isSupported("0.2.0"))
    #expect(HCVersion.isSupported("0.1.30-dev"))
    #expect(!HCVersion.isSupported("0.1.22"))
    #expect(!HCVersion.isSupported("0.0.99"))
}

@Test func parsesEvent() throws {
    let e = try #require(HerdrEvent(params: Fixture.json("event-labels.json")))
    #expect(e.type == "labels")
    #expect(e.terminal == "t2v")
    #expect(e.seq == 1434)
    #expect(e.data["labels"]?["herdie.test"]?.stringValue == "1")
}

@Test func execResultDecodesBase64() throws {
    let v = try JSONValue(parsing: #"{"code":0,"ms":3,"signal":null,"stdout":"aGkK","stderr":"","timed_out":false,"truncated":false}"#)
    let r = try v.decode(ExecResult.self)
    #expect(r.code == 0)
    #expect(r.stdoutText == "hi\n")
    #expect(!r.timedOut)
}

@Test func foregroundDecodesLeniently() throws {
    let f = try JSONValue(parsing: #"{"pid":7}"#).decode(Foreground.self)
    #expect(f.pid == 7)
    #expect(f.name == "" && f.argv.isEmpty && f.cwd == "")
}

@Test func negativeSeqEventIsNil() throws {
    #expect(HerdrEvent(params: try JSONValue(parsing: #"{"type":"x","seq":-1}"#)) == nil)
}

private func terminal(_ json: String) throws -> Terminal { try JSONValue(parsing: json).decode(Terminal.self) }

@Test func seenTurnComesFromHerdrSeenLabel() throws {
    let t = try Fixture.json("terminal-claude.json").decode(Terminal.self)
    #expect(t.seenTurn == 251)
    #expect(!t.isUnseen)
}

// Review Focus 5.
@Test func missingOrJunkSeenCountsAsZero() throws {
    #expect(try terminal(#"{"address":"t1","turn":3,"labels":{}}"#).isUnseen)
    #expect(try terminal(#"{"address":"t1","turn":3,"labels":{"herdr.seen":"abc"}}"#).seenTurn == nil)
    #expect(try terminal(#"{"address":"t1","turn":3,"labels":{"herdr.seen":"9"}}"#).isUnseen == false)
    #expect(try terminal(#"{"address":"t1","turn":0,"labels":{}}"#).isUnseen == false)
}

@Test func programNameComesFromTheForegroundProgram() throws {
    #expect(try Fixture.json("terminal-shell.json").decode(Terminal.self).programName == "zsh")       // "-zsh"
    #expect(try Fixture.json("terminal-claude.json").decode(Terminal.self).programName == "claude")   // name is "2.1.337"
    #expect(try terminal(#"{"address":"t1","foreground":{"pid":1,"argv":["/opt/homebrew/bin/node","vite"],"name":"node","cwd":"/"}}"#).programName == "node")
    #expect(try terminal(#"{"address":"t1","foreground":{"pid":1,"argv":[],"name":"vim","cwd":"/"}}"#).programName == "vim")
    #expect(try terminal(#"{"address":"t1","argv":["/bin/zsh","-l"]}"#).programName == "zsh")
    #expect(try terminal(#"{"address":"t1"}"#).programName == "Terminal")
}

@Test func paneTitleIsTheSessionTitleForClaude() throws {
    #expect(try Fixture.json("terminal-claude.json").decode(Terminal.self).paneTitle == "Disk usage")
    #expect(try terminal(#"{"address":"t1","state":"live","title":"","status":{"app":"claude-code","state":"idle"}}"#).paneTitle == "Claude")
    #expect(try Fixture.json("terminal-shell.json").decode(Terminal.self).paneTitle == "zsh")
}
