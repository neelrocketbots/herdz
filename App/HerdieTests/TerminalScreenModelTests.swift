import Foundation
import Testing
@testable import Herdie
@testable import HerdieCore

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
    d.keys = { _, keys in log.add(keys.map(\.hcName).joined(separator: ",")) }
    let m = screenModel(d)
    await m.press(.ctrlC)
    await m.press(.down)
    await m.press(.shiftTab)
    await m.press(.left)
    await m.press(.right)
    #expect(log.all == ["ctrl+c", "down", "shift+tab", "left", "right"])
}

@MainActor @Test func keyBarOrderAndLabels() {
    #expect(TerminalKey.allCases == [.esc, .ctrlC, .tab, .shiftTab, .left, .up, .down, .right, .enter])
    for key in TerminalKey.allCases { #expect(!key.spokenName.isEmpty) }
    #expect(TerminalKey.shiftTab.spokenName == "Shift Tab")
}

@MainActor @Test func keyFailureShowsTerminalCopy() async {
    var d = TerminalDeps.noop
    d.keys = { _, _ in throw ActionError.finished }
    let m = screenModel(d)
    await m.press(.shiftTab)
    #expect(m.error == "This terminal has exited.")
}

@MainActor @Test func runPollsUntilCancelled() async throws {
    let log = Log()
    var d = TerminalDeps.noop
    d.screen = { _, _ in log.add("read"); return "" }
    let m = screenModel(d)
    let task = Task { await m.run(every: .milliseconds(20)) }
    try await Task.sleep(for: .milliseconds(200))
    task.cancel()
    await task.value
    let reads = log.all.count
    #expect(reads >= 3)
    try await Task.sleep(for: .milliseconds(100))
    #expect(log.all.count == reads)
}
