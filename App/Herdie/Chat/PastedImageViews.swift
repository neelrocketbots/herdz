import SwiftUI
import HerdieCore

extension EnvironmentValues {
    /// Loads the images pasted into user messages; nil where the Mac can't be asked (chips then show as unreadable).
    @Entry var pastedImages: PastedImageLoader? = nil
}

/// A user message's images as 56 pt thumbnails, in a row that scrolls when it doesn't fit.
struct PastedImageStrip: View {
    let uuid: String
    let count: Int
    var body: some View {
        ViewThatFits(in: .horizontal) {
            chips
            ScrollView(.horizontal, showsIndicators: false) { chips }.defaultScrollAnchor(.trailing)
        }
    }
    private var chips: some View {
        HStack(spacing: 6) {
            ForEach(0..<count, id: \.self) { PastedImageChip(uuid: uuid, index: $0, count: count) }
        }
    }
}

/// One thumbnail. Tap: the full-screen viewer, or another try when it couldn't load.
struct PastedImageChip: View {
    let uuid: String
    let index: Int
    let count: Int
    @Environment(\.pastedImages) private var loader
    @State private var state = LoadState.loading
    @State private var attempt = 0
    @State private var viewing = false

    enum LoadState { case loading, ready(UIImage), failed }

    var body: some View {
        Button {
            if case .failed = state { attempt += 1 } else { viewing = true }
        } label: {
            content
                .frame(width: 56, height: 56)
                .clipShape(.rect(cornerRadius: 12))
                .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Image \(index + 1) of \(count)")
        .accessibilityValue(spokenState)
        .task(id: attempt) {
            if case .ready = state { return }
            state = .loading
            let thumb = await loader?.thumbnail(uuid, index)
            guard !Task.isCancelled else { return }
            state = thumb.map(LoadState.ready) ?? .failed
        }
        .fullScreenCover(isPresented: $viewing) {
            PastedImageViewer(uuid: uuid, index: index, count: count, placeholder: readyThumbnail, loader: loader)
        }
    }

    private var readyThumbnail: UIImage? { if case .ready(let t) = state { t } else { nil } }

    private var spokenState: String {
        switch state {
        case .loading: "Loading"
        case .ready: ""
        case .failed: "Can't load. Tap to retry."
        }
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .ready(let image):
            Image(uiImage: image).resizable().scaledToFill()
        case .loading:
            ZStack {
                Color.secondary.opacity(0.2)
                Image(systemName: "photo").font(.title3).foregroundStyle(.secondary)
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(4)
            }
        case .failed:
            ZStack {
                Color.secondary.opacity(0.2)
                Image(systemName: "photo.badge.exclamationmark").font(.title3).foregroundStyle(.secondary)
            }
        }
    }
}

/// Full screen, on black: pinch to zoom, drag when zoomed, double tap toggles fit and 2x. Share and close on top.
struct PastedImageViewer: View {
    let uuid: String
    let index: Int
    let count: Int
    let placeholder: UIImage?
    let loader: PastedImageLoader?
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var failed = false
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let shown = image ?? placeholder {
                Image(uiImage: shown)
                    .resizable().scaledToFit()
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(MagnifyGesture()
                        .onChanged { scale = min(6, max(1, baseScale * $0.magnification)) }
                        .onEnded { _ in
                            baseScale = scale
                            if scale == 1 { offset = .zero; baseOffset = .zero }
                        })
                    .simultaneousGesture(DragGesture()
                        .onChanged { v in
                            guard scale > 1 else { return }
                            offset = CGSize(width: baseOffset.width + v.translation.width, height: baseOffset.height + v.translation.height)
                        }
                        .onEnded { _ in baseOffset = offset })
                    .onTapGesture(count: 2) {
                        withAnimation(.snappy) {
                            scale = scale > 1 ? 1 : 2
                            baseScale = scale
                            offset = .zero; baseOffset = .zero
                        }
                    }
                    .accessibilityLabel("Image \(index + 1) of \(count)")
                    .accessibilityAddTraits(.isImage)
                    .accessibilityAction(named: scale > 1 ? "Fit" : "Zoom") {
                        scale = scale > 1 ? 1 : 2; baseScale = scale; offset = .zero; baseOffset = .zero
                    }
            }
            if image == nil {
                if failed {
                    Image(systemName: "photo.badge.exclamationmark").font(.largeTitle).foregroundStyle(.white.opacity(0.7))
                        .accessibilityLabel("Can't load image")
                } else {
                    ProgressView().tint(.white).controlSize(.large).accessibilityLabel("Loading")
                }
            }
        }
        .overlay(alignment: .top) {
            HStack {
                Button { dismiss() } label: { circleIcon("xmark") }
                    .accessibilityLabel("Close")
                Spacer()
                if let image {
                    let shared = Image(uiImage: image)
                    ShareLink(item: shared, preview: SharePreview("Image \(index + 1)", image: shared)) { circleIcon("square.and.arrow.up") }
                        .accessibilityLabel("Share")
                }
            }
            .padding(.horizontal)
        }
        .statusBarHidden()
        .task {
            image = await loader?.image(uuid, index)
            failed = image == nil
        }
    }

    private func circleIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(.white.opacity(0.18), in: .circle)
    }
}
