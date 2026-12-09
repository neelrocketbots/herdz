import Testing
@testable import HerdieCore

@Test func shellSendMatchesItsBashInputRecord() {
    // Claude Code records `!pwd` as `<bash-input>pwd</bash-input>`, shown as `! pwd`.
    let record = HarnessTags.classify("<bash-input>pwd</bash-input>")
    guard case .command(let text) = record.first else { Issue.record("not a command"); return }
    #expect(SendMatch.exact(sent: "!pwd", record: text))
    #expect(SendMatch.exact(sent: "! pwd", record: text))
    #expect(SendMatch.exact(sent: "!  pwd ", record: text))
    #expect(!SendMatch.exact(sent: "!ls", record: text))
    #expect(!SendMatch.exact(sent: "pwd", record: text))
}

@Test func plainAndSlashSendsMatchExactly() {
    #expect(SendMatch.exact(sent: "hello", record: "hello"))
    #expect(!SendMatch.exact(sent: "hello", record: "hello there"))
    #expect(SendMatch.exact(sent: "/model opus", record: "/model opus"))
    #expect(SendMatch.exact(sent: "/model  opus", record: "/model opus"))
}

@Test func longSendMatchesItsCutRecord() {
    // The parser cuts records at `previewLimit`: the send must still match what it became.
    let long = String(repeating: "word ", count: 2_000).trimmingCharacters(in: .whitespaces)
    #expect(SendMatch.exact(sent: long, record: TranscriptParser.preview(long)))
    #expect(!SendMatch.exact(sent: long + " more", record: TranscriptParser.preview(long)))
}

@Test func imageSendsMatchWithoutPathsOrPlaceholders() {
    let p = "/Users/n/.hc/put/a.png"
    #expect(SendMatch.exact(sent: "look\n\n" + p, paths: [p], record: "look [Image #1]"))
}

@Test func retryLooseCheckSeesShellAndCutRecords() {
    // The Retry check: a delivered `!` command must never be sent (and so run) again.
    #expect(PendingTimeout.looselyDelivered("!pwd", in: ["! pwd"]))
    #expect(PendingTimeout.looselyDelivered("!git  status", in: ["! git status"]))
    #expect(!PendingTimeout.looselyDelivered("!pwd", in: ["! ls"]))
    let long = String(repeating: "word ", count: 2_000)
    #expect(PendingTimeout.looselyDelivered(long, in: [TranscriptParser.preview(long.replacingOccurrences(of: "word ", with: "word  "))]))
}
