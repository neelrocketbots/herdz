import Foundation
import ImageIO
import UniformTypeIdentifiers
import HerdieCore

/// One picture ready to upload: encoded to fit the Mac limit, plus a small thumbnail for the strip.
struct ComposerAttachment: Identifiable, Equatable, Sendable {
    let id: UUID
    let data: Data
    let format: ImageUploadPolicy.Format
    let thumbnail: Data
    var name: String { ImageUploadPolicy.fileName(id, format) }
}

enum ImageAttachmentEncoder {
    enum Failure: Error { case unreadable, tooLarge }

    /// Decodes, resizes and encodes off the main actor. `.unreadable` when the data isn't an image,
    /// `.tooLarge` when no attempt fits the upload limit.
    static func make(from original: Data) async -> Result<ComposerAttachment, Failure> {
        await Task.detached(priority: .userInitiated) { encode(original) }.value
    }

    private static func encode(_ original: Data) -> Result<ComposerAttachment, Failure> {
        guard let src = CGImageSourceCreateWithData(original as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              var w = props[kCGImagePropertyPixelWidth] as? Int,
              var h = props[kCGImagePropertyPixelHeight] as? Int else { return .failure(.unreadable) }
        // Orientations 5-8 are rotated a quarter turn: the displayed width is the stored height.
        if let o = props[kCGImagePropertyOrientation] as? Int, (5...8).contains(o) { swap(&w, &h) }
        guard let fit = ImageUploadPolicy.fit(width: w, height: h, encode: { a in
            render(src, maxEdge: a.maxEdge, format: a.format, quality: a.quality)
        }) else { return .failure(.tooLarge) }
        guard let thumb = render(src, maxEdge: 160, format: .jpeg, quality: 0.7) else { return .failure(.unreadable) }
        return .success(ComposerAttachment(id: UUID(), data: fit.data, format: fit.format, thumbnail: thumb))
    }

    private static func render(_ src: CGImageSource, maxEdge: Int, format: ImageUploadPolicy.Format, quality: Double) -> Data? {
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let out = NSMutableData()
        let type = (format == .png ? UTType.png : UTType.jpeg).identifier as CFString
        guard let dest = CGImageDestinationCreateWithData(out, type, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}
