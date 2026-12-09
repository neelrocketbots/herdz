import Foundation

/// Finds the file a chat link meant when the agent wrote a path relative to somewhere other than its cwd
/// (`release.sh` for `Scripts/release.sh`): the one file under the project whose path ends the same way.
public enum FileFinder {
    /// Folders never searched: dependencies, VCS data and build output.
    static let skipped = ["node_modules", ".git", ".build", "DerivedData", "Pods", "build", "dist", ".next", "target"]

    /// One `sh` line (the login shell may be fish): up to two files under `root` whose path ends in `/relative`.
    static func line(root: String, relative: String) -> String {
        let prune = skipped.map { "-name \(ShellQuote.single($0))" }.joined(separator: " -o ")
        let script = #"find "$1" -maxdepth 8 \( "# + prune + #" \) -prune -o -type f -path "$2" -print 2>/dev/null | head -n 2"#
        return "sh -c \(ShellQuote.single(script)) sh \(ShellQuote.single(root)) \(ShellQuote.single("*/" + relative))"
    }

    /// The relative path to search for, or nil when the path is absolute, home-based or climbs out (`..`).
    /// `FileRef.looksLikeFile` already rules out glob characters.
    static func searchable(_ path: String) -> String? {
        var p = path
        while p.hasPrefix("./") { p.removeFirst(2) }
        guard !p.isEmpty, !p.hasPrefix("/"), !p.hasPrefix("~"),
              !p.split(separator: "/").contains("..") else { return nil }
        return p
    }

    /// The single match in `find`'s output; nil for none or several (a guess between files would mislead).
    static func unique(in output: String) -> String? {
        let found = output.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        return found.count == 1 ? found[0] : nil
    }

    /// The one file under `root` that `path` most likely meant, or nil. Quiet on failure.
    public static func find(_ path: String, under root: String, runner: any CommandRunner) async -> String? {
        guard let relative = searchable(path), !root.isEmpty,
              let r = try? await runner.run(line(root: root, relative: relative), timeout: 10),
              !r.timedOut else { return nil }
        return unique(in: r.stdoutText)
    }
}
