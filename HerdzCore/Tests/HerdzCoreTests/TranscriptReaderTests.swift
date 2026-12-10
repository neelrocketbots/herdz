import Foundation
import Testing
import Synchronization
@testable import HerdzCore

/// In-memory files; `text` may end without "\n" to model a half-written line.
final class MemorySource: TranscriptSource, Sendable {
    let files = Mutex<[String: String]>([:])
    let reads = Mutex<[(path: String, offset: Int, limit: Int?)]>([])
    /// Test knobs: per-read delay (after the snapshot, so reads are "in flight") and a response size cap.
    let delay = Mutex<Duration>(.zero)
    let maxBytes = Mutex<Int?>(nil)

    func set(_ path: String, _ text: String) { files.withLock { $0[path] = text } }

    func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        reads.withLock { $0.append((path, offset, limit)) }
        guard let text = files.withLock({ $0[path] }) else {
            throw HCError.rpc(code: -32000, message: "no file", kind: "not_found", hint: nil)
        }
        let pause = delay.withLock { $0 }
        if pause > .zero { try await Task.sleep(for: pause) }
        // Lines end at "\n" or "\r\n" (Swift: "\r\n" is one Character). An empty file has no lines.
        var lines = text.isEmpty ? [] : text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }).map { String($0) + "\n" }
        if text.last == "\n" || text.last == "\r\n" { lines.removeLast() } else if let last = lines.popLast() { lines.append(String(last.dropLast())) }
        // Like hc: an offset past the end (or below 1) is invalid_params. Offset 1 on an empty file is fine.
        if offset < 1 || offset > max(lines.count, 1) {
            throw HCError.rpc(code: -32602, message: "offset \(offset): the file has \(lines.count) lines", kind: "invalid_params", hint: nil)
        }
        let first = max(offset, 1)
        let end = limit.map { min(lines.count, first - 1 + $0) } ?? lines.count
        var slice = ""
        var included = 0
        if first <= end {
            for l in lines[(first - 1)..<end] {
                if let cap = maxBytes.withLock({ $0 }), slice.utf8.count + l.utf8.count > cap {
                    if included == 0 { slice = String(l.prefix(cap)); included = 1 }   // oversized first line: cut
                    break
                }
                slice += l; included += 1
            }
        }
        return FileReadResult(first: first, last: first - 1 + included, lines: lines.count, text: slice)
    }
}

private func line(_ uuid: String, _ text: String) -> String {
    #"{"type":"assistant","uuid":""# + uuid + #"","message":{"content":[{"type":"text","text":""# + text + #""}]}}"#
}
private func ref(_ id: String) -> SessionRef {
    SessionRef(configDir: "/c", sessionID: id, cwd: "/r", transcriptPath: "/c/projects/-r/\(id).jsonl", updatedAt: nil)
}
private func texts(_ t: Transcript) -> [String] {
    t.items.compactMap { if case .assistant(_, let s) = $0 { s } else { nil } }
}

@Test func firstOpenReadsLastWindowThenOnlyNewLines() async throws {
    let src = MemorySource()
    let all = (1...450).map { line("a\($0)", "m\($0)") }
    src.set("/c/projects/-r/s1.jsonl", all.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    let first = try await reader.refresh(session: ref("s1"))
    #expect(texts(first) == (421...450).map { "m\($0)" })
    #expect(await reader.needsBackfill)
    var t1 = first
    while await reader.needsBackfill { t1 = try await reader.loadEarlier() }
    // 30 lines, then pages of 200 short lines until at least 400 are loaded.
    #expect(texts(t1) == (21...450).map { "m\($0)" })
    #expect(await reader.hasEarlier)

    src.set("/c/projects/-r/s1.jsonl", (all + [line("a451", "m451")]).joined(separator: "\n") + "\n")
    let t2 = try await reader.refresh(session: ref("s1"))
    #expect(texts(t2).last == "m451")
    #expect(src.reads.withLock { $0.last?.offset } == 450)   // one line early: the anchor
}

@Test func halfWrittenLastLineIsReadAgainNextTime() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    let partial = line("a2", "two")
    src.set(path, line("a1", "one") + "\n" + String(partial.prefix(20)))
    let reader = TranscriptReader(source: src)
    #expect(texts(try await reader.refresh(session: ref("s1"))) == ["one"])
    src.set(path, line("a1", "one") + "\n" + partial + "\n")
    #expect(texts(try await reader.refresh(session: ref("s1"))) == ["one", "two"])
}

@Test func loadEarlierPrependsPreviousWindow() async throws {
    let src = MemorySource()
    src.set("/c/projects/-r/s1.jsonl", (1...450).map { line("a\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    var t = try await reader.refresh(session: ref("s1"))
    while await reader.hasEarlier { t = try await reader.loadEarlier() }
    #expect(texts(t).first == "m1")
    #expect(texts(t).count == 450)
    #expect(await reader.hasEarlier == false)
}

@Test func newSessionAddsDividerAndReadsNewFileFromItsWindow() async throws {
    let src = MemorySource()
    src.set("/c/projects/-r/s1.jsonl", (1...10).map { line("a\($0)", "old\($0)") }.joined(separator: "\n") + "\n")
    src.set("/c/projects/-r/s2.jsonl", line("b1", "new1") + "\n")
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: ref("s1"))
    let t = try await reader.refresh(session: ref("s2"))
    #expect(t.items.contains(.newSession(id: "s2")))
    #expect(texts(t).last == "new1")
    #expect(src.reads.withLock { $0.last?.path } == "/c/projects/-r/s2.jsonl")
    #expect(await reader.hasEarlier == false)
}

@Test func missingFileIsEmptyNotAnError() async throws {
    let reader = TranscriptReader(source: MemorySource())
    #expect(try await reader.refresh(session: ref("nope")).items.isEmpty)
}

@Test func shrunkFileRereadsWindow() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, (1...5).map { line("a\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: ref("s1"))
    src.set(path, line("z1", "rewritten") + "\n")
    let t = try await reader.refresh(session: ref("s1"))
    #expect(texts(t).last == "rewritten")
}

@Test func concurrentRefreshesDoNotSkipLines() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, (1...5).map { line("a\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    src.delay.withLock { $0 = .milliseconds(30) }
    let reader = TranscriptReader(source: src)
    async let a = reader.refresh(session: ref("s1"))
    async let b = reader.refresh(session: ref("s1"))
    _ = try await (a, b)
    src.delay.withLock { $0 = .zero }
    src.set(path, (1...8).map { line("a\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    let t = try await reader.refresh(session: ref("s1"))
    #expect(texts(t) == (1...8).map { "m\($0)" })
}

@Test func sessionSwitchDuringReadDoesNotLeakOldLines() async throws {
    let src = MemorySource()
    src.set("/c/projects/-r/s1.jsonl", (1...3).map { line("a\($0)", "old\($0)") }.joined(separator: "\n") + "\n")
    src.set("/c/projects/-r/s2.jsonl", (1...2).map { line("b\($0)", "new\($0)") }.joined(separator: "\n") + "\n")
    src.delay.withLock { $0 = .milliseconds(30) }
    let reader = TranscriptReader(source: src)
    async let first = reader.refresh(session: ref("s1"))
    try await Task.sleep(for: .milliseconds(10))
    async let second = reader.refresh(session: ref("s2"))
    _ = try await (first, second)
    src.delay.withLock { $0 = .zero }
    src.set("/c/projects/-r/s2.jsonl", (1...3).map { line("b\($0)", "new\($0)") }.joined(separator: "\n") + "\n")
    let t = try await reader.refresh(session: ref("s2"))
    #expect(texts(t) == ["old1", "old2", "old3", "new1", "new2", "new3"])
    #expect(t.items.firstIndex(of: .newSession(id: "s2")) == 3)
}

@Test func loadEarlierUnderTruncationLeavesNoGap() async throws {
    let src = MemorySource()
    src.set("/c/projects/-r/s1.jsonl", (1...450).map { line("a\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    src.maxBytes.withLock { $0 = 3_000 }
    let reader = TranscriptReader(source: src)
    var t = try await reader.refresh(session: ref("s1"))
    for _ in 0..<100 where texts(t).last != "m450" { t = try await reader.refresh(session: ref("s1")) }
    for _ in 0..<100 where await reader.hasEarlier { t = try await reader.loadEarlier() }
    #expect(texts(t) == (1...450).map { "m\($0)" })
}

@Test func oversizedLineIsSkippedButShortPartialLineIsNot() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.maxBytes.withLock { $0 = 300 }
    let huge = line("h", String(repeating: "x", count: 1_000))
    src.set(path, line("a1", "one") + "\n" + huge + "\n" + line("a3", "three") + "\n")
    let reader = TranscriptReader(source: src)
    var t = try await reader.refresh(session: ref("s1"))
    for _ in 0..<5 { t = try await reader.refresh(session: ref("s1")) }
    #expect(texts(t) == ["one", "three"])

    // Short last line still being written: no later line exists, so it is re-read, not skipped.
    let src2 = MemorySource()
    src2.maxBytes.withLock { $0 = 300 }
    let partial = line("p2", "two")
    src2.set(path, line("p1", "one") + "\n" + String(partial.prefix(20)))
    let r2 = TranscriptReader(source: src2)
    #expect(texts(try await r2.refresh(session: ref("s1"))) == ["one"])
    src2.set(path, line("p1", "one") + "\n" + partial + "\n")
    #expect(texts(try await r2.refresh(session: ref("s1"))) == ["one", "two"])
}

@Test func secondRefreshWithNothingNewIsANoOp() async throws {
    let src = MemorySource()
    src.set("/c/projects/-r/s1.jsonl", (1...3).map { line("a\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    let t1 = try await reader.refresh(session: ref("s1"))
    let t2 = try await reader.refresh(session: ref("s1"))
    let t3 = try await reader.refresh(session: ref("s1"))
    #expect(texts(t1) == ["m1", "m2", "m3"])
    #expect(texts(t2) == texts(t1))
    #expect(texts(t3) == texts(t1))
}

@Test func refreshAfterCaughtUpPicksUpOnlyNewLines() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    let base = (1...3).map { line("a\($0)", "m\($0)") }
    src.set(path, base.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: ref("s1"))
    _ = try await reader.refresh(session: ref("s1"))   // caught up, no-op
    src.set(path, (base + [line("a4", "m4"), line("a5", "m5")]).joined(separator: "\n") + "\n")
    let t = try await reader.refresh(session: ref("s1"))
    #expect(texts(t) == ["m1", "m2", "m3", "m4", "m5"])
}

@Test func shrinkBelowCaughtUpPointResetsToLastWindow() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, (1...5).map { line("a\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: ref("s1"))
    src.set(path, (1...2).map { line("z\($0)", "n\($0)") }.joined(separator: "\n") + "\n")
    let t = try await reader.refresh(session: ref("s1"))
    #expect(texts(t).suffix(2) == ["n1", "n2"])
    src.set(path, (1...2).map { line("z\($0)", "n\($0)") }.joined(separator: "\n") + "\n" + line("z3", "n3") + "\n")
    #expect(texts(try await reader.refresh(session: ref("s1"))).last == "n3")
}

@Test func emptyFileIsFineThenPicksUpLines() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, "")
    let reader = TranscriptReader(source: src)
    #expect(texts(try await reader.refresh(session: ref("s1"))).isEmpty)
    #expect(texts(try await reader.refresh(session: ref("s1"))).isEmpty)
    src.set(path, line("a1", "one") + "\n")
    #expect(texts(try await reader.refresh(session: ref("s1"))) == ["one"])
    #expect(texts(try await reader.refresh(session: ref("s1"))) == ["one"])
}

@Test func memorySourceRejectsOffsetsPastTheEndLikeHC() async throws {
    let src = MemorySource()
    src.set("/f", "a\nb\n")
    _ = try await src.read(path: "/f", offset: 2, limit: nil)
    for offset in [0, 3] {
        await #expect(throws: HCError.self) { _ = try await src.read(path: "/f", offset: offset, limit: nil) }
    }
    src.set("/e", "")
    _ = try await src.read(path: "/e", offset: 1, limit: nil)
    await #expect(throws: HCError.self) { _ = try await src.read(path: "/e", offset: 2, limit: nil) }
}

@Test func loadEarlierAfterSessionSwitchGoesAfterTheDivider() async throws {
    let src = MemorySource()
    src.set("/c/projects/-r/s1.jsonl", (1...3).map { line("a\($0)", "A\($0)") }.joined(separator: "\n") + "\n")
    src.set("/c/projects/-r/s2.jsonl", (1...450).map { line("b\($0)", "B\($0)") }.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: ref("s1"))
    var t = try await reader.refresh(session: ref("s2"))
    while await reader.hasEarlier { t = try await reader.loadEarlier() }
    let shown = t.items.compactMap { item -> String? in
        switch item {
        case .assistant(_, let s): s
        case .newSession(let id): "--\(id)--"
        default: nil
        }
    }
    #expect(shown == ["A1", "A2", "A3", "--s2--"] + (1...450).map { "B\($0)" })
}

/// Assistant lines that are all the same size: fixed-width uuids `a1001`, `a1002`, …
private func sized(_ range: ClosedRange<Int>, bytes: Int) -> [String] {
    range.map { line("a\($0 + 1000)", String(repeating: "x", count: bytes)) }
}

@Test func pagesAreSizedFromObservedBytesPerLine() async throws {
    let src = MemorySource()
    let lines = sized(1...100, bytes: 10_000)
    src.set("/c/projects/-r/s1.jsonl", lines.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: ref("s1"))
    #expect(src.reads.withLock { $0.last?.offset } == 71)          // last 30 lines first
    let expected = PageSizer.targetBytes / (lines[0].utf8.count + 1)   // 25 lines of ~10 KB
    #expect(await reader.pageLines == expected)
    _ = try await reader.loadEarlier()
    #expect(src.reads.withLock { $0.last?.offset } == 71 - expected)
    #expect(src.reads.withLock { $0.last?.limit } == expected)
}

@Test func pageSizeStaysWithin5And200Lines() async throws {
    let small = MemorySource()
    small.set("/c/projects/-r/s1.jsonl", (1...450).map { line("a\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    let r1 = TranscriptReader(source: small)
    _ = try await r1.refresh(session: ref("s1"))
    _ = try await r1.loadEarlier()
    #expect(small.reads.withLock { $0.last?.limit } == 200)

    let huge = MemorySource()
    huge.set("/c/projects/-r/s1.jsonl", sized(1...40, bytes: 100_000).joined(separator: "\n") + "\n")
    let r2 = TranscriptReader(source: huge)
    _ = try await r2.refresh(session: ref("s1"))
    _ = try await r2.loadEarlier()
    #expect(huge.reads.withLock { $0.last?.limit } == 5)
}

@Test func backfillUnderTruncationLeavesNoGap() async throws {
    let src = MemorySource()
    src.set("/c/projects/-r/s1.jsonl", sized(1...120, bytes: 1_000).joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: ref("s1"))
    src.maxBytes.withLock { $0 = 5_000 }    // pages of ~200 lines asked for, ~4 lines returned
    var t = Transcript()
    for _ in 0..<200 where await reader.hasEarlier { t = try await reader.loadEarlier() }
    #expect(t.items.map(\.id) == (1...120).map { "a\($0 + 1000)#0" })
}

@Test func restoredSnapshotShowsAtOnceThenReadsOnlyNewLines() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    let all = (1...450).map { line("a\($0)", "m\($0)") }
    src.set(path, all.joined(separator: "\n") + "\n")
    let first = TranscriptReader(source: src)
    _ = try await first.refresh(session: ref("s1"))
    while await first.needsBackfill { _ = try await first.loadEarlier() }
    let snap = try #require(await first.snapshot())
    #expect(snap.earliestLine == 21)
    #expect(snap.nextLine == 451)
    #expect(snap.fileLines == 450)

    src.set(path, (all + [line("a451", "m451")]).joined(separator: "\n") + "\n")
    src.reads.withLock { $0.removeAll() }
    let reader = TranscriptReader(source: src)
    let shown = try #require(await reader.restore(snap, session: ref("s1")))
    #expect(texts(shown).count == 430)
    #expect(src.reads.withLock { $0.isEmpty })
    let t = try await reader.refresh(session: ref("s1"))
    #expect(texts(t) == (21...451).map { "m\($0)" })
    #expect(src.reads.withLock { $0.map(\.offset) } == [1, 450])   // line count, then the anchor and the new line
    var full = t
    while await reader.hasEarlier { full = try await reader.loadEarlier() }
    #expect(texts(full) == (1...451).map { "m\($0)" })
}

@Test func restoredSnapshotIsDroppedWhenTheFileShrank() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, (1...50).map { line("a\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    let first = TranscriptReader(source: src)
    _ = try await first.refresh(session: ref("s1"))
    let snap = try #require(await first.snapshot())
    src.set(path, (1...3).map { line("z\($0)", "n\($0)") }.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    _ = await reader.restore(snap, session: ref("s1"))
    #expect(texts(try await reader.refresh(session: ref("s1"))) == ["n1", "n2", "n3"])
    #expect(await reader.snapshot()?.nextLine == 4)
}

@Test func restoredSnapshotFarBehindOpensAfresh() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    let all = sized(1...200, bytes: 10_000)
    src.set(path, all.prefix(20).joined(separator: "\n") + "\n")
    let first = TranscriptReader(source: src)
    _ = try await first.refresh(session: ref("s1"))
    let snap = try #require(await first.snapshot())
    src.set(path, all.joined(separator: "\n") + "\n")     // 180 new lines of ~10 KB: over `catchUpBytes`
    let reader = TranscriptReader(source: src)
    _ = await reader.restore(snap, session: ref("s1"))
    let t = try await reader.refresh(session: ref("s1"))
    #expect(t.items.map(\.id) == (171...200).map { "a\($0 + 1000)#0" })
    #expect(await reader.needsBackfill)
}

@Test func restoreOnlyAppliesToAFreshReaderAndTheSameSession() async throws {
    let src = MemorySource()
    src.set("/c/projects/-r/s1.jsonl", (1...3).map { line("a\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    src.set("/c/projects/-r/s2.jsonl", line("b1", "other") + "\n")
    let first = TranscriptReader(source: src)
    _ = try await first.refresh(session: ref("s1"))
    let snap = try #require(await first.snapshot())
    #expect(await TranscriptReader(source: src).restore(snap, session: ref("s2")) == nil)
    let opened = TranscriptReader(source: src)
    _ = try await opened.refresh(session: ref("s2"))
    #expect(await opened.restore(snap, session: ref("s1")) == nil)
    #expect(texts(await opened.transcript) == ["other"])
}

@Test func snapshotHoldsOnlyTheCurrentSession() async throws {
    let src = MemorySource()
    src.set("/c/projects/-r/s1.jsonl", (1...3).map { line("a\($0)", "old\($0)") }.joined(separator: "\n") + "\n")
    src.set("/c/projects/-r/s2.jsonl", (1...2).map { line("b\($0)", "new\($0)") }.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    #expect(await reader.snapshot() == nil)
    _ = try await reader.refresh(session: ref("s1"))
    _ = try await reader.refresh(session: ref("s2"))
    let snap = try #require(await reader.snapshot())
    #expect(snap.sessionID == "s2")
    #expect(snap.transcript.items.map(\.id) == ["b1#0", "b2#0"])
    #expect(snap.itemLines["b1#0"] == 1)
    #expect(snap.itemLines["b2#0"] == 2)
}

@Test func nothingNeedsBackfillWhileASnapshotAwaitsItsFirstRefresh() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, (1...100).map { line("a\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    let first = TranscriptReader(source: src)
    _ = try await first.refresh(session: ref("s1"))
    let snap = try #require(await first.snapshot())
    let reader = TranscriptReader(source: src)
    _ = await reader.restore(snap, session: ref("s1"))
    #expect(await reader.hasEarlier)
    #expect(!(await reader.needsBackfill))
    _ = try await reader.refresh(session: ref("s1"))
    #expect(await reader.needsBackfill)
}

@Test func loadEarlierPageReportsOnlyItemsItInserted() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, (1...100).map { line("a\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: ref("s1"))
    src.set(path, (1...101).map { line("a\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    _ = try await reader.refresh(session: ref("s1"))     // a tail item arrives
    let page = try await reader.loadEarlierPage()
    #expect(page.inserted == Set((1...70).map { "a\($0)#0" }))
    #expect(!page.inserted.contains("a101#0"))
}

@Test func caughtUpPollCostsOneRead() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    let all = (1...10).map { line("a\($0)", "m\($0)") }
    src.set(path, all.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: ref("s1"))
    src.reads.withLock { $0.removeAll() }
    _ = try await reader.refresh(session: ref("s1"))                     // nothing new
    #expect(src.reads.withLock { $0.map(\.offset) } == [10])
    src.set(path, (all + [line("a11", "m11")]).joined(separator: "\n") + "\n")
    src.reads.withLock { $0.removeAll() }
    let t = try await reader.refresh(session: ref("s1"))                 // one new line
    #expect(texts(t) == (1...11).map { "m\($0)" })
    #expect(src.reads.withLock { $0.map(\.offset) } == [10])
}

@Test func bigLastLineIsNotReadAgainEachPoll() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, line("a1", "m1") + "\n" + line("a2", String(repeating: "x", count: 100_000)) + "\n")
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: ref("s1"))
    src.reads.withLock { $0.removeAll() }
    _ = try await reader.refresh(session: ref("s1"))
    // No anchor on a 100 KB line: the old way (rejected offset, then a line-count probe).
    #expect(src.reads.withLock { $0.map(\.offset) } == [3, 1])
}

@Test func anchoredPollStillSkipsAnOversizedNewLine() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    let small = (1...3).map { line("a\($0)", "m\($0)") }
    src.set(path, small.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: ref("s1"))
    src.set(path, (small + [line("a4", String(repeating: "x", count: 10_000)), line("a5", "m5")]).joined(separator: "\n") + "\n")
    src.maxBytes.withLock { $0 = 5_000 }
    src.reads.withLock { $0.removeAll() }
    _ = try await reader.refresh(session: ref("s1"))
    #expect(src.reads.withLock { $0.map(\.offset) } == [3, 4])           // anchor came back alone: read on
    let t = try await reader.refresh(session: ref("s1"))
    #expect(texts(t) == ["m1", "m2", "m3", "m5"])                        // the oversized line is skipped
}

@Test func halfWrittenLineAfterTheAnchorIsReadAgain() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    let partial = line("a2", "two")
    src.set(path, line("a1", "one") + "\n" + String(partial.prefix(20)))
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: ref("s1"))
    src.reads.withLock { $0.removeAll() }
    _ = try await reader.refresh(session: ref("s1"))
    #expect(src.reads.withLock { $0.map(\.offset) } == [1])             // anchor on line 1; line 2 is half written
    src.set(path, line("a1", "one") + "\n" + partial + "\n")
    src.reads.withLock { $0.removeAll() }
    let t = try await reader.refresh(session: ref("s1"))
    #expect(texts(t) == ["one", "two"])
    #expect(src.reads.withLock { $0.map(\.offset) } == [1])
}

@Test func lastCompleteLineBytesCountsTheNewline() {
    #expect(TranscriptReader.lastCompleteLineBytes(in: "ab\ncde\n") == 4)
    #expect(TranscriptReader.lastCompleteLineBytes(in: "ab\ncde\npart") == 4)
    #expect(TranscriptReader.lastCompleteLineBytes(in: "abc\n") == 4)
    #expect(TranscriptReader.lastCompleteLineBytes(in: "abc") == nil)
}

private final class ScriptedSource: TranscriptSource, Sendable {
    let results: Mutex<[FileReadResult]>
    init(_ list: [FileReadResult]) { results = Mutex(list) }
    let offsets = Mutex<[Int]>([])
    func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        offsets.withLock { $0.append(offset) }
        return results.withLock { $0.removeFirst() }
    }
}

@Test func droppingFirstLineUnit() {
    func r(_ first: Int, _ last: Int, _ lines: Int, _ text: String) -> FileReadResult {
        FileReadResult(first: first, last: last, lines: lines, text: text)
    }
    let ok = TranscriptReader.droppingFirstLine(r(3, 4, 4, "A\nB\n"))
    #expect(ok?.first == 4 && ok?.text == "B\n" && ok?.last == 4)
    let cut = TranscriptReader.droppingFirstLine(r(3, 4, 5, "A\npart"))
    #expect(cut?.first == 4 && cut?.text == "part")
    #expect(TranscriptReader.droppingFirstLine(r(3, 3, 5, "A\n")) == nil)        // only the anchor, more exist
    #expect(TranscriptReader.droppingFirstLine(r(3, 3, 3, "A\n"))?.text == "")   // caught up
    #expect(TranscriptReader.droppingFirstLine(r(3, 3, 3, "A")) == nil)           // anchor incomplete
    #expect(TranscriptReader.droppingFirstLine(r(3, 2, 2, "")) == nil)
}

@Test func anchorPlusCutPrefixOfNextLineSkipsTheOversizedLine() async throws {
    let a = line("a1", "one") + "\n"
    let next = line("a2", "x")
    let src = ScriptedSource([
        FileReadResult(first: 1, last: 0, lines: 1, text: ""),                          // line-count probe
        FileReadResult(first: 1, last: 1, lines: 1, text: a),                          // open
        FileReadResult(first: 1, last: 2, lines: 3, text: a + String(next.prefix(10))), // anchor + cut prefix
    ])
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: ref("s1"))
    _ = try await reader.refresh(session: ref("s1"))
    #expect(src.offsets.withLock { $0 } == [1, 1, 1])   // probe, open, anchored poll
    #expect(await reader.snapshot()?.nextLine == 3)
}

@Test func anchorWithChangedSizeMeansRewrite() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, (1...10).map { line("a\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: ref("s1"))
    src.set(path, (1...10).map { line("b\($0)", "nn\($0)") }.joined(separator: "\n") + "\n")   // same count, new content
    let t = try await reader.refresh(session: ref("s1"))
    #expect(texts(t).suffix(10) == (1...10).map { "nn\($0)" })
    #expect(await reader.snapshot() == nil)      // restart marks the reader not cacheable
}

@Test func anchorWithoutNewlineMeansRewrite() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, (1...10).map { line("a\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: src)
    _ = try await reader.refresh(session: ref("s1"))
    src.set(path, (1...10).map { line("b\($0)", "nn\($0)") }.joined(separator: "\n"))          // last line has no "\n"
    let t = try await reader.refresh(session: ref("s1"))
    #expect(texts(t).suffix(9) == (1...9).map { "nn\($0)" })
}

@Test func restoredIdleChatPollsWithOneRead() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, (1...10).map { line("a\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    let first = TranscriptReader(source: src)
    _ = try await first.refresh(session: ref("s1"))
    let snap = try #require(await first.snapshot())
    #expect(snap.lastLineBytes != nil)
    let old = try JSONDecoder().decode(TranscriptSnapshot.self, from: {
        var d = try JSONSerialization.jsonObject(with: JSONEncoder().encode(snap)) as! [String: Any]
        d.removeValue(forKey: "lastLineBytes")
        return try JSONSerialization.data(withJSONObject: d)
    }())
    #expect(old.lastLineBytes == nil)             // older cache files still decode
    src.reads.withLock { $0.removeAll() }
    let reader = TranscriptReader(source: src)
    _ = await reader.restore(snap, session: ref("s1"))
    for _ in 0..<3 { _ = try await reader.refresh(session: ref("s1")) }
    #expect(src.reads.withLock { $0.map(\.offset) } == [1, 10, 10])   // snapshot check (count), then one read per poll
}

@Test func readerTracksTheLatestUsage() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, try Fixture.text("status-usage.jsonl"))
    let reader = TranscriptReader(source: src)
    let session = SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil)
    try await reader.refresh(session: session)
    #expect(await reader.usage == ModelUsage(model: "claude-opus-5-5", contextTokens: 152_000))
    // A new file (/clear) starts with no usage until its first assistant record.
    let next = SessionRef(configDir: "/c", sessionID: "s2", cwd: "/r", transcriptPath: "/c/projects/-r/s2.jsonl", updatedAt: nil)
    src.set(next.transcriptPath, #"{"type":"user","uuid":"n1","message":{"content":"hi"}}"# + "\n")
    try await reader.refresh(session: next)
    #expect(await reader.usage == nil)
}

@Test func snapshotRoundTripKeepsUsage() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, try Fixture.text("status-usage.jsonl"))
    let session = SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil)
    let first = TranscriptReader(source: src)
    try await first.refresh(session: session)
    let snap = try #require(await first.snapshot())
    let reader = TranscriptReader(source: src)
    _ = await reader.restore(snap, session: session)
    #expect(await reader.usage == ModelUsage(model: "claude-opus-5-5", contextTokens: 152_000))
}

@Test func rewriteRestartClearsOldUsage() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    src.set(path, try Fixture.text("status-usage.jsonl"))
    let session = SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil)
    let reader = TranscriptReader(source: src)
    try await reader.refresh(session: session)
    #expect(await reader.usage != nil)
    src.set(path, #"{"type":"user","uuid":"n1","message":{"content":"hi"}}"# + "\n")
    try await reader.refresh(session: session)
    #expect(await reader.usage == nil)
}

@Test func usageFoundOnAnEarlierPageWhenTheTailHasNone() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1.jsonl"
    let users = (1...40).map { #"{"type":"user","uuid":"u\#($0)","message":{"content":"m\#($0)"}}"# }.joined(separator: "\n")
    src.set(path, try Fixture.text("status-usage.jsonl") + users + "\n")
    let reader = TranscriptReader(source: src)
    try await reader.refresh(session: SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil))
    #expect(await reader.usage == nil)       // the first window is only user lines
    while await reader.hasEarlier { try await reader.loadEarlier() }
    #expect(await reader.usage?.contextTokens == 152_000)
}

@Test func subagentReaderKeepsSidechainRecords() async throws {
    let src = MemorySource()
    let path = "/c/projects/-r/s1/subagents/agent-a1.jsonl"
    src.set(path, try Fixture.text("subagent-agent.jsonl"))
    let main = TranscriptReader(source: src)
    let sub = TranscriptReader(source: src, includeSidechain: true)
    let ref = SessionRef(configDir: "/c", sessionID: "s1", cwd: "/r", transcriptPath: path, updatedAt: nil)
    #expect(try await main.refresh(session: ref).items.isEmpty)
    let t = try await sub.refresh(session: ref)
    #expect(t.items.first == .user(id: "sa-u1", text: "Run the tests and report.", imageCount: 0))
    #expect(t.openToolCalls.map(\.id) == ["toolu_sub_2"])
}

/// Records which reads asked to be compressed.
private final class LargeTrackingSource: TranscriptSource, Sendable {
    let inner = MemorySource()
    let large = Mutex<[Int]>([])
    func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        try await inner.read(path: path, offset: offset, limit: limit)
    }
    func readLarge(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        large.withLock { $0.append(offset) }
        return try await inner.read(path: path, offset: offset, limit: limit)
    }
}

@Test func firstOpenAndEarlierPagesReadCompressedPollsDont() async throws {
    let source = LargeTrackingSource()
    let session = ref("s")
    source.inner.set(session.transcriptPath, (1...100).map { line("u\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    let reader = TranscriptReader(source: source)
    _ = try await reader.refresh(session: session)
    #expect(source.large.withLock { $0 } == [100 - TranscriptReader.initialWindow + 1])   // the first window
    _ = try await reader.loadEarlier()
    #expect(source.large.withLock { $0.count } == 2)                                     // the page
    source.inner.set(session.transcriptPath, (1...101).map { line("u\($0)", "m\($0)") }.joined(separator: "\n") + "\n")
    let t = try await reader.refresh(session: session)
    #expect(source.large.withLock { $0.count } == 2)                                     // a poll: plain
    #expect(t.items.count > 30)
}
