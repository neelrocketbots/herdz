import Foundation

/// `file.read` for what hc's own reader refuses: a file over 64 MB (a long session with pasted images), or a
/// line over its 8 MB cap. Reads through `machine.exec` with awk and answers in `file.read`'s shape: whole lines
/// up to `capBytes`, `lines` counting a last line without "\n". A first line over the cap comes back cut, with
/// no "\n", which `TranscriptReader` skips the same way it skips hc's own cut-off line.
public struct LargeFileReader: Sendable {
    /// Under hc's 8 MiB stdout cap, with room for the trailer.
    public static let capBytes = 6 * 1024 * 1024

    let runner: any CommandRunner
    let capBytes: Int
    /// The output goes through `gzip -n` on the Mac: a page of transcript JSON shrinks 4-6x, which is worth a
    /// process launch for big reads (`HCTranscriptSource`'s `large` reads).
    let compressed: Bool

    public init(runner: any CommandRunner, capBytes: Int = LargeFileReader.capBytes, compressed: Bool = false) {
        self.runner = runner
        self.capBytes = capBytes
        self.compressed = compressed
    }

    /// hc's size refusals ("<path> is over 64 MB", "line N is over 8 MB"), which this reader can serve.
    public static func handles(_ error: Error) -> Bool {
        guard case .rpc(_, let message, let kind, _) = error as? HCError, kind == "invalid_params" else { return false }
        return message.contains(" is over ") && message.hasSuffix(" MB")
    }

    /// Gets the file's tail from `tail -n` (which reads from the end, so a big file costs little) and prints its
    /// lines, then RS (0x1E), the line count and the last line printed. `r` is the record's line in the file.
    static let program = #"""
    { r = NR + off - 1 }
    (lim < 0 || r < off + lim) && !stop {
      b = length($0) + 1
      if (cnt == 0 && b > cap) { pend = substr($0, 1, cap); has = 1; big = 1; last = r; stop = 1; next }
      if (bytes + b > cap) { stop = 1; next }
      if (has) printf "%s\n", pend
      pend = $0; has = 1; bytes += b; cnt++; last = r
    }
    END {
      if (has) { if (!big && (last < total || nl == 1)) printf "%s\n", pend; else printf "%s", pend }
      printf "\036%d %d\n", total, (has ? last : off - 1)
    }
    """#

    /// One `sh` line (the login shell may be fish): exit 3 when the file is missing. `n` counts a last line
    /// without "\n", as `file.read` does.
    static func line(path: String, offset: Int, limit: Int?, cap: Int, compressed: Bool = false) -> String {
        let script = #"[ -f "$1" ] || exit 3; n=$(wc -l < "$1" | tr -d ' '); e=$(tail -c 1 "$1" | wc -l | tr -d ' '); "#
            + #"if [ -s "$1" ] && [ "$e" = 0 ]; then n=$((n + 1)); fi; "#
            + "k=$((n - \(offset) + 1)); if [ $k -lt 0 ]; then k=0; fi; "
            + #"tail -n "$k" "$1" | LC_ALL=C awk "#
            + "-v off=\(offset) -v lim=\(limit ?? -1) -v cap=\(cap) -v nl=\"$e\" -v total=\"$n\" "
            + ShellQuote.single(program)
            + (compressed ? " | gzip -n -c" : "")
        return "sh -c \(ShellQuote.single(script)) sh \(ShellQuote.single(path))"
    }

    public func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
        let r = try await runner.run(Self.line(path: path, offset: offset, limit: limit, cap: capBytes, compressed: compressed), timeout: 30)
        if r.code == 3 { throw HCError.rpc(code: -32000, message: "\(path): not found", kind: "not_found", hint: nil) }
        guard r.code == 0, !r.timedOut, r.truncated != true, let raw = r.stdoutData,
              let data = compressed ? Gzip.inflate(raw) : raw,
              let rs = data.lastIndex(of: 0x1E) else {
            throw HCError.rpc(code: -32000, message: "Couldn't read \(path)", kind: "failed", hint: nil)
        }
        let trailer = String(decoding: data[data.index(after: rs)...], as: UTF8.self)
            .split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
        guard trailer.count == 2 else {
            throw HCError.rpc(code: -32000, message: "Couldn't read \(path)", kind: "failed", hint: nil)
        }
        let lines = trailer[0]
        // As hc: an offset past the last line is refused (offset 1 of an empty file is fine).
        if offset > lines, !(offset == 1 && lines == 0) {
            throw HCError.rpc(code: -32602, message: "offset \(offset): the file has \(lines) lines", kind: "invalid_params", hint: nil)
        }
        let text = String(decoding: data[..<rs], as: UTF8.self)
        return FileReadResult(first: offset, last: trailer[1], lines: lines, text: text)
    }
}
