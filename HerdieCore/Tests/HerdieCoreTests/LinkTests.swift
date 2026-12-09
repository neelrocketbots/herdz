import Foundation
import Testing
@testable import HerdieCore

private func route(_ s: String) -> LinkRoute { LinkRoute(URL(string: s)!) }

@Test func linkRouteSchemes() {
    #expect(LinkRoute(FileRef(path: "a.swift", line: 2).url) == .file(FileRef(path: "a.swift", line: 2)))
    for s in ["https://github.com/a/b", "http://localhost:3000", "HTTPS://x.dev", "mailto:a@b.c", "tel:123", "sms:123", "facetime:a@b.c"] {
        #expect(route(s) == .open(URL(string: s)!), "\(s)")
    }
    for s in ["slack://open", "vscode://file/a", "x-devonthink://x"] {
        #expect(route(s) == .confirm(URL(string: s)!), "\(s)")
    }
    for s in ["javascript:alert(1)", "data:text/html,hi", "file:///etc/passwd", "https://", "nonsense", "://x"] {
        #expect(route(s) == .ignore, "\(s)")
    }
}

@Test func confirmTitleIsShort() {
    #expect(LinkRoute.confirmTitle(URL(string: "slack://channel?id=1")!) == "slack · channel")
    #expect(LinkRoute.confirmTitle(URL(string: "vscode:/file/a")!).hasPrefix("vscode"))
    #expect(LinkRoute.confirmTitle(URL(string: "x://" + String(repeating: "a", count: 90))!).count < 60)
}

@Test(arguments: [
    ("git@github.com:me/herdie.git", "me", "herdie"),
    ("git@github.com:me/herdie", "me", "herdie"),
    ("https://github.com/me/herdie.git\n", "me", "herdie"),
    ("https://github.com/me/herdie", "me", "herdie"),
    ("https://user:tok@github.com/me/herdie.git", "me", "herdie"),
    ("ssh://git@github.com/me/herdie", "me", "herdie"),
    ("ssh://git@github.com/me/herdie.git", "me", "herdie"),
])
func parsesGitHubRemotes(remote: String, owner: String, name: String) {
    #expect(GitHubRepo.parse(remote: remote) == GitHubRepo(owner: owner, name: name))
}

@Test(arguments: ["git@gitlab.com:me/x.git", "https://gitlab.com/me/x", "https://github.com/me", "", "/local/path", "git@github.com:x", "https://notgithub.com/a/b"])
func rejectsOtherRemotes(remote: String) {
    #expect(GitHubRepo.parse(remote: remote) == nil)
}

private let repo = GitHubRepo(owner: "me", name: "herdie")
private func rw(_ s: String, _ r: GitHubRepo? = repo) -> String { GitHubShorthand.rewrite(s, repo: r) }

@Test func shorthandPositives() {
    #expect(rw("fixes #123 now") == "fixes [#123](https://github.com/me/herdie/issues/123) now")
    #expect(rw("#7") == "[#7](https://github.com/me/herdie/issues/7)")
    #expect(rw("see (#42).") == "see ([#42](https://github.com/me/herdie/issues/42)).")
    #expect(rw("see a/b#5", nil) == "see [a/b#5](https://github.com/a/b/issues/5)")
    #expect(rw("in a/b#5", repo) == "in [a/b#5](https://github.com/a/b/issues/5)")
    #expect(rw("commit abc1234 here") == "commit [abc1234](https://github.com/me/herdie/commit/abc1234) here")
    let full = "0123456789abcdef0123456789abcdef01234567"
    #expect(rw("at \(full).") == "at [\(full)](https://github.com/me/herdie/commit/\(full)).")
}

@Test func shorthandNegatives() {
    #expect(rw("# 123 heading") == "# 123 heading")
    #expect(rw("## Title") == "## Title")
    #expect(rw("open foo.html#123") == "open foo.html#123")
    #expect(rw("color #ff0000 and #fff") == "color #ff0000 and #fff")
    #expect(rw("&#123;") == "&#123;")
    #expect(rw("#123abc") == "#123abc")
    #expect(rw("fixes #123", nil) == "fixes #123")          // no origin: no #123 links
    #expect(rw("abc1234", nil) == "abc1234")
    #expect(rw("deadbeef") == "deadbeef")                   // letters only
    #expect(rw("1234567") == "1234567")                     // digits only
    #expect(rw("abc123") == "abc123")                       // too short
    #expect(rw("file abc1234.swift") == "file abc1234.swift")
    #expect(rw("path/abc1234") == "path/abc1234")
    #expect(rw("https://x.dev/a#12 and https://x.dev/abc1234") == "https://x.dev/a#12 and https://x.dev/abc1234")
    #expect(rw("[see #12](https://x.dev)") == "[see #12](https://x.dev)")
}

@Test func shorthandSkipsCode() {
    #expect(rw("run `git show abc1234 #12` ok #3") == "run `git show abc1234 #12` ok [#3](https://github.com/me/herdie/issues/3)")
    #expect(rw("``a #1 ` b``") == "``a #1 ` b``")
    let fenced = "before #1\n```\n#2 abc1234\n```\nafter #3"
    #expect(rw(fenced) == "before [#1](https://github.com/me/herdie/issues/1)\n```\n#2 abc1234\n```\nafter [#3](https://github.com/me/herdie/issues/3)")
    #expect(rw("~~~\n#2\n~~~") == "~~~\n#2\n~~~")
}

@Test func plainLinksDetectURLs() {
    let text = "see https://github.com/a/b/pull/1 or mail me@x.dev and #9"
    let spans = PlainLinks.spans(in: text, repo: repo)
    let urls = spans.map(\.url.absoluteString)
    #expect(urls.contains("https://github.com/a/b/pull/1"))
    #expect(urls.contains("mailto:me@x.dev"))
    #expect(urls.contains("https://github.com/me/herdie/issues/9"))
    #expect(spans.count == 3)
    let a = PlainLinks.attributed(text, repo: repo)
    #expect(a.runs.filter { $0.link != nil }.count == 3)
}

@Test func plainLinksSkipLongAndEmpty() {
    #expect(PlainLinks.spans(in: "", repo: nil).isEmpty)
    let long = String(repeating: "https://a.dev ", count: 600)
    #expect(long.utf8.count > TranscriptParser.previewLimit)
    #expect(PlainLinks.spans(in: long, repo: nil).isEmpty)
}

private struct StubRunner: CommandRunner {
    let out: String; let code: Int32; let seen: Mutex
    final class Mutex: @unchecked Sendable { var lines: [String] = [] }
    func run(_ line: String, timeout: Int) async throws -> ExecResult {
        seen.lines.append(line); return ExecResult(code: code, stdout: Data(out.utf8))
    }
}

@Test func gitOriginLooksUpOnceAndQuotes() async {
    let seen = StubRunner.Mutex()
    let origin = GitOrigin(runner: StubRunner(out: "git@github.com:me/herdie.git\n", code: 0, seen: seen))
    let a = await origin.repo(cwd: "/Users/x/it's here")
    let b = await origin.repo(cwd: "/Users/x/it's here")
    #expect(a == GitHubRepo(owner: "me", name: "herdie") && b == a)
    #expect(seen.lines.count == 1)
    #expect(seen.lines[0].contains(ShellQuote.single("/Users/x/it's here")))
    let none = GitOrigin(runner: StubRunner(out: "", code: 128, seen: StubRunner.Mutex()))
    #expect(await none.repo(cwd: "/x") == nil)
}

@Test(arguments: ["git@github.com:o/r)x", "git@github.com:o/r)[x](javascript:alert(1)", "https://github.com/o_x/r", "git@github.com:o/r name", "git@github.com:\(String(repeating: "a", count: 40))/r"])
func rejectsUnsafeOwnerOrName(remote: String) {
    #expect(GitHubRepo.parse(remote: remote) == nil)
}

@Test func plainLinksDropDiscardedSchemes() {
    #expect(PlainLinks.spans(in: "read file:///etc/passwd now", repo: nil).isEmpty)
}

@Test func gitOriginRetriesAfterFailure() async {
    final class Flip: @unchecked Sendable { var fail = true }
    struct R: CommandRunner {
        let flip: Flip
        func run(_ line: String, timeout: Int) async throws -> ExecResult {
            if flip.fail { throw CancellationError() }
            return ExecResult(code: 0, stdout: Data("git@github.com:me/herdie.git".utf8))
        }
    }
    let flip = Flip()
    let origin = GitOrigin(runner: R(flip: flip))
    #expect(await origin.repo(cwd: "/x") == nil)
    flip.fail = false
    #expect(await origin.repo(cwd: "/x") == GitHubRepo(owner: "me", name: "herdie"))
}

@Test func bareFileNamesAreNotWebLinks() {
    // `main.rs` and `notes.md` are country domains to the detector; written in chat they are files.
    #expect(PlainLinks.spans(in: "edit main.rs and notes.md", repo: nil).isEmpty)
    #expect(PlainLinks.spans(in: "see src/main.rs", repo: nil).isEmpty)
    // Real addresses stay links.
    #expect(PlainLinks.spans(in: "visit example.com", repo: nil).map(\.url.absoluteString) == ["http://example.com"])
    #expect(PlainLinks.spans(in: "go to https://main.rs now", repo: nil).map(\.url.absoluteString) == ["https://main.rs"])
    #expect(PlainLinks.spans(in: "www.notes.md", repo: nil).count == 1)
}
