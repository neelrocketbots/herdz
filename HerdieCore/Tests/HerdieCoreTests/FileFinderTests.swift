import Foundation
import Testing
@testable import HerdieCore

private struct ShellRunner: CommandRunner {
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

private func project(_ files: [String]) throws -> String {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ff-\(UUID().uuidString)/it's proj")
    for f in files {
        let url = root.appendingPathComponent(f)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "x".write(to: url, atomically: true, encoding: .utf8)
    }
    return root.path
}

struct FileFinderTests {
    @Test func findsTheOneFileEndingTheSameWay() async throws {
        let root = try project(["Scripts/release.sh", "README.md"])
        let found = await FileFinder.find("release.sh", under: root, runner: ShellRunner())
        #expect(found == root + "/Scripts/release.sh")
    }

    @Test func matchesAPartialPath() async throws {
        let root = try project(["App/Sources/Chat/View.swift", "App/Sources/Other/View.swift"])
        #expect(await FileFinder.find("Chat/View.swift", under: root, runner: ShellRunner()) == root + "/App/Sources/Chat/View.swift")
    }

    @Test func severalMatchesFindNothing() async throws {
        let root = try project(["a/View.swift", "b/View.swift"])
        #expect(await FileFinder.find("View.swift", under: root, runner: ShellRunner()) == nil)
    }

    @Test func skipsDependencyFolders() async throws {
        let root = try project(["node_modules/x/release.sh", ".git/hooks/release.sh", "Scripts/release.sh"])
        #expect(await FileFinder.find("release.sh", under: root, runner: ShellRunner()) == root + "/Scripts/release.sh")
    }

    @Test func absoluteHomeAndClimbingPathsAreNotSearched() {
        #expect(FileFinder.searchable("/abs/x.sh") == nil)
        #expect(FileFinder.searchable("~/x.sh") == nil)
        #expect(FileFinder.searchable("../x.sh") == nil)
        #expect(FileFinder.searchable("./Scripts/x.sh") == "Scripts/x.sh")
    }

    @Test func uniqueNeedsExactlyOne() {
        #expect(FileFinder.unique(in: "/a\n") == "/a")
        #expect(FileFinder.unique(in: "/a\n/b\n") == nil)
        #expect(FileFinder.unique(in: "") == nil)
    }
}
