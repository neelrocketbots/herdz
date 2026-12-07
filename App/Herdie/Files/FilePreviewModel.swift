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
        case image(UIImage)
        case unsupported(size: Int?)
        case failed(String)
    }

    struct ScrollTarget: Equatable {
        let line: Int
        let token = UUID()     // a new jump to the same line scrolls again
    }

    /// Absolute path on the Mac. Moves once if the link's file wasn't where it pointed but is elsewhere in the project.
    private(set) var path: String
    let kind: FileKind
    private(set) var content: Content = .loading
    /// The jumped-to line, marked in the code view.
    private(set) var markedLine: Int?
    private(set) var scrollTarget: ScrollTarget?
    /// Coloured lines for the current window, same order as `TextWindow.lines`.
    private(set) var highlighted: [AttributedString] = []
    private(set) var theme: TerminalTheme = .herdie
    private(set) var isPaging = false
    private(set) var pagingError: String?
    /// Markdown files: show the source with line numbers instead of the rendered page.
    var showSource: Bool

    @ObservationIgnored private var blockStateAtEnd = false
    /// The lines `highlighted` was computed from, to tell an append from a replaced window.
    @ObservationIgnored private var highlightedSource: [String] = []
    @ObservationIgnored private var highlightGeneration = 0
    @ObservationIgnored private var pendingJump: Int?
    @ObservationIgnored private var pagingTask: Task<Void, Never>?
    @ObservationIgnored private var lastPaging = Paging.more
    private enum Paging { case more, earlier }
    /// Longer lines are drawn plain: tokenizing them costs more than the colour is worth.
    nonisolated static let maxHighlightedLine = 2_000
    /// Longest line shown (and read by VoiceOver); the model keeps the full text for search and copy.
    nonisolated static let maxDisplayedLine = 2_000

    /// `line` cut to `maxDisplayedLine` characters with an ellipsis. Minified files have megabyte lines.
    nonisolated static func displayed(_ line: String) -> String {
        guard line.utf16.count > maxDisplayedLine else { return line }
        return String(line.prefix(maxDisplayedLine)) + "\u{2026}"
    }
    nonisolated static let maxImagePixels = 4_096
    @ObservationIgnored private let requestedLine: Int?
    @ObservationIgnored private let home: String
    @ObservationIgnored private let deps: FilePreviewDeps
    @ObservationIgnored private var loader: FileTextLoader
    /// The link as written and the folder it was relative to, to search for it when it isn't there.
    @ObservationIgnored private let written: String
    @ObservationIgnored private let searchRoot: String
    @ObservationIgnored private var notFound = false
    @ObservationIgnored private let fetcher: ImageFetcher

    init(ref: FileRef, cwd: String, home: String, deps: FilePreviewDeps) {
        let resolved = FilePaths.resolve(ref.path, cwd: cwd, home: home)
        path = resolved
        kind = FileKind.of(path: resolved)
        requestedLine = ref.line
        showSource = kind == .markdown && ref.line != nil
        self.home = home
        self.deps = deps
        loader = FileTextLoader(source: deps.source, path: resolved)
        fetcher = ImageFetcher(runner: deps.runner)
        written = ref.path
        searchRoot = cwd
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
        await loadOnce()
        // A relative link that isn't under the agent's folder (`release.sh` for `Scripts/release.sh`):
        // open the one file in the project whose path ends the same way.
        guard notFound, let found = await FileFinder.find(written, under: searchRoot, runner: deps.runner),
              found != path, !Task.isCancelled else { return }
        path = found
        loader = FileTextLoader(source: deps.source, path: found)
        content = .loading
        await loadOnce()
    }

    private func loadOnce() async {
        notFound = false
        switch kind {
        case .image: await loadImage()
        case .text, .markdown: await loadText()
        }
    }

    func loadMore() async {
        guard !isPaging, case .lines(let w) = content, w.hasMore else { return }
        lastPaging = .more
        await page { try await $0.loadMore() }
        await drainJump()
    }

    func loadEarlier() async {
        guard !isPaging, case .lines(let w) = content, w.hasEarlier else { return }
        lastPaging = .earlier
        await page { try await $0.loadEarlier() }
        await drainJump()
    }

    /// Fire-and-forget paging from the view; cancelled by `stopPaging()` when the view goes away.
    func startMore() { startPaging { await $0.loadMore() } }
    func startEarlier() { startPaging { await $0.loadEarlier() } }
    func retryPaging() {
        switch lastPaging {
        case .more: startMore()
        case .earlier: startEarlier()
        }
    }

    func stopPaging() {
        pagingTask?.cancel()
        pagingTask = nil
        pendingJump = nil
    }

    private func startPaging(_ op: @escaping @MainActor (FilePreviewModel) async -> Void) {
        guard pagingTask == nil else { return }
        pagingTask = Task { [weak self] in
            guard let self else { return }
            await op(self)
            pagingTask = nil
        }
    }

    /// A jump asked for while a page is loading waits for it, then runs.
    func jump(to line: Int) async {
        guard hasLines else { return }
        if isPaging { pendingJump = line; return }
        await page { try await $0.reveal(line: line) }
        if case .lines(let w) = content, w.contains(line: line) { mark(line) } else { markedLine = nil }
        await drainJump()
    }

    private func drainJump() async {
        guard let line = pendingJump, !isPaging else { return }
        pendingJump = nil
        await jump(to: line)
    }

    private func page(_ op: @Sendable (FileTextLoader) async throws -> TextWindow) async {
        isPaging = true
        defer { isPaging = false }
        do {
            let w = try await op(loader)
            if Task.isCancelled { return }
            await show(w)
            pagingError = nil
        } catch is CancellationError {
        } catch {
            pagingError = (FileFetchError.from(error) as? FileFetchError)?.message ?? "Couldn't load more lines."
        }
    }

    private func loadText() async {
        isPaging = true
        defer { isPaging = false }
        do {
            let w = try await loader.open(at: requestedLine)
            await show(w)
            if let line = requestedLine, w.contains(line: line) { mark(line) }
        } catch is CancellationError {
        } catch {
            if case FileFetchError.notFound = FileFetchError.from(error) { notFound = true }
            switch FileFetchError.from(error) {
            case FileFetchError.notText: content = .unsupported(size: try? await fetcher.size(of: path))
            case let e as FileFetchError: content = .failed(e.message)
            default: content = .failed("Couldn't load this file.")
            }
        }
        await drainJump()
    }

    private func loadImage() async {
        do {
            let data = try await fetcher.fetch(path)
            let image = await Task.detached(priority: .userInitiated) { Self.downsample(data) }.value
            content = image.map { .image($0) } ?? .unsupported(size: data.count)
        } catch is CancellationError {
        } catch FileFetchError.tooLarge(let bytes) {
            content = .unsupported(size: bytes)
        } catch {
            if case FileFetchError.notFound = FileFetchError.from(error) { notFound = true }
            content = .failed((FileFetchError.from(error) as? FileFetchError)?.message ?? "Couldn't load this file.")
        }
    }

    /// Decodes once at no more than 4096 px on the long side; nil when the data isn't an image.
    nonisolated static func downsample(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxImagePixels,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// Shows the window at once, then colours it off the main actor. Pages appended below carry the
    /// block-comment state forward; any other change re-highlights from the window's top.
    private func show(_ w: TextWindow) async {
        content = .lines(w)
        let language = SyntaxLanguage.forPath(path)
        let appended = highlightedSource.count <= w.lines.count && highlighted.count == highlightedSource.count
            && Array(w.lines.prefix(highlightedSource.count)) == highlightedSource
        let from = appended ? highlightedSource.count : 0
        let startBlock = appended ? blockStateAtEnd : false
        let theme = self.theme
        let base = appended ? highlighted : []
        let newLines = Array(w.lines[from...])
        highlightGeneration += 1
        let generation = highlightGeneration
        let (coloured, endBlock) = await Task.detached(priority: .userInitiated) {
            Self.colour(newLines, language, startingInBlock: startBlock, theme: theme)
        }.value
        guard generation == highlightGeneration else { return }    // a newer window superseded this one
        highlighted = base + coloured
        highlightedSource = w.lines
        blockStateAtEnd = endBlock
    }

    nonisolated static func colour(_ lines: [String], _ language: SyntaxLanguage, startingInBlock: Bool, theme: TerminalTheme = .herdie) -> ([AttributedString], Bool) {
        var inBlock = startingInBlock
        var out: [AttributedString] = []
        out.reserveCapacity(lines.count)
        for line in lines {
            if line.utf16.count > maxHighlightedLine {
                out.append(AttributedString(displayed(line)))
            } else {
                out.append(theme.attributed(SyntaxHighlighter.tokens(line, language, inBlockComment: &inBlock)))
            }
        }
        return (out, inBlock)
    }

    /// Colours code with `theme`; a window already showing is coloured again.
    func apply(theme new: TerminalTheme) async {
        guard new != theme else { return }
        theme = new
        guard case .lines(let w) = content else { return }
        highlighted = []; highlightedSource = []; blockStateAtEnd = false
        await show(w)
    }

    private func mark(_ line: Int) {
        markedLine = line
        scrollTarget = ScrollTarget(line: line)
    }
}
