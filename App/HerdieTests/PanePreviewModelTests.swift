import Foundation
import Testing
@testable import Herdie
@testable import HerdieCore

private final class Reads: @unchecked Sendable {
    private let lock = NSLock()
    private var log: [String] = []
    private var failing = false
    func add(_ s: String) { lock.withLock { log.append(s) } }
    var all: [String] { lock.withLock { log } }
    var shouldFail: Bool {
        get { lock.withLock { failing } }
        set { lock.withLock { failing = newValue } }
    }
}

@MainActor @Test func previewKeepsTheLastEightLines() async {
    let text = (1...12).map { "line \($0)" }.joined(separator: "\n\n")
    let m = PanePreviewModel(terminalID: "t2") { _, _ in text }
    await m.refresh()
    #expect(m.lines == (5...12).map { "line \($0)" })
}

@MainActor @Test func previewReadsTheScreenOnly() async {
    let reads = Reads()
    let m = PanePreviewModel(terminalID: "t2") { t, history in reads.add("\(t):\(history)"); return "" }
    await m.refresh()
    #expect(reads.all == ["t2:0"])
}

@MainActor @Test func failedReadKeepsTheLastPreview() async {
    let reads = Reads()
    let m = PanePreviewModel(terminalID: "t2") { _, _ in
        if reads.shouldFail { throw ActionError.unavailable }
        return "ready"
    }
    await m.refresh()
    reads.shouldFail = true
    await m.refresh()
    #expect(m.lines == ["ready"])
}

@MainActor @Test func previewPollsWhileRunning() async throws {
    let reads = Reads()
    let m = PanePreviewModel(terminalID: "t2") { _, _ in reads.add("r"); return "" }
    let task = Task { await m.run(every: .milliseconds(20)) }
    try await Task.sleep(for: .milliseconds(150))
    task.cancel()
    await task.value
    #expect(reads.all.count >= 3)
}
