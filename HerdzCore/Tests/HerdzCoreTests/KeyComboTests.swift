import Foundation
import Testing
@testable import HerdzCore

@Test func comboAddsLatchModifiersInHcOrder() {
    #expect(KeyCombo(.left).hcName == "left")
    #expect(KeyCombo(.left, ctrl: true).hcName == "ctrl+left")
    #expect(KeyCombo(.left, ctrl: true, alt: true).hcName == "ctrl+alt+left")
    #expect(KeyCombo(.shiftTab, alt: true).hcName == "alt+shift+tab")
    // A key that already carries ctrl doesn't get it twice.
    #expect(KeyCombo(.ctrlC, ctrl: true).hcName == "ctrl+c")
    #expect(KeyCombo(.ctrlR, alt: true).hcName == "ctrl+alt+r")
}

@Test func typedCharactersAreLowercaseLettersAndDigitsOnly() {
    #expect(KeyCombo(typed: "r", ctrl: true, alt: false)?.hcName == "ctrl+r")
    #expect(KeyCombo(typed: "B", ctrl: false, alt: true)?.hcName == "alt+b")
    #expect(KeyCombo(typed: "7", ctrl: true, alt: false)?.hcName == "ctrl+7")
    #expect(KeyCombo(typed: "!", ctrl: true, alt: false) == nil)
    #expect(KeyCombo(typed: " ", ctrl: true, alt: false) == nil)
    #expect(KeyCombo(typed: "é", ctrl: true, alt: false) == nil)
}

@Test func enterDigitsAndTheirControlFormsSelect() {
    #expect(KeyCombo(.enter).selects)
    #expect(KeyCombo(.one).selects && KeyCombo(.three).selects)
    // A modified Enter or digit can still pick the highlighted option, so it counts too.
    #expect(KeyCombo(.enter, ctrl: true).selects)
    #expect(KeyCombo(.enter, alt: true).selects)
    #expect(KeyCombo(.two, ctrl: true, alt: true).selects)
    #expect(KeyCombo(typed: "2", ctrl: false, alt: false)?.selects == true)
    #expect(KeyCombo(typed: "2", ctrl: true, alt: false)?.selects == true)
    // ctrl+m is CR and ctrl+j is LF: Enter in a terminal.
    #expect(KeyCombo(typed: "m", ctrl: true, alt: false)?.selects == true)
    #expect(KeyCombo(typed: "j", ctrl: true, alt: false)?.selects == true)
    #expect(KeyCombo(typed: "m", ctrl: true, alt: true)?.selects == true)
    #expect(KeyCombo(typed: "m", ctrl: false, alt: true)?.selects == false)
    #expect(KeyCombo(typed: "r", ctrl: true, alt: false)?.selects == false)
    #expect(!KeyCombo(.down).selects)
    #expect(!KeyCombo(.down, ctrl: true).selects)
    #expect(!KeyCombo(.ctrlC).selects)
    #expect(TerminalKey.allCases.filter { KeyCombo($0).selects } == [.enter, .one, .two, .three])
}

@Test func latchArmsAppliesOnceAndDisarms() {
    var latch = ModifierLatch()
    #expect(!latch.isArmed)
    latch.toggle(.ctrl)
    #expect(latch.isArmed(.ctrl) && !latch.isArmed(.alt))
    latch.toggle(.alt)
    #expect(latch.combo(for: .left).hcName == "ctrl+alt+left")
    #expect(!latch.isArmed)
    latch.toggle(.ctrl); latch.toggle(.ctrl)
    #expect(!latch.isArmed)
    latch.toggle(.key(.esc))              // keys don't arm
    #expect(!latch.isArmed)
}

@Test func tapTogglesModifiersAndSendsKeysWithWhatIsArmed() {
    var latch = ModifierLatch()
    #expect(latch.tap(.ctrl) == nil)
    #expect(latch.isArmed(.ctrl))
    #expect(latch.tap(.ctrl) == nil)
    #expect(!latch.isArmed)
    #expect(latch.tap(.key(.esc))?.hcName == "esc")      // nothing armed: the plain key
    _ = latch.tap(.ctrl); _ = latch.tap(.alt)
    #expect(latch.tap(.key(.left))?.hcName == "ctrl+alt+left")
    #expect(!latch.isArmed)                               // the key let go
}

@Test func latchTakesOneTypedCharacterOutOfTheDraft() {
    var latch = ModifierLatch()
    #expect(latch.intercept(old: "fix", new: "fixr") == nil)          // not armed: typing stays
    latch.toggle(.ctrl)
    let hit = latch.intercept(old: "fix", new: "fixr")
    #expect(hit?.combo.hcName == "ctrl+r")
    #expect(hit?.draft == "fix")
    #expect(!latch.isArmed)
}

@Test func latchIgnoresPastesAndMidTextEditsButDisarmsOnAnOddCharacter() {
    var latch = ModifierLatch()
    latch.toggle(.ctrl)
    #expect(latch.intercept(old: "a", new: "abc") == nil)     // a paste
    #expect(latch.isArmed)
    #expect(latch.intercept(old: "ab", new: "axb") == nil)    // typed in the middle
    #expect(latch.isArmed)
    #expect(latch.intercept(old: "a", new: "a!") == nil)      // no hc name: typed, and the latch lets go
    #expect(!latch.isArmed)
}

@Test func keyBarItemsRoundTripAndDecodeSafely() {
    #expect(KeyBarItem(rawValue: "ctrl") == .ctrl)
    #expect(KeyBarItem(rawValue: "alt") == .alt)
    #expect(KeyBarItem(rawValue: "shiftTab") == .key(.shiftTab))
    #expect(KeyBarItem(rawValue: "nope") == nil)
    #expect(KeyBarLayout.decode(KeyBarLayout.encode(KeyBarLayout.standard)) == KeyBarLayout.standard)
    #expect(KeyBarLayout.decode(nil) == KeyBarLayout.standard)
    #expect(KeyBarLayout.decode([]) == KeyBarLayout.standard)
    #expect(KeyBarLayout.decode(["esc", "nope", "esc", "alt"]) == [.key(.esc), .alt])   // unknown and repeats dropped
}

@Test func standardBarAndCatalog() {
    #expect(KeyBarLayout.standard == [.key(.esc), .ctrl, .alt, .key(.tab), .key(.shiftTab), .key(.left), .key(.up),
                                      .key(.down), .key(.right), .key(.enter), .key(.ctrlC)])
    #expect(KeyBarLayout.catalog.count == TerminalKey.allCases.count + 2)
    #expect(Set(KeyBarLayout.catalog).count == KeyBarLayout.catalog.count)
    let available = KeyBarLayout.available(in: KeyBarLayout.standard)
    #expect(available.contains(.key(.home)) && !available.contains(.key(.esc)) && !available.contains(.ctrl))
    // The Terminal screen's original nine stay the head of the key list.
    #expect(Array(TerminalKey.allCases.prefix(TerminalKey.classic.count)) == TerminalKey.classic)
}

@Test func removingNeverEmptiesTheBar() {
    #expect(KeyBarLayout.removing(IndexSet([0]), from: [.key(.esc), .ctrl]) == [.ctrl])
    #expect(KeyBarLayout.removing(IndexSet([0]), from: [.key(.esc)]) == [.key(.esc)])
    #expect(KeyBarLayout.removing(IndexSet([0, 1]), from: [.key(.esc), .ctrl]) == [.key(.esc), .ctrl])
}

@Test func storedStatusIsWhatThePhoneShows() throws {
    let t = try JSONValue(parsing: #"{"address":"t1","state":"live","turn":1,"status_ms":7,"status":{"state":"idle"}}"#).decode(Terminal.self)
    #expect(LiveStatus(stored: t) == LiveStatus(state: "idle", statusMs: 7))
    #expect(!LiveStatus(stored: nil).isKnown)
}

@Test func enterDigitsAndArrowsCanAnswerAPrompt() {
    for key in [TerminalKey.enter, .one, .two, .three, .up, .down, .left, .right] {
        #expect(KeyCombo(key).answersPrompt, "\(key)")
        #expect(KeyCombo(key, ctrl: true).answersPrompt, "ctrl+\(key)")
    }
    #expect(KeyCombo(typed: "2", ctrl: false, alt: true)?.answersPrompt == true)
    #expect(KeyCombo(typed: "m", ctrl: true, alt: false)?.answersPrompt == true)     // ctrl+m is CR
    // Interrupts and mode keys stay usable while Claude works.
    for key in [TerminalKey.esc, .ctrlC, .tab, .shiftTab, .ctrlR, .backspace] {
        #expect(!KeyCombo(key).answersPrompt, "\(key)")
    }
}

@Test func promptAnsweringKeysGoOnlyWhileIdleOrDone() {
    let idle = LiveStatus(state: "idle", statusMs: 5)
    let done = LiveStatus(state: "done", statusMs: 5)
    let working = LiveStatus(state: "working", statusMs: 5)
    #expect(idle.isSettled && done.isSettled && !working.isSettled)
    #expect(!LiveStatus(state: "blocked", statusMs: 5).isSettled && !LiveStatus(state: nil, statusMs: 5).isSettled)
    #expect(idle.allows(KeyCombo(.enter), since: idle))
    #expect(done.allows(KeyCombo(.two), since: done))
    #expect(!working.allows(KeyCombo(.enter), since: working))
    #expect(!working.allows(KeyCombo(.up), since: working))
    #expect(!working.allows(KeyCombo(.one), since: working))
    // esc, ^C, tab and ⇧tab still go while working: interrupting is the point.
    for key in [TerminalKey.esc, .ctrlC, .tab, .shiftTab] { #expect(working.allows(KeyCombo(key), since: working)) }
    // Still bound to the read: a changed status refuses any key.
    #expect(!idle.allows(KeyCombo(.esc), since: LiveStatus(state: "idle", statusMs: 4)))
}

@Test func rawTerminalKeysFollowWhatTheScreenShows() {
    let blocked = LiveStatus(state: "blocked", statusMs: 9)
    let enter = KeyCombo(.enter)
    // Not an agent: no prompt to answer.
    #expect(LiveStatus(state: nil, statusMs: nil).allowsOnScreen(enter, seen: nil))
    #expect(LiveStatus(state: "idle", statusMs: 3).allowsOnScreen(enter, seen: nil))
    // Working: a prompt may open before hc presses.
    #expect(!LiveStatus(state: "working", statusMs: 3).allowsOnScreen(enter, seen: nil))
    #expect(LiveStatus(state: "working", statusMs: 3).allowsOnScreen(KeyCombo(.esc), seen: nil))
    // Blocked: only once a screen read after this prompt appeared is on display.
    #expect(blocked.allowsOnScreen(enter, seen: blocked))
    #expect(!blocked.allowsOnScreen(enter, seen: LiveStatus(state: "working", statusMs: 3)))
    #expect(!blocked.allowsOnScreen(enter, seen: LiveStatus(state: "blocked", statusMs: 8)))
    #expect(!blocked.allowsOnScreen(enter, seen: nil))
    #expect(blocked.allowsOnScreen(KeyCombo(.esc), seen: nil))
}

@Test func rawTerminalLinesNeverGoToAPromptOrAWorkingAgent() {
    // Not an agent (a shell): a typed line always goes.
    #expect(LiveStatus(state: nil, statusMs: nil).allowsLineOnScreen)
    #expect(LiveStatus(state: "idle", statusMs: 3).allowsLineOnScreen)
    #expect(LiveStatus(state: "done", statusMs: 3).allowsLineOnScreen)
    // Working: a prompt may open before hc presses Enter.
    #expect(!LiveStatus(state: "working", statusMs: 3).allowsLineOnScreen)
    // Blocked: even on a prompt the screen shows, its first character could pick an option and Enter approves.
    #expect(!LiveStatus(state: "blocked", statusMs: 9).allowsLineOnScreen)
    #expect(!LiveStatus(state: "blocked", statusMs: nil).allowsLineOnScreen)
}

@Test func onlyKeysThatCanPutTextInTheInputFlagIt() {
    // Interrupts, cursor moves, mode switches, clears and view toggles leave no text behind.
    for key: TerminalKey in [.esc, .ctrlC, .left, .right, .shiftTab, .home, .end, .ctrlL, .ctrlO, .ctrlT, .ctrlU, .backspace, .enter] {
        #expect(!KeyCombo(key).mayLeaveInputText, "\(key)")
    }
    #expect(!KeyCombo(.left, alt: true).mayLeaveInputText)
    // History, the suggestion, search, digits and letters can.
    for key: TerminalKey in [.up, .down, .tab, .ctrlR, .one] {
        #expect(KeyCombo(key).mayLeaveInputText, "\(key)")
    }
    #expect(KeyCombo(typed: "y", ctrl: true, alt: false)!.mayLeaveInputText)
    #expect(KeyCombo(.esc, ctrl: true).mayLeaveInputText)       // not a known combination: assume it can
}
