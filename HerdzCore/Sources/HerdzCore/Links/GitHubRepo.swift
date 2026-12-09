import Foundation

/// A GitHub repository, from an origin remote URL.
public struct GitHubRepo: Equatable, Hashable, Sendable {
    public let owner: String
    public let name: String
    public init(owner: String, name: String) { self.owner = owner; self.name = name }

    /// `git@github.com:o/r(.git)`, `https://github.com/o/r(.git)`, `ssh://git@github.com/o/r`. Other hosts give nil.
    public static func parse(remote: String) -> GitHubRepo? {
        var s = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        let path: String
        if let r = s.range(of: "git@github.com:"), r.lowerBound == s.startIndex {
            path = String(s[r.upperBound...])
        } else if let u = URL(string: s), let host = u.host?.lowercased(), host == "github.com" || host == "www.github.com",
                  ["https", "http", "ssh", "git"].contains(u.scheme?.lowercased() ?? "") {
            path = String(u.path.drop(while: { $0 == "/" }))
        } else { return nil }
        s = path
        if s.hasSuffix("/") { s.removeLast() }
        if s.hasSuffix(".git") { s.removeLast(4) }
        let parts = s.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2,
              parts[0].range(of: #"^[A-Za-z0-9-]{1,39}$"#, options: .regularExpression) != nil,
              parts[1].range(of: #"^[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else { return nil }
        return GitHubRepo(owner: String(parts[0]), name: String(parts[1]))
    }

    public func issueURL(_ number: String) -> URL? { URL(string: "https://github.com/\(owner)/\(name)/issues/\(number)") }
    public func commitURL(_ sha: String) -> URL? { URL(string: "https://github.com/\(owner)/\(name)/commit/\(sha)") }
}

/// Finds the GitHub origin of a working directory through `machine.exec`, once per directory.
public actor GitOrigin {
    private let runner: any CommandRunner
    private var cache: [String: GitHubRepo?] = [:]
    public init(runner: any CommandRunner) { self.runner = runner }

    public static func line(cwd: String) -> String {
        "git -C \(ShellQuote.single(cwd)) remote get-url origin 2>/dev/null"
    }

    public func repo(cwd: String) async -> GitHubRepo? {
        if let hit = cache[cwd] { return hit }
        let found: GitHubRepo?
        let result = try? await runner.run(Self.line(cwd: cwd), timeout: 10)
        if let r = result, r.code == 0 {
            found = GitHubRepo.parse(remote: r.stdoutText)
        } else { found = nil }
        // Only a clean answer is kept; a failed or cancelled lookup is retried on the next ask.
        if !Task.isCancelled, let r = result, r.code == 0 { cache[cwd] = .some(found) }
        return found
    }
}
