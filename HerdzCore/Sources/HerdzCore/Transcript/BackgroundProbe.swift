import Foundation

/// When a background command's output file was made and last written, and its last line: one `machine.exec`
/// for every command in the Activity sheet.
public struct BackgroundFileInfo: Equatable, Sendable {
    /// The file's birth: the command's start (Mac clock, seconds).
    public var created: Int64
    /// The last write: close to the end of a finished command.
    public var modified: Int64
    /// The last non-blank line of output, without terminal colour codes; nil when there is none.
    public var lastLine: String?
    public init(created: Int64, modified: Int64, lastLine: String?) {
        self.created = created; self.modified = modified; self.lastLine = lastLine
    }

    /// Running: time so far at `now`. Finished: start to last write.
    public func seconds(running: Bool, now: Int64) -> Int { Int(max(0, (running ? now : modified) - created)) }
}

public enum BackgroundProbe {
    /// Longest last line kept, in bytes on the Mac.
    public static let lineBytes = 300

    /// Only Claude's own task output files, as `ChatModel.backgroundOutput` reads.
    public static func isOutputFile(_ path: String) -> Bool { path.hasSuffix(".output") && path.contains("/tasks/") }

    /// Prints the Mac's time, then per path `<birth> <mtime> <last line>`, or `-` for a missing file.
    public static func line(paths: [String]) -> String {
        let quoted = paths.map(ShellQuote.single).joined(separator: " ")
        return "date +%s; for p in \(quoted); do if [ -f \"$p\" ]; then "
            + "l=$(tail -n 20 \"$p\" | tr '\\r' '\\n' | grep -v '^[[:space:]]*$' | tail -n 1 | head -c \(lineBytes)); "
            + "printf '%s %s\\n' \"$(stat -f '%B %m' \"$p\")\" \"$l\"; else echo -; fi; done; exit 0"
    }

    /// Info per path, in the order given; nil for an unreadable listing.
    public static func parse(_ text: String, paths: [String]) -> (now: Int64, files: [String: BackgroundFileInfo])? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let first = lines.first, let now = Int64(first.trimmingCharacters(in: .whitespaces)) else { return nil }
        var files: [String: BackgroundFileInfo] = [:]
        for (path, line) in zip(paths, lines.dropFirst()) {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count >= 2, let created = Int64(parts[0]), let modified = Int64(parts[1]) else { continue }
            let last = parts.count == 3 ? clean(String(parts[2])) : ""
            files[path] = BackgroundFileInfo(created: created, modified: modified, lastLine: last.isEmpty ? nil : last)
        }
        return (now, files)
    }

    /// Without ANSI escape sequences and control characters, trimmed.
    public static func clean(_ s: String) -> String {
        let noEscapes = s.replacing(/\x1B\[[0-9;?]*[ -\/]*[@-~]/, with: "").replacing(/\x1B\][^\x07]*\x07/, with: "")
        return String(noEscapes.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) || $0 == "\t" })
            .trimmingCharacters(in: .whitespaces)
    }
}
