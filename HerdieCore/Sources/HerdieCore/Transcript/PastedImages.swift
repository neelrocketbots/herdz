import Foundation

/// Images pasted into a user message. The transcript keeps them inline as base64 `image` blocks, so Herdie
/// never holds them in `ChatItem`s, snapshots or the cache: a bubble reads its one record again when shown.
public enum PastedImages {
    public struct ImageBlock: Equatable, Sendable {
        public var mediaType: String
        public var data: Data
        public init(mediaType: String, data: Data) { self.mediaType = mediaType; self.data = data }
    }

    public enum LoadError: Error, Equatable, Sendable {
        /// The message id isn't a uuid, so it can't be looked up.
        case badID
        /// Not found, cut at hc's output cap, timed out, or not this message's images.
        case unreadable
    }

    /// A Claude Code record uuid: 36 hex digits and hyphens. Anything else never reaches a command line.
    public static func isUUID(_ s: String) -> Bool {
        s.utf8.count == 36 && s.utf8.allSatisfy { $0 == UInt8(ascii: "-") || ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 70) || ($0 >= 97 && $0 <= 102) }
    }

    /// The base64 `image` blocks of the record on `line`, in order. Empty when the line doesn't parse, belongs to
    /// another record, or any block's data doesn't decode (a partial list would put images on the wrong chips).
    public static func blocks(line: String, uuid: String) -> [ImageBlock] {
        guard !line.isEmpty, let record = try? JSONValue(parsing: line), record["uuid"]?.stringValue == uuid,
              let content = record["message"]?["content"]?.arrayValue else { return [] }
        var out: [ImageBlock] = []
        for block in content where block["type"]?.stringValue == "image" && isBase64(block) {
            guard let source = block["source"], let media = source["media_type"]?.stringValue, let b64 = source["data"]?.stringValue,
                  let data = Data(base64Encoded: b64), !data.isEmpty else { return [] }
            out.append(ImageBlock(mediaType: media, data: data))
        }
        return out
    }

    /// An `image` content block whose source is inline base64 (the only kind a chip can show).
    static func isBase64(_ block: JSONValue) -> Bool { block["source"]?["type"]?.stringValue == "base64" }

    /// The text without Claude Code's `[Image #N]` markers (the bubble shows the images instead).
    public static func stripPlaceholders(_ text: String) -> String {
        guard text.contains("[Image #") else { return text }
        return text.replacing(/(?m)^\[Image #\d+\][ \t]*|[ \t]*\[Image #\d+\]/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Finds the record's line: `grep -m1 -F` for its exact `"uuid":"…"` key. `machine.exec` runs a shell line,
    /// so both words are single-quoted, and the uuid was checked to be hex and hyphens only.
    static func grepLine(uuid: String, path: String) -> String {
        "grep -m1 -F -- \(ShellQuote.single(#""uuid":"\#(uuid)""#)) \(ShellQuote.single(path))"
    }
}

/// Reads one user record's images from the transcript on the Mac.
public struct PastedImageFetcher: Sendable {
    let runner: any CommandRunner
    public init(runner: any CommandRunner) { self.runner = runner }

    public func blocks(uuid: String, path: String) async throws -> [PastedImages.ImageBlock] {
        guard PastedImages.isUUID(uuid) else { throw PastedImages.LoadError.badID }
        let r = try await runner.run(PastedImages.grepLine(uuid: uuid, path: path), timeout: 30)
        guard r.code == 0, !r.timedOut, r.truncated != true, let data = r.stdoutData else { throw PastedImages.LoadError.unreadable }
        let line = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines)
        let blocks = PastedImages.blocks(line: line, uuid: uuid)
        guard !blocks.isEmpty else { throw PastedImages.LoadError.unreadable }
        return blocks
    }
}
