import Foundation
import Testing
@testable import Herdz
@testable import HerdzCore

private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ s: String) { lock.withLock { items.append(s) } }
    var all: [String] { lock.withLock { items } }
}

@MainActor private func screenModel(_ deps: TerminalDeps) -> TerminalScreenModel {
    TerminalScreenModel(terminalID: "t2", store: HerdrStore(), deps: deps)
}

@MainActor @Test func refreshShowsCleanLines() async {
    var d = TerminalDeps.noop
    d.screen = { _, _ in "\u{1B}[32m$ ls\u{1B}[0m\nREADME.md   \n\n\n" }
    let m = screenModel(d)
    await m.refresh()
    #expect(m.lines == ["$ ls", "README.md"])
    #expect(m.error == nil)
}

@MainActor @Test func refreshAsksForScrollback() async {
    let log = Log()
    var d = TerminalDeps.noop
    d.screen = { t, history in log.add("\(t):\(history)"); return "" }
    await screenModel(d).refresh()
    #expect(log.all == ["t2:200"])
}

@MainActor @Test func readFailureShowsTerminalCopy() async {
    var d = TerminalDeps.noop
    d.screen = { _, _ in throw ActionError.notFound }
    let m = screenModel(d)
    await m.refresh()
    #expect(m.error == "This terminal is gone.")
}

@MainActor @Test func sendTypesTheCommandAndClearsTheField() async {
    let log = Log()
    var d = TerminalDeps.noop
    d.send = { t, text in log.add("\(t):\(text)") }
    let m = screenModel(d)
    m.draft = "git status"
    await m.send()
    #expect(log.all == ["t2:git status"])
    #expect(m.draft.isEmpty)
}

@MainActor @Test func sendFailureKeepsTheCommand() async {
    var d = TerminalDeps.noop
    d.send = { _, _ in throw ActionError.finished }
    let m = screenModel(d)
    m.draft = "npm test"
    await m.send()
    #expect(m.draft == "npm test")
    #expect(m.error == "This terminal has exited.")
}

@MainActor @Test func blankCommandIsNotSent() async {
    let log = Log()
    var d = TerminalDeps.noop
    d.send = { _, text in log.add(text) }
    let m = screenModel(d)
    m.draft = "   \n"
    await m.send()
    #expect(log.all.isEmpty)
    #expect(!m.canSend)
}

@MainActor @Test func keyBarSendsHcKeyNames() async {
    let log = Log()
    var d = TerminalDeps.noop
    d.keys = { _, keys in log.add(keys.joined(separator: ",")); return KeysOutcome() }
    let m = screenModel(d)
    await m.press(.ctrlC)
    await m.press(.down)
    await m.press(.shiftTab)
    await m.press(.left)
    await m.press(.right)
    #expect(log.all == ["ctrl+c", "down", "shift+tab", "left", "right"])
}

@MainActor @Test func keyBarOrderSymbolsAndSpokenNames() {
    #expect(TerminalKey.classic == [.esc, .ctrlC, .tab, .shiftTab, .left, .up, .down, .right, .enter])
    #expect(TerminalKey.classic.map(\.symbol) == [nil, nil, "arrow.right.to.line", nil, "arrow.left", "arrow.up", "arrow.down", "arrow.right", "return"])
    #expect(TerminalKey.classic.map(\.spokenName) == [
        "Escape", "Control C", "Tab", "Shift Tab", "Left arrow", "Up arrow", "Down arrow", "Right arrow", "Return",
    ])
    #expect(TerminalKey.classic.filter { $0.symbol == nil }.map(\.label) == ["esc", "^C", "⇧tab"])
}

@MainActor @Test func keyFailureShowsTerminalCopy() async {
    var d = TerminalDeps.noop
    d.keys = { _, _ in throw ActionError.finished }
    let m = screenModel(d)
    await m.press(.shiftTab)
    #expect(m.error == "This terminal has exited.")
}

/// Polls `condition` until true or two seconds pass.
@MainActor private func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<200 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

@MainActor @Test func runPollsUntilCancelled() async {
    let log = Log()
    var d = TerminalDeps.noop
    d.screen = { _, _ in log.add("read"); return "" }
    let m = screenModel(d)
    let task = Task { await m.run(every: .milliseconds(5)) }
    #expect(await eventually { log.all.count >= 3 })
    task.cancel()
    await task.value
    let reads = log.all.count
    try? await Task.sleep(for: .milliseconds(60))
    #expect(log.all.count == reads)
}

@MainActor @Test func canSendIsFalseWhileSending() async {
    let gate = AsyncStream<Void>.makeStream()
    var d = TerminalDeps.noop
    d.send = { _, _ in for await _ in gate.stream { break } }
    let m = screenModel(d)
    m.draft = "sleep 5"
    let task = Task { await m.send() }
    #expect(await eventually { m.isSending })
    m.draft = "next"
    #expect(!m.canSend)
    gate.continuation.yield()
    await task.value
    #expect(!m.isSending)
    #expect(m.canSend)
}

@MainActor @Test func sendLeavesEnterToHc() async {
    let log = Log()
    var d = TerminalDeps.noop
    d.send = { _, text in log.add("send:\(text)") }
    d.keys = { _, keys in log.add("keys:\(keys.count)"); return KeysOutcome() }
    let m = screenModel(d)
    m.draft = "ls\n"
    await m.send()
    // terminal.send pastes the text and presses Enter itself: no separate key press, no stray newline.
    #expect(log.all == ["send:ls"])
}

@MainActor @Test func failedSendDoesNotOverwriteNewTyping() async {
    let gate = AsyncStream<Void>.makeStream()
    var d = TerminalDeps.noop
    d.send = { _, _ in
        for await _ in gate.stream { break }
        throw ActionError.finished
    }
    let m = screenModel(d)
    m.draft = "old"
    let task = Task { await m.send() }
    #expect(await eventually { m.isSending })
    m.draft = "new"
    gate.continuation.yield()
    await task.value
    #expect(m.draft == "new")
}

@MainActor @Test func errorsClearAfterTheirLifetime() async {
    var d = TerminalDeps.noop
    d.keys = { _, _ in throw ActionError.finished }
    let m = TerminalScreenModel(terminalID: "t2", store: HerdrStore(), deps: d, errorLifetime: .milliseconds(40))
    await m.press(.esc)
    #expect(m.error == "This terminal has exited.")
    #expect(await eventually { m.error == nil })
}

@MainActor @Test func aLaterReadDoesNotClearAFreshError() async {
    var d = TerminalDeps.noop
    d.keys = { _, _ in throw ActionError.finished }
    let m = TerminalScreenModel(terminalID: "t2", store: HerdrStore(), deps: d, errorLifetime: .seconds(30))
    await m.press(.esc)
    await m.refresh()
    #expect(m.error == "This terminal has exited.")
}

@MainActor @Test func staleRefreshIsDropped() async {
    // The first read is slow and returns old text; the second is quick. The newer result must win.
    let calls = Log()
    var d = TerminalDeps.noop
    d.screen = { _, _ in
        calls.add("c")
        if calls.all.count == 1 { try await Task.sleep(for: .milliseconds(150)); return "old" }
        return "new"
    }
    let m = screenModel(d)
    let first = Task { await m.refresh() }
    #expect(await eventually { calls.all.count == 1 })
    await m.refresh()
    await first.value
    #expect(m.lines == ["new"])
}

@MainActor @Test func cancelledRefreshReportsNoError() async {
    var d = TerminalDeps.noop
    d.screen = { _, _ in try await Task.sleep(for: .seconds(5)); throw ActionError.notFound }
    let m = screenModel(d)
    let task = Task { await m.refresh() }
    try? await Task.sleep(for: .milliseconds(30))
    task.cancel()
    await task.value
    #expect(m.error == nil)
}

@MainActor @Test func missingFolderSurfacesItsOwnWords() {
    #expect(TerminalScreenModel.message(NewSpaceError.noFolder("/x/app"), fallback: "f") == "There's no folder at /x/app on your Mac.")
}

@MainActor @Test func runBacksOffWhileReadsFail() async {
    let log = Log()
    var d = TerminalDeps.noop
    d.screen = { _, _ in log.add("read"); throw ActionError.unavailable }
    let m = screenModel(d)
    let task = Task { await m.run(every: .milliseconds(30)) }
    try? await Task.sleep(for: .milliseconds(200))
    task.cancel()
    await task.value
    // Reads at about 0, 30, 90, 210 ms; a fixed 30 ms interval would read seven times.
    #expect(log.all.count <= 5)
}

@MainActor @Test func repeatedFailureIsAnnouncedOnce() async {
    var d = TerminalDeps.noop
    d.screen = { _, _ in throw ActionError.notFound }
    let m = TerminalScreenModel(terminalID: "t2", store: HerdrStore(), deps: d, errorLifetime: .milliseconds(30))
    await m.refresh()
    #expect(m.error == "This terminal is gone.")
    #expect(await eventually { m.error == nil })
    await m.refresh()
    #expect(m.error == nil)
}

@MainActor @Test func exitedTerminalIsReadOnceNotPolled() async throws {
    let store = HerdrStore()
    store.applySnapshot(seq: 1, terminals: [try JSONValue(parsing: #"{"address":"t2","state":"exited","turn":1}"#)])
    let log = Log()
    var d = TerminalDeps.noop
    d.screen = { _, _ in log.add("read"); return "" }
    let m = TerminalScreenModel(terminalID: "t2", store: store, deps: d)
    await m.run(every: .milliseconds(5))   // returns by itself
    #expect(log.all.count == 1)
}

@MainActor @Test func terminalModifiersCombineWithTheNextKey() async {
    let log = Log()
    var d = TerminalDeps.noop
    d.keys = { _, keys in log.add(keys.joined(separator: ",")); return KeysOutcome() }
    let m = screenModel(d)
    await m.tap(.alt)
    await m.tap(.key(.left))
    await m.tap(.key(.left))
    #expect(log.all == ["alt+left", "left"])
}

@MainActor @Test func terminalTypedCharacterWithCtrlIsAKey() async {
    let log = Log()
    var d = TerminalDeps.noop
    d.keys = { _, keys in log.add(keys.joined(separator: ",")); return KeysOutcome() }
    let m = screenModel(d)
    await m.tap(.ctrl)
    m.draft = "r"
    let combo = m.interceptTyped(from: "", to: "r")
    #expect(m.draft == "")
    if let combo { await m.press(combo, claimed: true) }
    #expect(log.all == ["ctrl+r"])
}

@MainActor private func armedAndBusy(_ m: TerminalScreenModel) async {
    await m.tap(.ctrl)
    #expect(!m.canPress)
    await m.tap(.key(.left))                              // refused: the latch stays armed
    #expect(m.modifiers.ctrl)
    await m.tap(.alt)                                     // modifiers still toggle
    #expect(m.modifiers.alt)
    m.draft = "r"
    #expect(m.interceptTyped(from: "", to: "r") == nil)
    #expect(m.draft == "r" && m.modifiers.ctrl && m.modifiers.alt)
}

@MainActor @Test func busyKeyPressKeepsLatchAndTypedCharacter() async {
    let gate = AsyncStream<Void>.makeStream()
    let log = Log()
    var d = TerminalDeps.noop
    d.keys = { _, keys in log.add(keys.joined(separator: ",")); for await _ in gate.stream { break }; return KeysOutcome() }
    let m = screenModel(d)
    let first = Task { await m.press(.esc) }
    while log.all.isEmpty { await Task.yield() }
    await armedAndBusy(m)
    #expect(log.all == ["esc"])
    gate.continuation.yield()
    await first.value
}

@MainActor @Test func sendingKeepsLatchAndTypedCharacter() async {
    let gate = AsyncStream<Void>.makeStream()
    let started = Log()
    var d = TerminalDeps.noop
    d.send = { _, _ in started.add("s"); for await _ in gate.stream { break } }
    let m = screenModel(d)
    m.draft = "ls"
    let sending = Task { await m.send() }
    while started.all.isEmpty { await Task.yield() }
    #expect(m.isSending)
    m.draft = ""
    await armedAndBusy(m)
    gate.continuation.yield()
    await sending.value
}

@MainActor @Test func interceptedComboIsNotDroppedByAQueuedTap() async {
    let log = Log()
    var d = TerminalDeps.noop
    d.keys = { _, keys in log.add(keys.joined(separator: ",")); return KeysOutcome() }
    let m = screenModel(d)
    await m.tap(.ctrl)
    m.draft = "r"
    let combo = m.interceptTyped(from: "", to: "r")
    #expect(combo != nil && !m.canPress)                  // the slot is claimed synchronously
    await m.tap(.key(.enter))                             // a bar tap that runs first is refused
    if let combo { await m.press(combo, claimed: true) }
    #expect(log.all == ["ctrl+r"])
    #expect(m.canPress)
}

/// t2 as a Claude terminal showing `state` since `ms`.
@MainActor private func claudeTerminal(_ store: HerdrStore, _ state: String, ms: UInt64, seq: UInt64 = 10) {
    let json = #"{"address":"t2","state":"live","turn":1,"status_ms":\#(ms),"status":{"state":"\#(state)","app":"claude-code"},"foreground":{"pid":42,"argv":["claude"]}}"#
    store.applySnapshot(seq: seq, terminals: [try! JSONValue(parsing: json)])
}

@MainActor private func claudeScreenModel(_ store: HerdrStore, live: LiveStatus, log: Log, outcome: KeysOutcome = KeysOutcome()) -> TerminalScreenModel {
    var d = TerminalDeps.noop
    d.keys = { _, keys in log.add(keys.joined(separator: ",")); return outcome }
    d.status = { _ in live }
    return TerminalScreenModel(terminalID: "t2", store: store, deps: d)
}

@MainActor @Test func terminalRefusesPromptAnsweringKeysWhileClaudeWorks() async {
    let store = HerdrStore(), log = Log()
    claudeTerminal(store, "working", ms: 3)
    let m = claudeScreenModel(store, live: LiveStatus(state: "working", statusMs: 3), log: log)
    await m.refresh()
    await m.press(.enter)
    await m.press(.one)
    await m.press(.down)
    #expect(log.all.isEmpty)
    #expect(m.error == "Claude is working.")
    await m.press(.esc)
    await m.press(.ctrlC)
    #expect(log.all == ["esc", "ctrl+c"])
}

@MainActor @Test func terminalAnswersAPromptItShows() async {
    let store = HerdrStore(), log = Log()
    claudeTerminal(store, "blocked", ms: 9)
    let m = claudeScreenModel(store, live: LiveStatus(state: "blocked", statusMs: 9), log: log,
                              outcome: KeysOutcome(state: "blocked", turn: 1))
    await m.refresh()                                     // read while the store showed this prompt
    await m.press(.two)
    #expect(log.all == ["2"])
    #expect(m.error == nil)                               // pressed into the prompt on purpose: no warning
}

@MainActor @Test func terminalRefusesAPromptTheScreenDoesNotShowYet() async {
    let store = HerdrStore(), log = Log()
    claudeTerminal(store, "idle", ms: 3)
    let m = claudeScreenModel(store, live: LiveStatus(state: "blocked", statusMs: 9), log: log)
    await m.refresh()                                     // the screen on display is from before the prompt
    await m.press(.enter)
    #expect(log.all.isEmpty)
    #expect(m.error == "A prompt just opened.")
}

@MainActor @Test func terminalKeyThatLandedOnAPromptSaysSo() async {
    let store = HerdrStore(), log = Log()
    claudeTerminal(store, "idle", ms: 3)
    let m = claudeScreenModel(store, live: LiveStatus(state: "idle", statusMs: 3), log: log,
                              outcome: KeysOutcome(state: "blocked", turn: 2))
    await m.refresh()
    await m.press(.tab)
    #expect(log.all == ["tab"])
    #expect(m.error == "Claude needs your approval.")
}

@MainActor @Test func terminalStatusFailureRefusesOnlyPromptKeys() async {
    let log = Log()
    var d = TerminalDeps.noop
    d.keys = { _, keys in log.add(keys.joined(separator: ",")); return KeysOutcome() }
    d.status = { _ in throw ActionError.offline }
    let m = screenModel(d)
    await m.press(.enter)
    await m.press(.esc)
    #expect(log.all == ["esc"])
    #expect(m.error != nil)
}

@MainActor private func claudeSendModel(_ store: HerdrStore, live: @escaping @Sendable () throws -> LiveStatus, log: Log) -> TerminalScreenModel {
    var d = TerminalDeps.noop
    d.send = { _, text in log.add("send:\(text)") }
    d.status = { _ in try live() }
    return TerminalScreenModel(terminalID: "t2", store: store, deps: d)
}

@MainActor @Test func terminalRefusesALineIntoAPrompt() async {
    let store = HerdrStore(), log = Log()
    claudeTerminal(store, "blocked", ms: 9)
    let m = claudeSendModel(store, live: { LiveStatus(state: "blocked", statusMs: 9) }, log: log)
    await m.refresh()                                     // even with the prompt on display: "2 …" would pick an option
    m.draft = "2 more tests"
    await m.send()
    #expect(log.all.isEmpty)
    #expect(m.draft == "2 more tests")
    #expect(m.error == "Not sent. Answer the prompt first.")
}

@MainActor @Test func terminalRefusesALineWhileClaudeWorks() async {
    let store = HerdrStore(), log = Log()
    claudeTerminal(store, "idle", ms: 3)                  // the store lags: the fresh read decides
    let m = claudeSendModel(store, live: { LiveStatus(state: "working", statusMs: 4) }, log: log)
    m.draft = "yes"
    await m.send()
    #expect(log.all.isEmpty)
    #expect(m.draft == "yes")
    #expect(m.error == "Claude is working.")
}

@MainActor @Test func terminalSendsALineWhileClaudeIsIdle() async {
    let store = HerdrStore(), log = Log()
    claudeTerminal(store, "idle", ms: 3)
    let m = claudeSendModel(store, live: { LiveStatus(state: "idle", statusMs: 3) }, log: log)
    m.draft = "/compact"
    await m.send()
    #expect(log.all == ["send:/compact"])
    #expect(m.draft.isEmpty)
    #expect(m.error == nil)
}

@MainActor @Test func shellLinesGoWithoutAnAgentStatus() async {
    let log = Log()
    let m = claudeSendModel(HerdrStore(), live: { LiveStatus(state: nil, statusMs: nil) }, log: log)
    m.draft = "make test"
    await m.send()
    #expect(log.all == ["send:make test"])
}

@MainActor @Test func lineIsNotSentWhenTheStatusCantBeRead() async {
    let log = Log()
    let m = claudeSendModel(HerdrStore(), live: { throw ActionError.offline }, log: log)
    m.draft = "ls"
    await m.send()
    #expect(log.all.isEmpty)
    #expect(m.draft == "ls")
    #expect(m.error == ActionError.offline.terminalMessage)
}

@MainActor @Test func reviewShowsOnlyForABlockedClaudeTerminal() {
    let store = HerdrStore()
    let m = TerminalScreenModel(terminalID: "t2", store: store, deps: .noop)
    #expect(!m.needsApproval)                             // unknown terminal
    claudeTerminal(store, "working", ms: 3)
    #expect(!m.needsApproval)
    claudeTerminal(store, "blocked", ms: 9, seq: 11)
    #expect(m.needsApproval)
}

@MainActor @Test func anUnchangedScreenIsReadLessOftenUntilAKeyIsPressed() async throws {
    let reads = Log()
    var d = TerminalDeps.noop
    d.screen = { _, _ in reads.add("r"); return "$ " }
    let m = screenModel(d)
    let task = Task { await m.run(every: .milliseconds(20), saving: { false }) }
    try await Task.sleep(for: .milliseconds(600))
    // About 30 ticks; an unchanged screen is read on every 4th once settled.
    let settled = reads.all.count
    #expect(settled < 15)
    // A key press reads at once, and the pace starts over.
    await m.press(.esc)
    let afterPress = reads.all.count
    #expect(afterPress >= settled + 1)
    // Then the next tick, and 2 ticks after that: two more reads within about 4 ticks.
    try await Task.sleep(for: .milliseconds(100))
    #expect(reads.all.count >= afterPress + 2)
    task.cancel()
    await task.value
}
