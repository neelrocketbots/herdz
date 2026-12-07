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
            HStack(spacing: 8) {
                if pasteboardHasImage && model.attachments.count < ImageUploadPolicy.maxImages {
                    PasteButton(supportedContentTypes: [.image]) { providers in
                        ImageLoading.add(providers, to: model)
                    }
                    .labelStyle(.iconOnly).buttonBorderShape(.circle)
                    .frame(minWidth: 44, minHeight: 44)
                }
                ForEach(model.attachments) { a in
                    thumbnail(a)
                }
            }
            .padding(.top, 8)   // room for the remove button above the thumbnail corner
        }
    }

    private func thumbnail(_ a: ComposerAttachment) -> some View {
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
        .overlay(alignment: .topTrailing) {
            Button { model.removeAttachment(a.id) } label: {
                Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.7)).font(.title3)
                    .frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .offset(x: 14, y: -14)
            .accessibilityLabel("Remove image")
        }
        .padding(.trailing, 8)
    }
}

enum ImageLoading {
    private struct Box: @unchecked Sendable { let provider: NSItemProvider }

    /// Loads each provider's picture and attaches it.
    @MainActor static func add(_ providers: [NSItemProvider], to model: ChatModel) {
        for box in providers.map(Box.init) {
            Task { if let d = await data(from: box.provider) { await model.addImage(d) } }
        }
    }

    /// The picture's bytes from a drop or paste provider.
    private static func data(from provider: NSItemProvider) async -> Data? {
        await withCheckedContinuation { c in
            _ = provider.loadDataRepresentation(for: .image) { data, _ in c.resume(returning: data) }
        }
    }
}
