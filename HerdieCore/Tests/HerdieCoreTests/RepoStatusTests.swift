import Foundation
import Testing
@testable import HerdieCore

private func exec(_ out: String, code: Int32? = 0, timedOut: Bool = false) -> ExecResult {
    ExecResult(code: code, stdout: Data(out.utf8), timedOut: timedOut)
}

@Test func branchAndPullRequest() {
    let r = RepoStatusProbe.parse(exec("plan-3c\n\u{1E}{\"number\":108,\"state\":\"OPEN\",\"url\":\"https://github.com/o/r/pull/108\"}\n"))
    #expect(r == RepoStatus(branch: "plan-3c", pullRequest: PullRequest(number: 108, state: "OPEN", url: "https://github.com/o/r/pull/108")))
}

@Test func noPullRequestOrNoGh() {
    #expect(RepoStatusProbe.parse(exec("main\n\u{1E}")) == RepoStatus(branch: "main", pullRequest: nil))
    #expect(RepoStatusProbe.parse(exec("main\n\u{1E}gh: command not found")) == RepoStatus(branch: "main", pullRequest: nil))
    #expect(RepoStatusProbe.parse(exec("main\n\u{1E}{\"number\":\"x\"}")) == RepoStatus(branch: "main", pullRequest: nil))
}

@Test func detachedHeadHasNoBranch() {
    #expect(RepoStatusProbe.parse(exec("\n\u{1E}")) == RepoStatus(branch: nil, pullRequest: nil))
}

@Test func notARepoOrNoAnswer() {
    #expect(RepoStatusProbe.parse(exec("", code: 3)) == nil)
    #expect(RepoStatusProbe.parse(exec("", code: nil, timedOut: true)) == nil)
}

@Test func slowGhKeepsTheBranch() {
    #expect(RepoStatusProbe.parse(exec("main\n\u{1E}", code: nil, timedOut: true)) == RepoStatus(branch: "main", pullRequest: nil))
}

@Test func lineQuotesTheFolderAndRunsGhThere() {
    let line = RepoStatusProbe.line(cwd: "/Users/me/it's here")
    #expect(line.hasPrefix(#"git -C '/Users/me/it'\''s here' branch --show-current"#))
    #expect(line.contains(#"cd '/Users/me/it'\''s here' && "$GH" pr view --json number,state,url"#))
    #expect(line.contains("/opt/homebrew/bin/gh"))
}

/// The line itself, run by /bin/sh in a scratch repo: branch, then the separator, whatever gh does.
@Test func lineRunsInAShell() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "herdie-repo-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    func sh(_ line: String) throws -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", line]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
    #expect(try sh(RepoStatusProbe.line(cwd: dir.path)).0 == 3)
    _ = try sh("git -C '\(dir.path)' init -q -b herdie-test")
    let (code, out) = try sh(RepoStatusProbe.line(cwd: dir.path))
    #expect(code == 0)
    #expect(RepoStatusProbe.parse(ExecResult(code: code, stdout: Data(out.utf8)))?.branch == "herdie-test")
}
