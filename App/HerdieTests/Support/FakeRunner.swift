import Foundation
import Synchronization
@testable import HerdieCore

/// Serves binary files to `ImageFetcher`'s size and dd lines, keyed by path.
final class FakeRunner: CommandRunner, Sendable {
    let files = Mutex<[String: Data]>([:])
    let lines = Mutex<[String]>([])

    func set(_ path: String, _ data: Data) { files.withLock { $0[path] = data } }

    func run(_ line: String, timeout: Int) async throws -> ExecResult {
        lines.withLock { $0.append(line) }
        guard let data = files.withLock({ $0.first { line.contains(ShellQuote.single($0.key)) }?.value }) else {
            return ExecResult(code: 3, stdout: Data())
        }
        if line.hasPrefix("[ -e") { return ExecResult(code: 0, stdout: Data("\(data.count)\n".utf8)) }
        let skip = line.split(separator: " ").first { $0.hasPrefix("skip=") }.flatMap { Int($0.dropFirst(5)) } ?? 0
        let start = min(data.count, skip * ImageFetcher.chunkBytes)
        return ExecResult(code: 0, stdout: data[start..<min(data.count, start + ImageFetcher.chunkBytes)])
    }
}

/// A file.read source that answers `not_text` for the given paths, like hc does for binary files.
struct BinaryAwareSource: TranscriptSource {
    let text: MemorySource
    let binary: Set<String>
    func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        if binary.contains(path) { throw HCError.rpc(code: -32000, message: "\(path) is not UTF-8 text", kind: "not_text", hint: nil) }
        return try await text.read(path: path, offset: offset, limit: limit)
    }
}
