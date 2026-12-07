#if DEBUG
import SwiftUI
import UIKit
import HerdieCore

/// In-memory files for `-herdiePreviewFile <code|jump|markdown|image|fallback>` and the chat preview.
enum FilePreviewData {
    static let swiftFile = (1...120).map { n -> String in
        switch n % 6 {
        case 0: "    // Step \(n): refresh the transcript"
        case 1: "func step\(n)(model: ChatModel) async {"
        case 2: "    let text = \"line \(n)\""
        case 3: "    guard !text.isEmpty else { return }"
        case 4: "    await model.refresh()"
        default: "}"
        }
    }.joined(separator: "\n") + "\n"

    static let readme = """
    # Herdie

    A **chat-first** iPhone app for [Herdr](https://herdr.dev). Open `Sources/Chat.swift:40` or [the notes](docs/notes.md).

    | Screen | Status |
    |---|---|
    | Chat | done |
    | Files | in progress |

    ```swift
    let model = ChatModel(terminalID: "t1")  // preview
    ```

    > Everything stays between the phone and the Mac.
    """ + "\n"

    static let notes = "# Notes\n\n- Back to [README](../README.md)\n"

    static let gradientPNG: Data = UIGraphicsImageRenderer(size: CGSize(width: 240, height: 160)).pngData { ctx in
        let colors = [UIColor.systemTeal.cgColor, UIColor.systemPurple.cgColor] as CFArray
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil)!
        ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 240, y: 160), options: [])
    }

    static let texts: [String: String] = [
        "/r/Sources/Chat.swift": swiftFile,
        "/r/README.md": readme,
        "/r/docs/notes.md": notes,
    ]
    static let binaries: [String: Data] = [
        "/r/assets/gradient.png": gradientPNG,
        "/r/build/app.zip": Data(count: 123_456),
    ]

    struct Source: TranscriptSource {
        func read(path: String, offset: Int, limit: Int?) async throws -> FileReadResult {
            if binaries[path] != nil { throw HCError.rpc(code: -32000, message: "\(path) is not UTF-8 text", kind: "not_text", hint: nil) }
            guard let text = texts[path] else { throw HCError.rpc(code: -32000, message: "no file \(path)", kind: "not_found", hint: nil) }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false).dropLast().map { String($0) + "\n" }
            guard offset >= 1, offset <= max(lines.count, 1) else {
                throw HCError.rpc(code: -32602, message: "offset \(offset): the file has \(lines.count) lines", kind: "invalid_params", hint: nil)
            }
            let end = limit.map { min(lines.count, offset - 1 + $0) } ?? lines.count
            let slice = offset <= end ? lines[(offset - 1)..<end].joined() : ""
            return FileReadResult(first: offset, last: max(offset - 1, end), lines: lines.count, text: slice)
        }
    }

    struct Runner: CommandRunner {
        func run(_ line: String, timeout: Int) async throws -> ExecResult {
            guard let (path, data) = binaries.first(where: { line.contains(ShellQuote.single($0.key)) }) else {
                return ExecResult(code: 3, stdout: Data())
            }
            _ = path
            if line.hasPrefix("[ -e") { return ExecResult(code: 0, stdout: Data("\(data.count)\n".utf8)) }
            let skip = line.split(separator: " ").first { $0.hasPrefix("skip=") }.flatMap { Int($0.dropFirst(5)) } ?? 0
            let start = min(data.count, skip * ImageFetcher.chunkBytes)
            return ExecResult(code: 0, stdout: data[start..<min(data.count, start + ImageFetcher.chunkBytes)])
        }
    }

    static let deps = FilePreviewDeps(source: Source(), runner: Runner())

    @MainActor static func model(_ mode: String) -> FilePreviewModel {
        let ref = switch mode {
        case "markdown": FileRef(path: "README.md")
        case "image": FileRef(path: "assets/gradient.png")
        case "fallback": FileRef(path: "build/app.zip")
        case "jump": FileRef(path: "Sources/Chat.swift", line: 80)
        default: FileRef(path: "Sources/Chat.swift")
        }
        return FilePreviewModel(ref: ref, cwd: "/r", home: "/Users/me", deps: deps)
    }
}

struct FilePreviewDebugScreen: View {
    let mode: String
    var body: some View { NavigationStack { FilePreviewScreen(model: FilePreviewData.model(mode)) } }
}

#Preview("Code") { FilePreviewDebugScreen(mode: "jump").environment(Preferences()).preferredColorScheme(.dark) }
#Preview("Markdown") { FilePreviewDebugScreen(mode: "markdown").environment(Preferences()).preferredColorScheme(.dark) }
#endif
