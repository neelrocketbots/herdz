import Testing
import Synchronization
@testable import HerdieCore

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
    let t1 = try await reader.refresh(session: ref("s1"))
    #expect(texts(t1).first == "m51")
    #expect(texts(t1).count == 400)
    #expect(await reader.hasEarlier)

    src.set("/c/projects/-r/s1.jsonl", (all + [line("a451", "m451")]).joined(separator: "\n") + "\n")
    let t2 = try await reader.refresh(session: ref("s1"))
    #expect(texts(t2).last == "m451")
    #expect(src.reads.withLock { $0.last?.offset } == 451)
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
    _ = try await reader.refresh(session: ref("s1"))
    let t = try await reader.loadEarlier()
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
    _ = try await reader.refresh(session: ref("s2"))
    let t = try await reader.loadEarlier()
    let shown = t.items.compactMap { item -> String? in
        switch item {
        case .assistant(_, let s): s
        case .newSession(let id): "--\(id)--"
        default: nil
        }
    }
    #expect(shown == ["A1", "A2", "A3", "--s2--"] + (1...450).map { "B\($0)" })
}
