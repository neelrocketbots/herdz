import SwiftUI
import UIKit
import UniformTypeIdentifiers
import HerdieCore

/// Pictures waiting to be sent, with a remove button on each, and a paste chip while the clipboard holds an image.
struct AttachmentStrip: View {
    @Bindable var model: ChatModel
    let pasteboardHasImage: Bool

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                if pasteboardHasImage && model.attachments.count < ImageUploadPolicy.maxImages {
                    PasteButton(supportedContentTypes: [.image]) { providers in
                        ImageLoading.add(providers, to: model)
                    }
                    .labelStyle(.iconOnly).buttonBorderShape(.circle)
                    .frame(minWidth: 44, minHeight: 44)
                    .padding(.top, 22).padding(.trailing, 8)
                }
                ForEach(Array(model.attachments.enumerated()), id: \.element.id) { index, a in
                    thumbnail(a, index: index)
                }
            }
        }
    }

    /// The remove button sits inside the cell (padding top and trailing), so the scroll view never clips it
    /// and it never overlaps the next thumbnail.
    private func thumbnail(_ a: ComposerAttachment, index: Int) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if let image = UIImage(data: a.thumbnail) {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Color.secondary.opacity(0.3)
                }
            }
            .frame(width: 56, height: 56)
            .clipShape(.rect(cornerRadius: 10))
            .accessibilityHidden(true)
            .padding(.top, 22).padding(.trailing, 22)
            Button { model.removeAttachment(a.id) } label: {
                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.7)).font(.title3)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove image \(index + 1) of \(model.attachments.count)")
        }
    }
}

enum ImageLoading {
    private struct Box: @unchecked Sendable { let provider: NSItemProvider }

    /// Loads each provider's picture and attaches it.
    /// One after another, so the limit is checked in order and encodes don't pile up.
    @MainActor static func add(_ providers: [NSItemProvider], to model: ChatModel) {
        let boxes = providers.map(Box.init)
        Task {
            for box in boxes {
                if let d = await data(from: box.provider) { await model.addImage(d) }
            }
        }
    }

    /// The picture's bytes from a drop or paste provider.
    private static func data(from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { c in
            _ = provider.loadDataRepresentation(for: .image) { data, _ in c.resume(returning: data) }
        }
    }
}
