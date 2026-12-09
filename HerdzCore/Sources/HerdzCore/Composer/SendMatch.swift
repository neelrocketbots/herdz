/// Whether a transcript record is a send from this phone. The record is not always the text typed: a `!` shell
/// command is recorded as its `<bash-input>` (shown `! cmd`), a slash command as its name and args, and the
/// parser cuts long text at `TranscriptParser.previewLimit`. A send that never matches goes stale and offers
/// Retry, which would run a delivered command a second time.
public enum SendMatch {
    /// The send as its record reads: `! cmd` for a shell command, whitespace collapsed for a slash command.
    public static func recordForm(_ sent: String) -> String {
        let t = sent.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("!") {
            return "! " + t.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if t.hasPrefix("/") { return collapsed(t) }
        return sent
    }

    /// The record is exactly this send (as recorded). With image paths: paths and `[Image #n]` aside.
    public static func exact(sent: String, paths: [String] = [], record: String) -> Bool {
        if !paths.isEmpty { return AttachmentMessage.matches(sent: sent, paths: paths, record: record) }
        let want = recordForm(sent)
        if record == want || record == TranscriptParser.preview(want) { return true }
        // Commands: their record collapses whitespace (`commandLine` trims, `<bash-input>` is trimmed).
        return (want.hasPrefix("! ") || want.hasPrefix("/")) && collapsed(record) == collapsed(want)
    }

    /// A record the parser cut (`… N more characters`): its kept text, else nil.
    static func cutBody(_ record: String) -> String? {
        guard let r = record.range(of: #"\n… \d+ more characters$"#, options: .regularExpression) else { return nil }
        return String(record[..<r.lowerBound])
    }

    static func collapsed(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
