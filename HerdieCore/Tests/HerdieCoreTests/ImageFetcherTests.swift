import Foundation
import Synchronization
import Testing
@testable import HerdieCore

/// Answers `machine.exec` lines from a script; records every line it ran.
final class FakeRunner: CommandRunner, Sendable {
    let lines = Mutex<[String]>([])
    let answer: @Sendable (String) -> ExecResult
    init(answer: @escaping @Sendable (String) -> ExecResult) { self.answer = answer }
    func run(_ line: String, timeout: Int) async throws -> ExecResult {
        lines.withLock { $0.append(line) }
        return answer(line)
    }
}

/// Serves a file's bytes the way the size and dd lines would on the Mac.
private func runner(serving bytes: Data, sizeCode: Int32 = 0) -> FakeRunner {
    FakeRunner { line in
        if line.hasPrefix("[ -e") {
            return ExecResult(code: sizeCode, stdout: sizeCode == 0 ? Data("\(bytes.count)\n".utf8) : Data())
        }
        let skip = Int(line.split(separator: " ").first { $0.hasPrefix("skip=") }!.dropFirst(5))!
        let start = min(bytes.count, skip * ImageFetcher.chunkBytes)
        let end = min(bytes.count, start + ImageFetcher.chunkBytes)
        return ExecResult(code: 0, stdout: bytes[start..<end])
    }
}

@Test func fetchesInChunksAndChecksTheSize() async throws {
    let bytes = Data((0..<(9 * 1024 * 1024)).map { UInt8($0 % 251) })
    let r = runner(serving: bytes)
    let data = try await ImageFetcher(runner: r).fetch("/a/b.png")
    #expect(data == bytes)
    #expect(r.lines.withLock { $0.count } == 4)     // size + 3 chunks of 4 MiB
}

@Test func tooLargeIsRefusedBeforeReading() async throws {
    let r = FakeRunner { _ in ExecResult(code: 0, stdout: Data("10485761\n".utf8)) }
    await #expect(throws: FileFetchError.tooLarge(bytes: 10_485_761)) { try await ImageFetcher(runner: r).fetch("/a/big.png") }
    #expect(r.lines.withLock { $0.count } == 1)
}

@Test func missingAndFolderMapToErrors() async throws {
    await #expect(throws: FileFetchError.notFound) { try await ImageFetcher(runner: runner(serving: Data(), sizeCode: 3)).fetch("/x.png") }
    await #expect(throws: FileFetchError.notAFile) { try await ImageFetcher(runner: runner(serving: Data(), sizeCode: 4)).fetch("/x.png") }
}

@Test func fileThatShrankMidReadIsChanged() async throws {
    let r = FakeRunner { line in
        line.hasPrefix("[ -e") ? ExecResult(code: 0, stdout: Data("100\n".utf8)) : ExecResult(code: 0, stdout: Data(count: 40))
    }
    // The first chunk returns 40 bytes, the second also 40 → 80, then 40 more → 120 ≠ 100.
    await #expect(throws: FileFetchError.changed) { try await ImageFetcher(runner: r).fetch("/a.png") }
}

@Test func truncatedOutputFails() async throws {
    let r = FakeRunner { line in
        line.hasPrefix("[ -e") ? ExecResult(code: 0, stdout: Data("10\n".utf8)) : ExecResult(code: 0, stdout: Data(count: 10), truncated: true)
    }
    await #expect(throws: FileFetchError.self) { try await ImageFetcher(runner: r).fetch("/a.png") }
}

@Test func emptyFileIsRefused() async throws {
    let r = FakeRunner { _ in ExecResult(code: 0, stdout: Data("0\n".utf8)) }
    await #expect(throws: FileFetchError.failed("This image is empty.")) { try await ImageFetcher(runner: r).fetch("/a/e.png") }
}

@Test func execFailureUsesFixedCopyNotStderr() async throws {
    let r = FakeRunner { line in
        line.hasPrefix("[ -e") ? ExecResult(code: 0, stdout: Data("10\n".utf8)) : ExecResult(code: 1, stdout: Data(), stderr: "dd: secret/path: Permission denied")
    }
    await #expect(throws: FileFetchError.failed("Couldn't read this image.")) { try await ImageFetcher(runner: r).fetch("/a.png") }
}

@Test func fileThatGrewAfterStatIsChanged() async throws {
    let r = FakeRunner { line in
        line.hasPrefix("[ -e") ? ExecResult(code: 0, stdout: Data("100\n".utf8)) : ExecResult(code: 0, stdout: Data(count: 150))
    }
    await #expect(throws: FileFetchError.changed) { try await ImageFetcher(runner: r).fetch("/a.png") }
}

@Test func pathsAreQuotedForTheShell() {
    let nasty = #"/Users/me/it's $(rm -rf ~) `x` "q".png"#
    let q = ShellQuote.single(nasty)
    #expect(ImageFetcher.sizeLine(nasty) == "[ -e \(q) ] || exit 3; [ -f \(q) ] || exit 4; stat -L -f%z -- \(q)")
    #expect(ImageFetcher.chunkLine(nasty, index: 2) == "dd if=\(q) bs=4194304 skip=2 count=1 2>/dev/null")
}

@Test func fileReadErrorsMap() {
    let e = { (kind: String) in HCError.rpc(code: -32000, message: "m", kind: kind, hint: nil) }
    #expect(FileFetchError.from(e("not_found")) as? FileFetchError == .notFound)
    #expect(FileFetchError.from(e("not_text")) as? FileFetchError == .notText)
    #expect(FileFetchError.from(e("invalid_params")) as? FileFetchError == .notAFile)
    #expect(FileFetchError.from(e("io")) as? FileFetchError == .failed("m"))
    #expect(FileFetchError.from(CancellationError()) is CancellationError)
    #expect(FileFetchError.from(ActionError.unavailable) as? FileFetchError == .failed(ActionError.unavailable.message))
}

#if os(macOS)
/// Runs the real lines under /bin/sh on this Mac, as hc would.
private struct LocalShellRunner: CommandRunner {
    func run(_ line: String, timeout: Int) async throws -> ExecResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", line]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errText = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return ExecResult(code: p.terminationStatus, stdout: data, stderr: errText)
    }
}

@Test func nastyPathRoundTripsThroughRealShell() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("herdie-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appendingPathComponent(#"it's $(echo pwned) `x` "q".png"#)
    let bytes = Data((0..<5_000).map { UInt8($0 % 256) })
    try bytes.write(to: file)
    let fetcher = ImageFetcher(runner: LocalShellRunner())
    #expect(try await fetcher.fetch(file.path) == bytes)
    let cwd = FileManager.default.currentDirectoryPath
    defer { FileManager.default.changeCurrentDirectoryPath(cwd) }
    for name in ["-x.png", "line\nbreak.png"] {
        let f = dir.appendingPathComponent(name)
        try bytes.write(to: f)
        // A relative path puts the leading dash first, as an option would be read.
        let path = name.hasPrefix("-") ? "-x.png" : f.path
        FileManager.default.changeCurrentDirectoryPath(dir.path)
        #expect(try await fetcher.fetch(path) == bytes)
    }
    await #expect(throws: FileFetchError.notFound) { try await fetcher.fetch(dir.appendingPathComponent("missing.png").path) }
    await #expect(throws: FileFetchError.notAFile) { try await fetcher.fetch(dir.path) }
}
#endif
