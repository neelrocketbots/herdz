import Foundation
import Synchronization
import Testing
import UIKit
@testable import Herdie
@testable import HerdieCore

private func pngBlock(_ side: CGFloat) -> PastedImages.ImageBlock {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let data = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { ctx in
        UIColor.blue.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
    }
    return PastedImages.ImageBlock(mediaType: "image/png", data: data)
}

@MainActor @Test func loaderFetchesAMessageOnceForAllItsImages() async {
    let calls = Mutex(0)
    let loader = PastedImageLoader { _ in
        calls.withLock { $0 += 1 }
        return [pngBlock(400), pngBlock(10)]
    }
    let u = "0a1b2c3d-4e5f-6789-abcd-ef0123456789"
    async let a = loader.thumbnail(u, 0)
    async let b = loader.thumbnail(u, 1)
    let (ta, tb) = await (a, b)
    #expect(ta != nil && tb != nil)
    // Thumbnails are small; a small image isn't scaled up.
    #expect(max(ta!.size.width * ta!.scale, ta!.size.height * ta!.scale) <= PastedImageLoader.thumbnailPixels + 1)
    #expect(tb!.size.width * tb!.scale == 10)
    let full = await loader.image(u, 0)
    #expect(full?.size.width == 400)
    #expect(calls.withLock { $0 } == 1)
    #expect(await loader.thumbnail(u, 2) == nil)    // no third image
}

@MainActor @Test func loaderFailureGivesNilAndRetries() async {
    let calls = Mutex(0)
    let loader = PastedImageLoader { _ in
        calls.withLock { $0 += 1 }
        throw PastedImages.LoadError.unreadable
    }
    #expect(await loader.thumbnail("0a1b2c3d-4e5f-6789-abcd-ef0123456789", 0) == nil)
    #expect(await loader.image("0a1b2c3d-4e5f-6789-abcd-ef0123456789", 0) == nil)
    #expect(calls.withLock { $0 } == 2)
}

@MainActor @Test func undecodableImageGivesNil() async {
    let loader = PastedImageLoader { _ in [PastedImages.ImageBlock(mediaType: "image/png", data: Data("nope".utf8))] }
    #expect(await loader.thumbnail("0a1b2c3d-4e5f-6789-abcd-ef0123456789", 0) == nil)
}

@Test func thumbnailSizeFillsTheChipWithoutUpscaling() {
    #expect(PastedImageLoader.thumbnailSize(for: CGSize(width: 1000, height: 500)) == CGSize(width: 336, height: 168))
    #expect(PastedImageLoader.thumbnailSize(for: CGSize(width: 50, height: 80)) == CGSize(width: 50, height: 80))
}

@MainActor @Test func chatModelReadsPastedImagesFromTheSessionFile() async throws {
    let m = ChatPreviewData.model(blocked: false)
    await m.refresh()
    let loader = try #require(m.pastedImages)
    #expect(await loader.image(PreviewTranscriptSource.imageUUID, 0) != nil)
    guard case .user(_, let text, let count) = m.transcript.items.first(where: { $0.id == PreviewTranscriptSource.imageUUID }) else {
        Issue.record("no image message"); return
    }
    #expect(text == "like this")
    #expect(count == 1)
}

@MainActor @Test func failedThumbnailIsNotCachedAsAFullImage() async {
    let loader = PastedImageLoader(fetch: { _ in [pngBlock(400)] }, shrink: { _, _ in nil })
    let u = "0a1b2c3d-4e5f-6789-abcd-ef0123456789"
    let chip = await loader.thumbnail(u, 0)
    #expect(chip?.size.width == 400)            // the chip still shows the image
    #expect(loader.cachedThumbnailCount == 0)   // but the thumbnail cache doesn't hold it
    #expect(await loader.thumbnail(u, 0) != nil)
    #expect(loader.fetches == 1)                // served from the full-size cache
}
