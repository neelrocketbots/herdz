import Foundation
import Testing
@testable import HerdieCore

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
