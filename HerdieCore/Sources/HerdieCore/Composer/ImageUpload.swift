import Foundation

/// Which encodings to try, in order, so a picture fits the Mac upload limit. Pure: the app layer does the pixel work.
public enum ImageUploadPolicy {
    public static let maxBytes = 3 * 1024 * 1024
    public static let maxEdge = 2000
    public static let maxImages = 4

    public enum Format: String, Sendable { case png, jpeg }

    public struct Attempt: Equatable, Sendable {
        public var format: Format
        public var quality: Double
        public var maxEdge: Int
        public init(format: Format, quality: Double, maxEdge: Int) {
            self.format = format
            self.quality = quality
            self.maxEdge = maxEdge
        }
    }

    /// Fits inside `maxEdge` on the long side, keeps the aspect (truncating), never upscales.
    public static func scaledSize(width: Int, height: Int, maxEdge: Int) -> (width: Int, height: Int) {
        let long = max(width, height)
        guard long > maxEdge, long > 0 else { return (width, height) }
        let w = max(1, width * maxEdge / long)
        let h = max(1, height * maxEdge / long)
        return (w, h)
    }

    public static func attempts(width: Int, height: Int) -> [Attempt] {
        let long = max(width, height)
        var edges: [Int] = []
        for e in [2000, 1500, 1100, 800] {
            let capped = min(e, long)
            if !edges.contains(capped) { edges.append(capped) }
        }
        return edges.flatMap { e in
            [Attempt(format: .png, quality: 1, maxEdge: e),
             Attempt(format: .jpeg, quality: 0.85, maxEdge: e),
             Attempt(format: .jpeg, quality: 0.7, maxEdge: e)]
        }
    }

    public static func fit(width: Int, height: Int, encode: (Attempt) -> Data?) -> (data: Data, format: Format)? {
        for a in attempts(width: width, height: height) {
            if let d = encode(a), d.count <= maxBytes { return (d, a.format) }
        }
        return nil
    }

    public static func fileName(_ id: UUID, _ format: Format) -> String {
        "herdie-" + String(id.uuidString.lowercased().prefix(8)) + (format == .png ? ".png" : ".jpg")
    }
}

/// How image paths ride along in the text sent to Claude Code. Bare paths only: an `@path` opens
/// Claude's file menu, which eats Enter (Task 0 spike).
public enum AttachmentMessage {
    static func escaped(_ path: String) -> String { path.replacingOccurrences(of: " ", with: "\\ ") }

    public static func compose(text: String, paths: [String]) -> String {
        guard !paths.isEmpty else { return text }
        let joined = paths.map(escaped).joined(separator: " ")
        return text.isEmpty ? joined : text + "\n\n" + joined
    }

    /// True when a transcript record is this send, with paths and `[Image #n]` placeholders ignored.
    public static func matches(sent: String, paths: [String], record: String) -> Bool {
        normalize(sent, paths) == normalize(record, paths)
    }

    private static func normalize(_ s: String, _ paths: [String]) -> String {
        var out = s
        for p in paths {
            for form in [escaped(p), p] { out = out.replacingOccurrences(of: form, with: " ") }
        }
        out = out.replacingOccurrences(of: #"\[Image #\d+\]"#, with: " ", options: .regularExpression)
        return out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
