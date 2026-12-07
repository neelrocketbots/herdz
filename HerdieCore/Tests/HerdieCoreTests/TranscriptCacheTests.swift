import Foundation
import Testing
@testable import HerdieCore

/// One assistant item per line, lines `11...`.
private func snapshot(_ id: String, path: String = "/p.jsonl", texts: [String]) -> TranscriptSnapshot {
    var t = Transcript()
    var lines: [String: Int] = [:]
    for (i, text) in texts.enumerated() {
        t.append([.assistantText(uuid: "\(id)-\(i)", text: text)])
        lines["\(id)-\(i)"] = 11 + i
    }
    return TranscriptSnapshot(sessionID: id, transcriptPath: path, transcript: t, itemLines: lines,
                              earliestLine: 11, nextLine: 11 + texts.count, fileLines: 10 + texts.count, sizer: PageSizer())
}

@Test func pageSizerTargetsAbout256KB() {
    var s = PageSizer()
    #expect(s.pageLines == PageSizer.fallbackLines)
    #expect(s.estimatedBytes(lines: 10) == nil)
    s.observe(bytes: 0, lines: 0)
    #expect(s.pageLines == PageSizer.fallbackLines)
    s.observe(bytes: 300_000, lines: 30)                  // 10,000 bytes per line
    #expect(s.pageLines == 26)                            // 262,144 / 10,000
    #expect(s.estimatedBytes(lines: 3) == 30_000)
    var small = PageSizer()
    small.observe(bytes: 3_000, lines: 30)
    #expect(small.pageLines == 200)
    var huge = PageSizer()
    huge.observe(bytes: 3_000_000, lines: 3)
    #expect(huge.pageLines == 5)
}

@Test func savedSnapshotLoadsBack() async {
    let cache = TranscriptCache(storage: MemoryCacheStorage())
    let snap = snapshot("s1", texts: ["one", "two"])
    await cache.save(snap)
    #expect(await cache.load(sessionID: "s1", transcriptPath: "/p.jsonl") == snap)
    #expect(await cache.load(sessionID: "s2", transcriptPath: "/p.jsonl") == nil)
}

@Test func entryForAnotherFileOrSessionIsDropped() async throws {
    let storage = MemoryCacheStorage()
    let cache = TranscriptCache(storage: storage)
    await cache.save(snapshot("s1", texts: ["one"]))
    #expect(await cache.load(sessionID: "s1", transcriptPath: "/other.jsonl") == nil)
    #expect(await cache.load(sessionID: "s1", transcriptPath: "/p.jsonl") == nil)
    // A file under s1's name that holds another session (or garbage) is dropped too.
    storage.write(try JSONEncoder().encode(snapshot("s9", texts: ["x"])), named: TranscriptCache.fileName(for: "s1"))
    #expect(await cache.load(sessionID: "s1", transcriptPath: "/p.jsonl") == nil)
    #expect(storage.data(named: TranscriptCache.fileName(for: "s1")) == nil)
}

@Test func leastRecentlyUsedSessionIsEvicted() async {
    let storage = MemoryCacheStorage()
    let cache = TranscriptCache(storage: storage, maxSessions: 2)
    await cache.save(snapshot("a", texts: ["1"]))
    await cache.save(snapshot("b", texts: ["2"]))
    _ = await cache.load(sessionID: "a", transcriptPath: "/p.jsonl")    // a is now the most recent
    await cache.save(snapshot("c", texts: ["3"]))
    #expect(storage.data(named: TranscriptCache.fileName(for: "b")) == nil)
    // A new cache over the same storage reads the order back.
    let reopened = TranscriptCache(storage: storage, maxSessions: 2)
    #expect(await reopened.load(sessionID: "a", transcriptPath: "/p.jsonl") != nil)
    #expect(await reopened.load(sessionID: "c", transcriptPath: "/p.jsonl") != nil)
    #expect(await reopened.load(sessionID: "b", transcriptPath: "/p.jsonl") == nil)
}

@Test func trimKeepsTheNewestLines() throws {
    let snap = snapshot("s1", texts: (0..<10).map { "\($0)" + String(repeating: "x", count: 1_000) })
    let trimmed = try #require(snap.trimmed(toBytes: 3_500))      // ~1,050 bytes per item: 3 fit
    #expect(trimmed.transcript.items.map(\.id) == ["s1-7", "s1-8", "s1-9"])
    #expect(trimmed.earliestLine == 18)
    #expect(trimmed.nextLine == 21)
    #expect(Set(trimmed.itemLines.keys) == ["s1-7", "s1-8", "s1-9"])
    #expect(snap.trimmed(toBytes: 1_000_000) == snap)
}

@Test func trimNeverSplitsALine() throws {
    var t = Transcript()
    t.append([.thinking(uuid: "a#0", text: String(repeating: "t", count: 2_000)), .assistantText(uuid: "a#1", text: "hi")])
    t.append([.assistantText(uuid: "b#0", text: "bye")])
    let snap = TranscriptSnapshot(sessionID: "s1", transcriptPath: "/p.jsonl", transcript: t, itemLines: ["a#0": 5, "a#1": 5, "b#0": 6],
                                  earliestLine: 5, nextLine: 7, fileLines: 6, sizer: PageSizer())
    let trimmed = try #require(snap.trimmed(toBytes: 500))
    #expect(trimmed.transcript.items.map(\.id) == ["a#0", "a#1", "b#0"])
    #expect(trimmed.earliestLine == 5)
}

@Test func trimmedToolCallGetsItsResultBackWhenPagedIn() throws {
    var t = Transcript()
    let input: JSONValue = .object(["command": .string(String(repeating: "c", count: 3_000))])
    t.append([.toolUse(id: "t1", name: "Bash", input: input)])
    t.append([.toolResult(toolUseID: "t1", text: String(repeating: "r", count: 300), isError: false)])
    t.append([.assistantText(uuid: "a3#0", text: "done")])
    let snap = TranscriptSnapshot(sessionID: "s1", transcriptPath: "/p.jsonl", transcript: t, itemLines: ["t1": 1, "a3#0": 3],
                                  earliestLine: 1, nextLine: 4, fileLines: 3, sizer: PageSizer())
    let trimmed = try #require(snap.trimmed(toBytes: 1_000))
    #expect(trimmed.transcript.items.map(\.id) == ["a3#0"])
    #expect(trimmed.earliestLine == 3)
    var paged = trimmed.transcript
    paged.prepend([.toolUse(id: "t1", name: "Bash", input: input)])     // what loadEarlier reads back
    guard case .tool(let call) = paged.items.first else { Issue.record("not a tool"); return }
    #expect(call.result?.text.count == 300)
}

@Test func snapshotWhoseNewestItemIsTooBigIsNotSaved() async {
    let storage = MemoryCacheStorage()
    let cache = TranscriptCache(storage: storage, maxBytes: 1_000)
    let snap = snapshot("s1", texts: [String(repeating: "x", count: 5_000)])
    #expect(snap.trimmed(toBytes: 1_000) == nil)
    await cache.save(snap)
    #expect(await cache.load(sessionID: "s1", transcriptPath: "/p.jsonl") == nil)
}

@Test func directoryStorageRoundTrips() throws {
    let dir = URL.temporaryDirectory.appending(path: "herdie-cache-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: dir) }
    let storage = DirectoryCacheStorage(directory: dir)
    #expect(storage.data(named: "a.json") == nil)
    storage.write(Data("hi".utf8), named: "a.json")
    #expect(storage.data(named: "a.json") == Data("hi".utf8))
    storage.remove(named: "a.json")
    #expect(storage.data(named: "a.json") == nil)
}

@Test func keptToolResultsCountTowardTheLimit() throws {
    // Five tool calls with small inputs and 3,000-byte results, then a short message.
    var t = Transcript()
    var lines: [String: Int] = [:]
    for n in 1...5 {
        t.append([.toolUse(id: "t\(n)", name: "Bash", input: .object([:]))])
        t.append([.toolResult(toolUseID: "t\(n)", text: String(repeating: "r", count: 3_000), isError: false)])
        lines["t\(n)"] = n
    }
    t.append([.assistantText(uuid: "z#0", text: "done")])
    lines["z#0"] = 6
    let snap = TranscriptSnapshot(sessionID: "s1", transcriptPath: "/p.jsonl", transcript: t, itemLines: lines,
                                  earliestLine: 1, nextLine: 7, fileLines: 6, sizer: PageSizer())
    // The calls (with results) are ~3,100 bytes each; only the message fits, but a dropped call's result
    // would be kept as an orphan: 3,000 bytes each, so nothing may be dropped that way beyond the limit.
    let limit = 6_500
    let trimmed = try #require(snap.trimmed(toBytes: limit))
    let size = try JSONEncoder().encode(trimmed.transcript).count
    #expect(size <= limit)
    #expect(trimmed.earliestLine > 1)
}

@Test func snapshotOfOnlyHugeKeptResultsIsNotSaved() {
    var t = Transcript()
    t.append([.toolUse(id: "t1", name: "Bash", input: .object([:]))])
    t.append([.toolResult(toolUseID: "t1", text: String(repeating: "r", count: 5_000), isError: false)])
    t.append([.assistantText(uuid: "z#0", text: "done")])
    let snap = TranscriptSnapshot(sessionID: "s1", transcriptPath: "/p.jsonl", transcript: t, itemLines: ["t1": 1, "z#0": 3],
                                  earliestLine: 1, nextLine: 4, fileLines: 3, sizer: PageSizer())
    // Keeping only "z" would keep t1's 5,000-byte result as an orphan: over the limit.
    #expect(snap.trimmed(toBytes: 1_000) == nil)
}

@Test func entryOfAnotherVersionIsDropped() async throws {
    let storage = MemoryCacheStorage()
    let cache = TranscriptCache(storage: storage)
    var snap = snapshot("s1", texts: ["one"])
    snap.version = TranscriptSnapshot.currentVersion + 1
    storage.write(try JSONEncoder().encode(snap), named: TranscriptCache.fileName(for: "s1"))
    #expect(await cache.load(sessionID: "s1", transcriptPath: "/p.jsonl") == nil)
}

@Test func clearDropsEverySnapshot() async {
    let storage = MemoryCacheStorage()
    let cache = TranscriptCache(storage: storage)
    await cache.save(snapshot("a", texts: ["1"]))
    await cache.save(snapshot("b", texts: ["2"]))
    await cache.clear()
    #expect(await cache.load(sessionID: "a", transcriptPath: "/p.jsonl") == nil)
    #expect(await cache.load(sessionID: "b", transcriptPath: "/p.jsonl") == nil)
    #expect(storage.blobs.withLock { $0.keys.filter { $0.hasPrefix("s-") }.isEmpty })
}
