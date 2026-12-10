import Foundation
import Testing
@testable import HerdzCore

/// Runs the line in a local shell, as hc's `machine.exec` would on the Mac.
private struct LocalRunner: CommandRunner {
    func run(_ line: String, timeout: Int) async throws -> ExecResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-c", line]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return ExecResult(code: p.terminationStatus, stdout: data)
    }
}

private func tempFile(_ contents: String) throws -> String {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lfr-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("it's a file.jsonl")
    try contents.write(to: url, atomically: true, encoding: .utf8)
    return url.path
}

struct LargeFileReaderTests {
    let reader = LargeFileReader(runner: LocalRunner(), capBytes: 10)

    @Test func readsLinesLikeFileRead() async throws {
        let path = try tempFile("a\nbb\nccc")
        let r = try await reader.read(path: path, offset: 2, limit: nil)
        #expect(r.first == 2 && r.last == 3 && r.lines == 3 && r.text == "bb\nccc")
        let count = try await reader.read(path: path, offset: 1, limit: 0)
        #expect(count.lines == 3 && count.last == 0 && count.text == "")
        let two = try await reader.read(path: path, offset: 1, limit: 2)
        #expect(two.text == "a\nbb\n" && two.last == 2)
    }

    @Test func stopsAtTheCapOnWholeLines() async throws {
        let path = try tempFile("1234\n5678\nabcd\n")
        let r = try await reader.read(path: path, offset: 1, limit: nil)
        #expect(r.text == "1234\n5678\n" && r.last == 2 && r.lines == 3)
    }

    @Test func aLineOverTheCapComesBackCut() async throws {
        let path = try tempFile("x\n" + String(repeating: "y", count: 25) + "\nz\n")
        let r = try await reader.read(path: path, offset: 2, limit: nil)
        #expect(r.text == String(repeating: "y", count: 10) && r.last == 2 && r.lines == 3)
    }

    @Test func pastTheEndIsInvalidParams() async throws {
        let path = try tempFile("a\nb\n")
        await #expect(throws: HCError.rpc(code: -32602, message: "offset 3: the file has 2 lines", kind: "invalid_params", hint: nil)) {
            try await reader.read(path: path, offset: 3, limit: nil)
        }
    }

    @Test func missingFileIsNotFound() async throws {
        do {
            _ = try await reader.read(path: "/nonexistent/herdz/x.jsonl", offset: 1, limit: nil)
            Issue.record("expected not_found")
        } catch let error as HCError {
            #expect(error.kind == "not_found")
        }
    }

    @Test func emptyFileHasNoLines() async throws {
        let path = try tempFile("")
        let r = try await reader.read(path: path, offset: 1, limit: nil)
        #expect(r.lines == 0 && r.last == 0 && r.text == "")
    }

    /// Set HERDZ_BIG_TRANSCRIPT to a real file over 64 MB to check the speed of a tail read.
    @Test func realBigFileTailIsQuick() async throws {
        guard let path = ProcessInfo.processInfo.environment["HERDZ_BIG_TRANSCRIPT"] else { return }
        let full = LargeFileReader(runner: LocalRunner())
        let count = try await full.read(path: path, offset: 1, limit: 0)
        let start = ContinuousClock.now
        let r = try await full.read(path: path, offset: max(1, count.lines - 29), limit: nil)
        let took = ContinuousClock.now - start
        #expect(r.last == count.lines || r.last == count.lines - 1)
        #expect(took < .seconds(2), "took \(took)")
        print("big tail read: \(r.last - r.first + 1) lines, \(r.text.utf8.count) bytes, \(took)")
    }

    @Test func handlesOnlyHcSizeRefusals() {
        #expect(LargeFileReader.handles(HCError.rpc(code: -32602, message: "/a/b.jsonl is over 64 MB", kind: "invalid_params", hint: nil)))
        #expect(LargeFileReader.handles(HCError.rpc(code: -32602, message: "line 2 is over 8 MB", kind: "invalid_params", hint: nil)))
        #expect(!LargeFileReader.handles(HCError.rpc(code: -32602, message: "offset 4: the file has 3 lines", kind: "invalid_params", hint: nil)))
        #expect(!LargeFileReader.handles(HCError.rpc(code: -1, message: "x is over 64 MB", kind: "not_found", hint: nil)))
    }

    @Test func readerReadsABigTranscriptThroughTheFallback() async throws {
        // A transcript hc refuses as a whole: the reader still gets its tail.
        let lines = (1...50).map { #"{"type":"user","uuid":"u\#($0)","message":{"role":"user","content":"m\#($0)"}}"# }
        let path = try tempFile(lines.joined(separator: "\n") + "\n")
        struct Refusing: TranscriptSource {
            let fallback: LargeFileReader
            func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
                do {
                    throw HCError.rpc(code: -32602, message: "\(path) is over 64 MB", kind: "invalid_params", hint: nil)
                } catch where LargeFileReader.handles(error) {
                    return try await fallback.read(path: path, offset: offset, limit: limit)
                }
            }
        }
        let source = Refusing(fallback: LargeFileReader(runner: LocalRunner()))
        let r = try await source.read(path: path, offset: 49, limit: nil)
        #expect(r.lines == 50 && r.last == 50 && r.text.hasSuffix("\"m50\"}}\n"))
    }
}

struct CompressedReadTests {
    let reader = LargeFileReader(runner: LocalRunner(), compressed: true)

    @Test func compressedReadsMatchPlainOnes() async throws {
        let lines = (1...200).map { #"{"type":"assistant","uuid":"a\#($0)","message":{"content":[{"type":"text","text":"héllo \#($0) ✓"}]}}"# }
        let path = try tempFile(lines.joined(separator: "\n") + "\n")
        let plain = LargeFileReader(runner: LocalRunner())
        for (offset, limit) in [(1, nil), (150, nil), (20, 40), (1, 0), (200, 1)] as [(Int, Int?)] {
            let a = try await reader.read(path: path, offset: offset, limit: limit)
            let b = try await plain.read(path: path, offset: offset, limit: limit)
            #expect(a.first == b.first && a.last == b.last && a.lines == b.lines && a.text == b.text)
        }
    }

    @Test func aCompressedReadOfAnEmptyFileWorks() async throws {
        let path = try tempFile("")
        let r = try await reader.read(path: path, offset: 1, limit: nil)
        #expect(r.lines == 0 && r.text == "")
    }

    @Test func compressedKeepsTheReadersAnswers() async throws {
        let path = try tempFile("a\nb\n")
        await #expect(throws: HCError.rpc(code: -32602, message: "offset 3: the file has 2 lines", kind: "invalid_params", hint: nil)) {
            try await reader.read(path: path, offset: 3, limit: nil)
        }
        await #expect(throws: HCError.self) { try await reader.read(path: path + ".missing", offset: 1, limit: nil) }
    }

    @Test func gzipRejectsWhatIsntGzip() {
        #expect(Gzip.inflate(Data("plain text, not gzip".utf8)) == nil)
        #expect(Gzip.inflate(Data()) == nil)
    }
}
