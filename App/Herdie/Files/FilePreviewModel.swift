import Foundation
import Observation
import UIKit
import HerdieCore

struct FilePreviewDeps: Sendable {
    var source: any TranscriptSource
    var runner: any CommandRunner
}

/// One file shown in the preview: text with paging and jumps, rendered markdown, an image, or a fallback card.
@MainActor @Observable
final class FilePreviewModel {
    enum Content: Equatable {
        case loading
        case lines(TextWindow)
        case image(Data)
        case unsupported(size: Int?)
        case failed(String)
    }

    struct ScrollTarget: Equatable {
        let line: Int
        let token = UUID()     // a new jump to the same line scrolls again
    }

    /// Absolute path on the Mac.
    let path: String
    let kind: FileKind
    private(set) var content: Content = .loading
    /// The jumped-to line, marked in the code view.
    private(set) var markedLine: Int?
    private(set) var scrollTarget: ScrollTarget?
    /// Coloured lines for the current window, same order as `TextWindow.lines`.
    private(set) var highlighted: [AttributedString] = []
    private(set) var isPaging = false
    private(set) var pagingError: String?
    /// Markdown files: show the source with line numbers instead of the rendered page.
    var showSource: Bool

    @ObservationIgnored private var blockStateAtEnd = false
    @ObservationIgnored private let requestedLine: Int?
    @ObservationIgnored private let home: String
    @ObservationIgnored private let deps: FilePreviewDeps
    @ObservationIgnored private let loader: FileTextLoader
    @ObservationIgnored private let fetcher: ImageFetcher

    init(ref: FileRef, cwd: String, home: String, deps: FilePreviewDeps) {
        path = FilePaths.resolve(ref.path, cwd: cwd, home: home)
        kind = FileKind.of(path: path)
        requestedLine = ref.line
        showSource = kind == .markdown && ref.line != nil
        self.home = home
        self.deps = deps
        loader = FileTextLoader(source: deps.source, path: path)
        fetcher = ImageFetcher(runner: deps.runner)
    }

    var name: String { (path as NSString).lastPathComponent }
    var hasLines: Bool { if case .lines = content { true } else { false } }
    /// Go-to-line applies to the code view only.
    var canJump: Bool { hasLines && (kind == .text || showSource) }

    /// A preview for a link inside this file: relative paths start at this file's folder.
    func model(for ref: FileRef) -> FilePreviewModel {
        FilePreviewModel(ref: ref, cwd: FilePaths.directory(of: path), home: home, deps: deps)
    }

    func load() async {
        switch kind {
        case .image: await loadImage()
        case .text, .markdown: await loadText()
        }
    }

    func loadMore() async {
        guard !isPaging, case .lines(let w) = content, w.hasMore else { return }
        await page { try await $0.loadMore() }
    }

    func loadEarlier() async {
        guard !isPaging, case .lines(let w) = content, w.hasEarlier else { return }
        await page { try await $0.loadEarlier() }
    }

    func jump(to line: Int) async {
        guard !isPaging, hasLines else { return }
        await page { try await $0.reveal(line: line) }
        if case .lines(let w) = content, w.contains(line: line) { mark(line) } else { markedLine = nil }
    }

    private func page(_ op: @Sendable (FileTextLoader) async throws -> TextWindow) async {
        isPaging = true
        defer { isPaging = false }
        do {
            show(try await op(loader))
            pagingError = nil
        } catch is CancellationError {
        } catch {
            pagingError = (FileFetchError.from(error) as? FileFetchError)?.message ?? "Couldn't load more lines."
        }
    }

    private func loadText() async {
        do {
            let w = try await loader.open(at: requestedLine)
            show(w)
            if let line = requestedLine, w.contains(line: line) { mark(line) }
        } catch is CancellationError {
        } catch {
            switch FileFetchError.from(error) {
            case FileFetchError.notText: content = .unsupported(size: try? await fetcher.size(of: path))
            case let e as FileFetchError: content = .failed(e.message)
            default: break
            }
        }
    }

    private func loadImage() async {
        do {
            let data = try await fetcher.fetch(path)
            content = UIImage(data: data) == nil ? .unsupported(size: data.count) : .image(data)
        } catch is CancellationError {
        } catch FileFetchError.tooLarge(let bytes) {
            content = .unsupported(size: bytes)
        } catch {
            content = .failed((FileFetchError.from(error) as? FileFetchError)?.message ?? "Couldn't load this file.")
        }
    }

    /// Colours the window. Pages appended below carry the block-comment state forward from the
    /// previous page; any other change (prepend, new window) re-highlights from the window's top.
    private func show(_ w: TextWindow) {
        let language = SyntaxLanguage.forPath(path)
        var from = 0
        var inBlock = false
        if case .lines(let old) = content, old.firstLine == w.firstLine, w.lines.count >= old.lines.count,
           highlighted.count == old.lines.count, Array(w.lines.prefix(old.lines.count)) == old.lines {
            from = old.lines.count
            inBlock = blockStateAtEnd
        } else {
            highlighted = []
        }
        for line in w.lines[from...] {
            highlighted.append(SyntaxStyle.attributed(SyntaxHighlighter.tokens(line, language, inBlockComment: &inBlock)))
        }
        blockStateAtEnd = inBlock
        content = .lines(w)
    }

    private func mark(_ line: Int) {
        markedLine = line
        scrollTarget = ScrollTarget(line: line)
    }
}
