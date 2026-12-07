import Testing
import Synchronization
@testable import HerdieCore

/// In-memory files; `text` may end without "\n" to model a half-written line.
final class MemorySource: TranscriptSource, Sendable {
    let files = Mutex<[String: String]>([:])
    let reads = Mutex<[(path: String, offset: Int, limit: Int?)]>([])

    func set(_ path: String, _ text: String) { files.withLock { $0[path] = text } }

    func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        reads.withLock { $0.append((path, offset, limit)) }
        guard let text = files.withLock({ $0[path] }) else {
            throw HCError.rpc(code: -32000, message: "no file", kind: "not_found", hint: nil)
        }
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) + "\n" }
        if text.hasSuffix("\n") { lines.removeLast() } else if let last = lines.popLast() { lines.append(String(last.dropLast())) }
        let first = max(offset, 1)
        let end = limit.map { min(lines.count, first - 1 + $0) } ?? lines.count
        let slice = first <= end ? lines[(first - 1)..<end].joined() : ""
        return FileReadResult(first: first, last: first <= end ? end : first - 1, lines: lines.count, text: slice)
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
