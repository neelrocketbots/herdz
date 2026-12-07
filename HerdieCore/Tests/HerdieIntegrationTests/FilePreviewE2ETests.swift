#if os(macOS)
import Foundation
import Testing
@testable import HerdieCore

/// File preview against the real local hc: text paging and line count through `file.read`, an image
/// through `machine.exec`. Scratch files live in `<repo>/.worktrees/_bench/plan3a-<uuid>/`, removed afterwards.
@Suite(.serialized, .enabled(if: integrationEnabled, "set HERDIE_INTEGRATION=1 with Herdr running"))
struct FilePreviewE2ETests {
    static let bench = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(".worktrees/_bench/plan3a-\(UUID().uuidString)")

    /// A 2×2 PNG (red, green / blue, white).
    static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEklEQVR4nGP4z8DAAMIM/4EAAB/uBfsL2WiLAAAAAElFTkSuQmCC")!

    @Test func textPagingLineCountAndImageFetch() async throws {
        let fm = FileManager.default
        try fm.createDirectory(at: Self.bench, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: Self.bench) }
        let text = Self.bench.appendingPathComponent("sample's file.txt")
        try (1...2_345).map { "line \($0)\n" }.joined().write(to: text, atomically: true, encoding: .utf8)
        let image = Self.bench.appendingPathComponent("dot.png")
        try Self.png.write(to: image)
        let big = Self.bench.appendingPathComponent("big.png")
        try Data(count: ImageFetcher.maxBytes + 1).write(to: big)

        let client = HCClient(channel: try ProcessHCChannel())
        await client.start()
        defer { Task { await client.close() } }
        let source = HCTranscriptSource(client: client)

        // Line count: offset 1, limit 0 is always valid.
        let count = try await source.read(path: text.path, offset: 1, limit: 0)
        #expect(count.lines == 2_345)

        let loader = FileTextLoader(source: source, path: text.path)
        let first = try await loader.open()
        #expect(first.lines.count == 2_000 && first.lines[0] == "line 1" && first.totalLines == 2_345)
        let all = try await loader.loadMore()
        #expect(all.lines.count == 2_345 && all.lines.last == "line 2345")
        let jumped = try await FileTextLoader(source: source, path: text.path).open(at: 2_300)
        #expect(jumped.firstLine == 2_200 && jumped.contains(line: 2_300))

        // file.read refuses binary files; the preview falls back to exec.
        await #expect(throws: FileFetchError.notText) {
            do { _ = try await source.read(path: image.path, offset: 1, limit: 0) } catch { throw FileFetchError.from(error) }
        }
        let fetcher = ImageFetcher(runner: HCCommandRunner(client: client))
        #expect(try await fetcher.fetch(image.path) == Self.png)
        #expect(try await fetcher.size(of: text.path) > 0)
        await #expect(throws: FileFetchError.tooLarge(bytes: ImageFetcher.maxBytes + 1)) { try await fetcher.fetch(big.path) }
        await #expect(throws: FileFetchError.notFound) { try await fetcher.fetch(Self.bench.appendingPathComponent("nope.png").path) }
        await #expect(throws: FileFetchError.notAFile) { try await fetcher.fetch(Self.bench.path) }
    }
}
#endif
