import Foundation
import Testing
import UIKit
@testable import Herdie
@testable import HerdieCore

private let png = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { ctx in
    UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
}

@MainActor private func model(_ ref: FileRef, text: [String: String] = [:], binary: [String: Data] = [:]) -> FilePreviewModel {
    let src = MemorySource()
    for (p, t) in text { src.set(p, t) }
    let runner = FakeRunner()
    for (p, d) in binary { runner.set(p, d) }
    let deps = FilePreviewDeps(source: BinaryAwareSource(text: src, binary: Set(binary.keys)), runner: runner)
    return FilePreviewModel(ref: ref, cwd: "/r", home: "/Users/me", deps: deps)
}

private func numbered(_ n: Int) -> String { (1...n).map { "let v\($0) = \($0)\n" }.joined() }

@MainActor @Test func relativeCodeFileOpensWithColours() async {
    let m = model(FileRef(path: "src/a.swift"), text: ["/r/src/a.swift": numbered(2_500)])
    #expect(m.path == "/r/src/a.swift")
    #expect(m.kind == .text)
    await m.load()
    guard case .lines(let w) = m.content else { Issue.record("not lines: \(m.content)"); return }
    #expect(w.lines.count == 2_000 && w.hasMore)
    #expect(m.highlighted.count == 2_000)
    #expect(m.markedLine == nil)
    await m.loadMore()
    guard case .lines(let all) = m.content else { return }
    #expect(all.lines.count == 2_500)
}

@MainActor @Test func pathLineRefMarksAndScrollsToTheLine() async {
    let m = model(FileRef(path: "~/notes/a.swift", line: 2_300), text: ["/Users/me/notes/a.swift": numbered(3_000)])
    await m.load()
    #expect(m.markedLine == 2_300)
    #expect(m.scrollTarget?.line == 2_300)
    await m.jump(to: 10)
    #expect(m.markedLine == 10)
    guard case .lines(let w) = m.content else { return }
    #expect(w.contains(line: 10))
}

@MainActor @Test func jumpPastTheEndMarksNothing() async {
    let m = model(FileRef(path: "a.txt", line: 500), text: ["/r/a.txt": numbered(20)])
    await m.load()
    guard case .lines(let w) = m.content else { Issue.record("not lines"); return }
    #expect(w.lines.count == 20)
    #expect(m.markedLine == nil)
    await m.jump(to: 999)
    #expect(m.markedLine == nil)
}

@MainActor @Test func markdownWithLineOpensInSource() async {
    #expect(model(FileRef(path: "README.md")).showSource == false)
    #expect(model(FileRef(path: "README.md", line: 3)).showSource == true)
    #expect(model(FileRef(path: "README.md")).kind == .markdown)
}

@MainActor @Test func imageLoadsThroughExec() async {
    let m = model(FileRef(path: "/r/shot.png"), binary: ["/r/shot.png": png])
    await m.load()
    guard case .image(let image) = m.content else { Issue.record("not image: \(m.content)"); return }
    #expect(image.cgImage != nil && image.size.width > 0)
}

@MainActor @Test func binaryTextFileFallsBackWithSize() async {
    let m = model(FileRef(path: "build/app.zip"), binary: ["/r/build/app.zip": Data(count: 1_234)])
    await m.load()
    #expect(m.content == .unsupported(size: 1_234))
}

@MainActor @Test func undecodableOrHugeImageFallsBack() async {
    let junk = model(FileRef(path: "x.png"), binary: ["/r/x.png": Data("not an image".utf8)])
    await junk.load()
    #expect(junk.content == .unsupported(size: 12))
    let huge = model(FileRef(path: "big.png"), binary: ["/r/big.png": Data(count: ImageFetcher.maxBytes + 1)])
    await huge.load()
    #expect(huge.content == .unsupported(size: ImageFetcher.maxBytes + 1))
}

@MainActor @Test func missingFileSaysSo() async {
    let m = model(FileRef(path: "gone.swift"))
    await m.load()
    #expect(m.content == .failed("File not found."))
}

@MainActor @Test func linksInsideAFileResolveFromItsFolder() {
    let m = model(FileRef(path: "docs/guide.md"))
    #expect(m.model(for: FileRef(path: "../src/a.swift")).path == "/r/src/a.swift")
    #expect(m.model(for: FileRef(path: "/abs/b.md")).path == "/abs/b.md")
}

@MainActor @Test func blockCommentCarriesAcrossTwoAppendedPages() async {
    var lines = (1...6_000).map { "let v\($0) = \($0)" }
    lines[0] = "/* start"
    lines[4_499] = "end */"
    let m = model(FileRef(path: "a.swift"), text: ["/r/a.swift": lines.joined(separator: "\n") + "\n"])
    await m.load()
    await m.loadMore()
    await m.loadMore()
    #expect(m.highlighted.count == 6_000)
    func isComment(_ i: Int) -> Bool { m.highlighted[i].runs.allSatisfy { $0.foregroundColor == TerminalTheme.herdie.color(.comment) } }
    #expect(isComment(2_500))     // page 2, inside the block
    #expect(isComment(4_200))     // page 3, still inside
    #expect(!isComment(4_600))    // after the close
}

@MainActor @Test func overlongLinesStayPlain() async {
    let long = "let s = \"" + String(repeating: "x", count: 2_500) + "\""
    let m = model(FileRef(path: "a.swift"), text: ["/r/a.swift": long + "\nlet a = 1\n"])
    await m.load()
    #expect(m.highlighted[0].runs.count == 1)
    #expect(m.highlighted[1].runs.count > 1)
}

@MainActor @Test func overlongLinesAreCappedForDisplayButKeptWhole() async {
    let cap = FilePreviewModel.maxDisplayedLine
    let long = String(repeating: "x", count: cap * 50)
    #expect(FilePreviewModel.displayed("short") == "short")
    #expect(FilePreviewModel.displayed(String(repeating: "y", count: cap)).count == cap)
    #expect(FilePreviewModel.displayed(long) == String(repeating: "x", count: cap) + "\u{2026}")
    let m = model(FileRef(path: "a.js"), text: ["/r/a.js": long + "\nlet a = 1\n"])
    await m.load()
    #expect(String(m.highlighted[0].characters).count == cap + 1)
    guard case .lines(let w) = m.content else { Issue.record("not lines"); return }
    #expect(w.lines[0] == long)      // search and copy still see everything
}

/// Answers the project search with fixed paths; everything else as `FakeRunner`.
private final class SearchingRunner: CommandRunner, Sendable {
    let found: String
    let base = FakeRunner()
    init(found: String) { self.found = found }
    func run(_ line: String, timeout: Int) async throws -> ExecResult {
        if line.contains("find \"$1\"") { return ExecResult(code: 0, stdout: Data(found.utf8)) }
        return try await base.run(line, timeout: timeout)
    }
}

@MainActor @Test func aRelativeLinkNotInTheFolderOpensTheOneMatchInTheProject() async {
    let src = MemorySource()
    src.set("/r/Scripts/release.sh", "echo hi\n")
    let m = FilePreviewModel(ref: FileRef(path: "release.sh"), cwd: "/r", home: "/Users/me",
                             deps: FilePreviewDeps(source: src, runner: SearchingRunner(found: "/r/Scripts/release.sh\n")))
    await m.load()
    #expect(m.path == "/r/Scripts/release.sh")
    guard case .lines(let w) = m.content else { Issue.record("not lines: \(m.content)"); return }
    #expect(w.lines == ["echo hi"])
}

@MainActor @Test func severalMatchesStillSayNotFound() async {
    let m = FilePreviewModel(ref: FileRef(path: "release.sh"), cwd: "/r", home: "/Users/me",
                             deps: FilePreviewDeps(source: MemorySource(), runner: SearchingRunner(found: "/r/a/release.sh\n/r/b/release.sh\n")))
    await m.load()
    #expect(m.path == "/r/release.sh")
    #expect(m.content == .failed("File not found."))
}
