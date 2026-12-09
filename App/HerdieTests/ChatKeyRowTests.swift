import Testing
import Foundation
import Synchronization
@testable import Herdie
@testable import HerdieCore

/// The store shows `state` since `ms`, and so does the Mac's `terminal.get`, unless a test moves it.
@MainActor private func setShown(_ store: HerdrStore, _ state: String, ms: UInt64) {
    let json = #"{"address":"t1","state":"live","turn":1,"status_ms":\#(ms),"status":{"state":"\#(state)","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#
    store.applySnapshot(seq: 500, terminals: [try! JSONValue(parsing: json)])
}

@MainActor private func keyModel(
    _ mac: FakeMac, state: String = "idle", ms: UInt64 = 5,
    send: (@Sendable (String, String) async throws -> Void)? = nil
) throws -> ChatModel {
    let (model, store) = try composerModelWithStore(mac: mac, send: send)
    setShown(store, state, ms: ms)
    mac.live.withLock { $0 = LiveStatus(state: state, statusMs: ms) }
    model.syncAgent()
    return model
}

@MainActor @Test func keyGoesOutBoundToTheShownStatus() async throws {
    let mac = FakeMac([claudeScreen("")])
    let model = try keyModel(mac)
    await model.pressKey(KeyCombo(.shiftTab))
    #expect(mac.keys.withLock { $0 } == [["shift+tab"]])
    #expect(model.error == nil)
    #expect(!model.isPressingKey)
}

@MainActor @Test func keyRefusedWhenStatusMovedOn() async throws {
    let mac = FakeMac([claudeScreen("")])
    let model = try keyModel(mac)
    mac.live.withLock { $0 = LiveStatus(state: "idle", statusMs: 6) }     // the Mac moved on; the phone hasn't seen it
    await model.pressKey(KeyCombo(.esc))
    #expect(mac.keys.withLock { $0 }.isEmpty)
    #expect(model.error == "Claude's status changed.")
}

@MainActor @Test func keyRefusedWhenTheMacIsBlockedButTheStoreLags() async throws {
    let mac = FakeMac([claudeScreen("")])
    let model = try keyModel(mac)
    mac.live.withLock { $0 = LiveStatus(state: "blocked", statusMs: 5) }
    await model.pressKey(KeyCombo(.esc))
    #expect(mac.keys.withLock { $0 }.isEmpty)
}

@MainActor @Test func noKeysWhileBlocked() async throws {
    let mac = FakeMac([claudeScreen("")])
    let model = try keyModel(mac, state: "blocked")
    await model.pressKey(KeyCombo(.esc))
    await model.tapKeyBarItem(.key(.enter))
    #expect(mac.keys.withLock { $0 }.isEmpty)
}

@MainActor @Test func enterWithDialogOpenOpensSheet() async throws {
    let mac = FakeMac([dialogScreen()])
    let model = try keyModel(mac)
    await model.checkForDialog()
    #expect(model.dialog != nil)
    let shown = model.dialogShown
    await model.pressKey(KeyCombo(.enter))
    #expect(mac.keys.withLock { $0 }.isEmpty)
    #expect(model.dialogShown == shown + 1)
}

@MainActor @Test func digitWithDialogOnScreenOpensSheet() async throws {
    let mac = FakeMac([dialogScreen()])
    let model = try keyModel(mac)
    #expect(model.dialog == nil)                      // not known yet: the press reads the screen first
    await model.pressKey(KeyCombo(.two))
    #expect(mac.keys.withLock { $0 }.isEmpty)
    #expect(model.dialogShown == 1)
}

@MainActor @Test func enterWithTheInputBoxShowingIsPressed() async throws {
    let mac = FakeMac([claudeScreen("")])
    let model = try keyModel(mac)
    await model.pressKey(KeyCombo(.enter))
    #expect(mac.keys.withLock { $0 } == [["enter"]])
}

@MainActor @Test func enterRefusedWhenScreenUnreadable() async throws {
    let mac = FakeMac([claudeScreen("")])
    mac.screenError.withLock { $0 = ActionError.offline }
    let model = try keyModel(mac)
    await model.pressKey(KeyCombo(.enter))
    #expect(mac.keys.withLock { $0 }.isEmpty)
    #expect(model.error == "Couldn't check the Mac.")
}

@MainActor @Test func ctrlThenAKeyGoesOutAsOneCombo() async throws {
    let mac = FakeMac([claudeScreen("")])
    let model = try keyModel(mac)
    await model.tapKeyBarItem(.ctrl)
    #expect(model.modifiers.isArmed(.ctrl))
    await model.tapKeyBarItem(.key(.left))
    #expect(mac.keys.withLock { $0 } == [["ctrl+left"]])
    #expect(!model.modifiers.isArmed)
}

@MainActor @Test func typedCharacterWithCtrlArmedIsAKeyNotText() async throws {
    let mac = FakeMac([claudeScreen("")])
    let model = try keyModel(mac)
    await model.tapKeyBarItem(.ctrl)
    model.draft = "fixr"
    let combo = try #require(model.interceptTyped(from: "fix", to: "fixr"))
    #expect(model.draft == "fix")
    #expect(combo.hcName == "ctrl+r")
    await model.pressKey(combo, claimed: true)
    #expect(mac.keys.withLock { $0 } == [["ctrl+r"]])
    #expect(model.interceptTyped(from: "fix", to: "fixe") == nil)     // disarmed: typing is typing again
}

/// Blocked, a typed character stays typed and the modifier stays armed: the key couldn't go anyway.
@MainActor @Test func typedCharacterWhileBlockedStaysText() async throws {
    let mac = FakeMac([claudeScreen("")])
    let model = try keyModel(mac, state: "blocked")
    await model.tapKeyBarItem(.ctrl)
    model.draft = "fixr"
    #expect(model.interceptTyped(from: "fix", to: "fixr") == nil)
    #expect(model.draft == "fixr")
    #expect(model.modifiers.isArmed)
    #expect(mac.keys.withLock { $0 }.isEmpty)
}

@MainActor @Test func afterAKeyTheNextSendChecksTheMacInput() async throws {
    // Up recalled history into the Mac's input: a send must not merge into it.
    let mac = FakeMac([claudeScreen("old prompt")])
    let sent = Mutex<[String]>([])
    let model = try keyModel(mac, send: { _, text in sent.withLock { $0.append(text) } })
    await model.pressKey(KeyCombo(.up))
    #expect(mac.keys.withLock { $0 } == [["up"]])
    #expect(model.error == nil)                       // quiet: no warning line for a key
    model.draft = "hi"
    await model.send()
    #expect(sent.withLock { $0 }.isEmpty)
    #expect(model.error == "Mac input in use.")
    #expect(model.draft == "hi")
}

@MainActor @Test func escLeavesNoMacInputWarning() async throws {
    // Esc interrupts; it puts nothing in the Mac's input, so no orange line and no read before the next send.
    let mac = FakeMac([claudeScreen("")])
    let sent = Mutex<[String]>([])
    let model = try keyModel(mac, send: { _, text in sent.withLock { $0.append(text) } })
    await model.pressKey(KeyCombo(.esc))
    #expect(mac.keys.withLock { $0 } == [["esc"]])
    await model.refresh()
    #expect(model.error == nil)
    model.draft = "hi"
    await model.send()
    #expect(sent.withLock { $0 } == ["hi"])
}

@MainActor @Test func keyRefusedWhenTheShownStatusHasNoTime() async throws {
    // The store has no `status_ms` for the terminal: there is nothing to bind to, so nothing goes.
    let mac = FakeMac([claudeScreen("")])
    let (model, store) = try composerModelWithStore(mac: mac)
    store.applySnapshot(seq: 500, terminals: [try JSONValue(parsing: composerT1JSON)])
    mac.live.withLock { $0 = LiveStatus(state: "idle", statusMs: nil) }
    model.syncAgent()
    await model.pressKey(KeyCombo(.esc))
    #expect(mac.keys.withLock { $0 }.isEmpty)
    #expect(model.error == "Couldn't check the Mac.")
}

@MainActor @Test func typedCharacterDuringAPressStaysTyped() async throws {
    // ctrl armed while a press is in flight: the next character can't go out, so it stays text and ctrl stays armed.
    let mac = FakeMac([claudeScreen("")])
    let model = try keyModel(mac)
    let seen = Mutex<KeyCombo??>(nil)
    mac.onKeys.withLock {
        $0 = { _ in
            await MainActor.run {
                model.modifiers.toggle(.ctrl)
                model.draft = "fixr"
                seen.withLock { $0 = .some(model.interceptTyped(from: "fix", to: "fixr")) }
            }
        }
    }
    await model.pressKey(KeyCombo(.up))
    #expect(seen.withLock { $0 } == .some(nil))
    #expect(model.draft == "fixr")
    #expect(model.modifiers.isArmed(.ctrl))
    #expect(mac.keys.withLock { $0 } == [["up"]])
}

@MainActor @Test func everyCatalogItemHasALabelAndASpokenName() {
    for item in KeyBarLayout.catalog {
        #expect(!item.label.isEmpty, "\(item)")
        #expect(!item.spokenName.isEmpty, "\(item)")
    }
}

// MARK: Fix round 1

@MainActor @Test func ctrlMWithDialogOnScreenOpensSheet() async throws {
    // ctrl+m is CR: in a picker it picks the highlighted option, like Enter.
    let mac = FakeMac([dialogScreen()])
    let model = try keyModel(mac)
    await model.tapKeyBarItem(.ctrl)
    model.draft = "m"
    let combo = try #require(model.interceptTyped(from: "", to: "m"))
    await model.pressKey(combo, claimed: true)
    #expect(mac.keys.withLock { $0 }.isEmpty)
    #expect(model.dialogShown == 1)
}

@MainActor @Test func typingDuringAQueueActionKeepsTheCharacterAndTheLatch() async throws {
    let mac = FakeMac([
        queueKeyScreen(), queueKeyScreen(),
        claudeScreen(#"<hc from="t4r">after that</hc>"#), claudeScreen(#"<hc from="t4r">after that</hc>"#),
        claudeScreen(""),
    ])
    let model = try composerModel(mac: mac, working: true)
    model.draft = "after that"
    await model.send()
    let seen = Mutex<(KeyCombo?, Bool)?>(nil)
    mac.onKeys.withLock {
        $0 = { keys in
            guard keys == ["up"] else { return }
            await MainActor.run { model.modifiers.toggle(.ctrl) }
            let typed = await model.interceptTyped(from: "", to: "r")
            await model.tapKeyBarItem(.key(.left))                  // busy: ignored, ctrl stays armed
            let armed = await model.modifiers.isArmed(.ctrl)
            seen.withLock { $0 = (typed, armed) }
        }
    }
    await model.editQueued()
    let (typed, armed) = try #require(seen.withLock { $0 })
    #expect(typed == nil)
    #expect(armed)
    #expect(model.modifiers.isArmed(.ctrl))
    #expect(!mac.keys.withLock { $0 }.contains(["left"]) && !mac.keys.withLock { $0 }.contains(["ctrl+left"]))
}

@MainActor @Test func sendAndDialogKeysWaitForAKeyPress() async throws {
    // A send or dialog key started while a key is in flight must not go out blind behind it.
    let mac = FakeMac([claudeScreen("")])
    let sent = Mutex<[String]>([])
    let model = try keyModel(mac, send: { _, text in sent.withLock { $0.append(text) } })
    mac.onKeys.withLock {
        $0 = { keys in
            guard keys == ["up"] else { return }
            await MainActor.run { model.draft = "hi" }
            await model.send()
            await model.pressDialogKey(.enter)
            await model.editQueued()
            await model.sendQueuedNow()
        }
    }
    await model.pressKey(KeyCombo(.up))
    #expect(sent.withLock { $0 }.isEmpty)
    #expect(mac.keys.withLock { $0 } == [["up"]])
    #expect(model.draft == "hi")
}

private func queueKeyScreen() -> String {
    claudeScreen("Press up to edit queued messages", above: [#"❯ <hc from="t4r">q</hc>"#, "  ⎿  Queued · ctrl+enter to send now"])
}

@MainActor @Test func chatInterceptedComboIsNotDroppedByAQueuedTap() async throws {
    let mac = FakeMac([claudeScreen("")])
    let model = try keyModel(mac)
    await model.tapKeyBarItem(.ctrl)
    model.draft = "r"
    let combo = model.interceptTyped(from: "", to: "r")
    #expect(combo != nil && !model.canPressKey)           // the slot is claimed synchronously
    await model.tapKeyBarItem(.key(.left))                // a bar tap that runs first is refused
    if let combo { await model.pressKey(combo, claimed: true) }
    #expect(mac.keys.withLock { $0 } == [["ctrl+r"]])
    #expect(!model.isPressingKey)
}

/// hc presses after ~3 s of quiet: while Claude works, a permission prompt can open first, and Enter, a digit or an
/// arrow would answer it. Only esc, ^C, tab and ⇧tab go while working.
@MainActor @Test func promptAnsweringKeysRefusedWhileWorking() async throws {
    for combo in [KeyCombo(.enter), KeyCombo(.two), KeyCombo(.up), KeyCombo(.left, ctrl: true)] {
        let mac = FakeMac([claudeScreen("")])
        let model = try keyModel(mac, state: "working")
        await model.pressKey(combo)
        #expect(mac.keys.withLock { $0 }.isEmpty, "\(combo.hcName)")
        #expect(model.error == "Claude is working.")
    }
}

@MainActor @Test func interruptAndModeKeysGoWhileWorking() async throws {
    let mac = FakeMac([claudeScreen("")])
    let model = try keyModel(mac, state: "working")
    for key in [TerminalKey.esc, .ctrlC, .tab, .shiftTab] { await model.pressKey(KeyCombo(key)) }
    #expect(mac.keys.withLock { $0 } == [["esc"], ["ctrl+c"], ["tab"], ["shift+tab"]])
    #expect(model.error == nil)
}

@MainActor @Test func enterGoesWhenDone() async throws {
    let mac = FakeMac([claudeScreen("")])
    let model = try keyModel(mac, state: "done")
    await model.pressKey(KeyCombo(.enter))
    #expect(mac.keys.withLock { $0 } == [["enter"]])
}

/// The status moved to working between the shown read and the press: the fresh read refuses it.
@MainActor @Test func enterRefusedWhenTheMacStartedWorking() async throws {
    let mac = FakeMac([claudeScreen("")])
    let model = try keyModel(mac)
    mac.live.withLock { $0 = LiveStatus(state: "working", statusMs: 6) }
    await model.pressKey(KeyCombo(.enter))
    #expect(mac.keys.withLock { $0 }.isEmpty)
}

@MainActor @Test func aKeyThatLandedOnAPromptSaysSo() async throws {
    let mac = FakeMac([claudeScreen("")])
    mac.keysOutcome.withLock { $0 = KeysOutcome(state: "blocked", turn: 2) }
    let model = try keyModel(mac, state: "working")
    await model.pressKey(KeyCombo(.esc))
    #expect(mac.keys.withLock { $0 } == [["esc"]])
    #expect(model.error == "Claude needs your approval.")
}

@MainActor @Test func aDialogAlreadyOpenShowsWhenTheChatOpens() async throws {
    // `/model` left open on the Mac: no transcript record says so, so the chat reads the screen once on open.
    let mac = FakeMac([dialogScreen()])
    let model = try keyModel(mac)
    let run = Task { await model.run() }
    for _ in 0..<200 where model.dialog == nil { try await Task.sleep(for: .milliseconds(10)) }
    run.cancel()
    await run.value
    #expect(model.dialog != nil)
}
