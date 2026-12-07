import UIKit
import HerdieCore

/// Pasted images, fetched from the transcript when a bubble shows them and decoded off the main thread.
/// Keeps a few full images and more small thumbnails (least recently used go first); nothing else holds the bytes.
@MainActor
final class PastedImageLoader {
    typealias Fetch = @Sendable (String) async throws -> [PastedImages.ImageBlock]
    /// 56 pt at 3x.
    nonisolated static let thumbnailPixels: CGFloat = 168

    private struct Decoded: Sendable {
        let full: UIImage?
        let thumbnail: UIImage?
    }

    private let fetch: Fetch
    private var thumbnails: [String: UIImage] = [:]
    private var thumbnailOrder = RecentKeys<String>(capacity: 48)
    private var fulls: [String: UIImage] = [:]
    private var fullOrder = RecentKeys<String>(capacity: 8)
    private var inFlight: [String: Task<[Decoded]?, Never>] = [:]
    /// How many times a message was fetched (for tests).
    private(set) var fetches = 0

    typealias Shrink = @Sendable (UIImage, CGSize) async -> UIImage?
    private let shrink: Shrink
    /// Thumbnails held (for tests).
    var cachedThumbnailCount: Int { thumbnails.count }

    init(fetch: @escaping Fetch, shrink: @escaping Shrink = { await $0.byPreparingThumbnail(ofSize: $1) }) {
        self.fetch = fetch
        self.shrink = shrink
    }

    /// The message's `index`th image, downscaled for a chip. Nil when it can't be read or decoded.
    /// If downscaling failed, the full image (held by the full-size cache only, never the thumbnail one).
    func thumbnail(_ uuid: String, _ index: Int) async -> UIImage? {
        let key = Self.key(uuid, index)
        if let hit = thumbnails[key] { thumbnailOrder.touch(key); return hit }
        if let full = fulls[key] { fullOrder.touch(key); return full }
        guard let decoded = await load(uuid), decoded.indices.contains(index) else { return nil }
        return decoded[index].thumbnail ?? decoded[index].full
    }

    /// The message's `index`th image at full size, for the viewer.
    func image(_ uuid: String, _ index: Int) async -> UIImage? {
        let key = Self.key(uuid, index)
        if let hit = fulls[key] { fullOrder.touch(key); return hit }
        guard let decoded = await load(uuid), decoded.indices.contains(index) else { return nil }
        return decoded[index].full
    }

    private static func key(_ uuid: String, _ index: Int) -> String { "\(uuid)#\(index)" }

    /// One fetch per message at a time. A failure isn't remembered: the next ask tries again.
    private func load(_ uuid: String) async -> [Decoded]? {
        if let running = inFlight[uuid] { return await running.value }
        fetches += 1
        let fetch = fetch, shrink = shrink
        let task = Task.detached(priority: .userInitiated) { () -> [Decoded]? in
            guard let blocks = try? await fetch(uuid) else { return nil }
            var out: [Decoded] = []
            for block in blocks {
                guard let image = UIImage(data: block.data) else { out.append(Decoded(full: nil, thumbnail: nil)); continue }
                let thumb = await shrink(image, Self.thumbnailSize(for: image.size))
                out.append(Decoded(full: image, thumbnail: thumb))
            }
            return out
        }
        inFlight[uuid] = task
        let result = await task.value
        inFlight[uuid] = nil
        for (i, d) in (result ?? []).enumerated() {
            let key = Self.key(uuid, i)
            if let t = d.thumbnail {
                thumbnails[key] = t
                for old in thumbnailOrder.touch(key) { thumbnails[old] = nil }
            }
            if let f = d.full {
                fulls[key] = f
                for old in fullOrder.touch(key) { fulls[old] = nil }
            }
        }
        return result
    }

    /// Fills a `thumbnailPixels` square (the chip crops it); never upscales.
    nonisolated static func thumbnailSize(for size: CGSize) -> CGSize {
        let short = min(size.width, size.height)
        guard short > thumbnailPixels else { return size }
        let scale = thumbnailPixels / short
        return CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
    }
}
