import Foundation

public struct PullRequest: Equatable, Sendable {
    public var number: Int
    /// gh's `state`: `OPEN`, `MERGED` or `CLOSED`.
    public var state: String
    public var url: String
    public init(number: Int, state: String, url: String) { self.number = number; self.state = state; self.url = url }
}

/// Branch and pull request of a session's folder, for the status strip.
public struct RepoStatus: Equatable, Sendable {
    /// Nil on a detached HEAD.
    public var branch: String?
    /// Nil when there is no PR for the branch, `gh` is missing or not signed in, or it timed out.
    public var pullRequest: PullRequest?
    public init(branch: String?, pullRequest: PullRequest?) { self.branch = branch; self.pullRequest = pullRequest }
}

/// One `machine.exec` for both: `git -C <cwd> branch --show-current`, then `gh pr view --json number,state,url` in `cwd`.
/// `gh` is looked up on PATH, then in Homebrew's two folders (hc's environment may lack Homebrew on PATH).
public enum RepoStatusProbe {
    public static let timeout = 10
    /// Exit code for "not a git repository".
    static let notARepo: Int32 = 3
    static let separator = "\u{1E}"

    public static func line(cwd: String) -> String {
        let q = ShellQuote.single(cwd)
        return "git -C \(q) branch --show-current 2>/dev/null || exit \(notARepo); printf '\\036'; "
            + "GH=$(command -v gh 2>/dev/null); "
            + "for p in /opt/homebrew/bin/gh /usr/local/bin/gh; do [ -n \"$GH\" ] || { [ -x \"$p\" ] && GH=$p; }; done; "
            + "[ -n \"$GH\" ] || exit 0; cd \(q) && \"$GH\" pr view --json number,state,url 2>/dev/null; exit 0"
    }

    /// Nil when the folder isn't a git repository (or the exec failed before git answered).
    public static func parse(_ result: ExecResult) -> RepoStatus? {
        guard result.code != notARepo else { return nil }
        let out = result.stdoutText
        guard let sep = out.range(of: separator) else { return nil }   // git didn't finish
        let branch = out[..<sep.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        let pr = String(out[sep.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return RepoStatus(branch: branch.isEmpty ? nil : branch, pullRequest: parsePR(pr))
    }

    static func parsePR(_ json: String) -> PullRequest? {
        guard !json.isEmpty, let v = try? JSONValue(parsing: json),
              let number = v["number"]?.int64Value, let state = v["state"]?.stringValue,
              let url = v["url"]?.stringValue else { return nil }
        return PullRequest(number: Int(number), state: state, url: url)
    }

    public static func fetch(cwd: String, runner: any CommandRunner) async throws -> RepoStatus? {
        parse(try await runner.run(line(cwd: cwd), timeout: timeout))
    }
}
