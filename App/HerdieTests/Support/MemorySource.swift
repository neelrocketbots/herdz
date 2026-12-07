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
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { String($0) + "\n" }
        if text.hasSuffix("\n") { lines.removeLast() } else if let last = lines.popLast() { lines.append(String(last.dropLast())) }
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
