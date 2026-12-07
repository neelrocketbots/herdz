import SwiftUI
import UIKit
import HerdieCore

/// Holds one model for a pushed or presented preview across body re-evaluations.
struct FilePreviewScreen: View {
    @State private var model: FilePreviewModel
    init(model: @autoclosure () -> FilePreviewModel) { _model = State(initialValue: model()) }
    var body: some View { FilePreviewView(model: model) }
}

/// The file preview presented from chat: its own navigation stack, so links inside a file push further previews.
struct FilePreviewSheet: View {
    let model: FilePreviewModel?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    FilePreviewScreen(model: model)
                } else {
                    ContentUnavailableView("Can't open files yet", systemImage: "doc", description: Text("Wait for this chat to load."))
                }
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct FilePreviewView: View {
    @Bindable var model: FilePreviewModel
    @State private var next: FileRef?
    @State private var askLine = false
    @State private var lineText = ""
    @Environment(Preferences.self) private var prefs

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppBackground())
            .navigationTitle(model.name)
            .navigationBarTitleDisplayMode(.inline)
            // Bar text follows the code's background, not the app appearance.
            .toolbarColorScheme(showsCode ? (prefs.terminalTheme.isLight ? .light : .dark) : nil, for: .navigationBar)
            .toolbar {
                if model.kind == .markdown, model.hasLines {
                    ToolbarItem(placement: .principal) {
                        Picker("View", selection: $model.showSource) {
                            Text("Rendered").tag(false)
                            Text("Source").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 190)
                    }
                }
                if model.canJump {
                    ToolbarItem(placement: .primaryAction) {
                        Button { lineText = ""; askLine = true } label: { Image(systemName: "arrow.down.to.line") }
                            .accessibilityLabel("Go to line")
                    }
                }
                if let share = FileShare.make(content: model.content, path: model.path) {
                    ToolbarItem(placement: .primaryAction) { shareButton(share) }
                }
            }
            .alert("Go to line", isPresented: $askLine) {
                TextField("Line number", text: $lineText).keyboardType(.numberPad)
                Button("Go") { if let n = Int(lineText), n > 0 { Task { await model.jump(to: n) } } }
                Button("Cancel", role: .cancel) {}
            }
            .environment(\.openFile, OpenFileAction { next = $0 })
            .herdieLinks(openFile: OpenFileAction { next = $0 })
            .navigationDestination(item: $next) { ref in FilePreviewScreen(model: model.model(for: ref)) }
            .task { await model.apply(theme: prefs.terminalTheme); await model.load() }
            .onChange(of: prefs.terminalThemeID) { Task { await model.apply(theme: prefs.terminalTheme) } }
            .onDisappear { model.stopPaging() }
    }

    @ViewBuilder private func shareButton(_ share: FileShare) -> some View {
        switch share {
        case .text(let text):
            ShareLink(item: text, subject: Text(model.name)) { Image(systemName: "square.and.arrow.up") }
                .accessibilityLabel("Share")
        case .path(let path):
            ShareLink(item: path) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Share path")
        case .image:
            if case .image(let image) = model.content {
                let picture = Image(uiImage: image)
                ShareLink(item: picture, preview: SharePreview(model.name, image: picture)) { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel("Share")
            }
        }
    }

    private var showsCode: Bool {
        if case .lines = model.content { return !(model.kind == .markdown && !model.showSource) }
        return false
    }

    @ViewBuilder private var content: some View {
        switch model.content {
        case .loading:
            ProgressView()
        case .failed(let message):
            // The path tried, so a wrong resolution (cwd, ~) is visible and can be copied.
            ContentUnavailableView {
                Label(message, systemImage: "exclamationmark.triangle")
            } description: {
                Text(model.path).font(.caption.monospaced()).textSelection(.enabled)
            }
        case .unsupported(let size):
            UnsupportedFileCard(name: model.name, size: size)
        case .image(let image):
            ZoomableImage(image: image, name: model.name)
        case .lines(let window):
            if model.kind == .markdown && !model.showSource {
                MarkdownFileView(window: window)
            } else {
                CodeLinesView(model: model, window: window)
            }
        }
    }
}

struct CodeLinesView: View {
    let model: FilePreviewModel
    let window: TextWindow
    @Environment(Preferences.self) private var prefs

    var body: some View {
        let theme = prefs.terminalTheme
        let numbers = Array(window.firstLine..<(window.firstLine + window.lines.count))
        let digits = max(2, String(window.totalLines).count)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if window.hasEarlier {
                        Button("Load earlier lines") { model.startEarlier() }
                            .frame(maxWidth: .infinity).padding(8)
                    }
                    ForEach(numbers, id: \.self) { n in
                        let i = n - window.firstLine
                        CodeLineRow(
                            number: n,
                            text: i < model.highlighted.count ? model.highlighted[i] : AttributedString(FilePreviewModel.displayed(window.lines[i])),
                            marked: n == model.markedLine,
                            digits: digits,
                            theme: theme
                        )
                        .id(n)
                        .onAppear { if n == window.lastLine, window.hasMore { model.startMore() } }
                    }
                    if let error = model.pagingError {
                        VStack(spacing: 6) {
                            Text(error).font(.footnote).foregroundStyle(.orange)
                            Button("Retry") { model.retryPaging() }
                        }
                        .frame(maxWidth: .infinity).padding()
                    } else if window.hasMore {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    }
                }
                .padding(.vertical, 8)
            }
            .task(id: model.scrollTarget) {
                if let target = model.scrollTarget { proxy.scrollTo(target.line, anchor: .center) }
            }
            .background(theme.backgroundColor.ignoresSafeArea())
        }
    }
}

struct CodeLineRow: View {
    let number: Int
    let text: AttributedString
    let marked: Bool
    let digits: Int
    let theme: TerminalTheme
    @ScaledMetric(relativeTo: .body) private var fontSize: CGFloat = 13
    @ScaledMetric(relativeTo: .body) private var digitWidth: CGFloat = 8.5

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(String(number))
                .foregroundStyle(theme.lineNumberColor)
                .frame(width: CGFloat(digits) * digitWidth, alignment: .trailing)
            Text(text.characters.isEmpty ? AttributedString(" ") : text)
                .foregroundStyle(theme.foregroundColor)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: fontSize, design: .monospaced))
        .padding(.vertical, 1)
        .padding(.trailing, 8)
        .background(marked ? SyntaxStyle.lineMark.opacity(0.10) : .clear)
        .overlay(alignment: .leading) { if marked { Rectangle().fill(SyntaxStyle.lineMark).frame(width: 3) } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Line \(number)")
        .accessibilityValue(marked ? "\(String(text.characters)), Highlighted" : String(text.characters))
    }
}

struct MarkdownFileView: View {
    let window: TextWindow
    @Environment(Preferences.self) private var prefs
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ChatMarkdown(text: window.lines.joined(separator: "\n"), codeTheme: prefs.terminalTheme)
                if window.hasMore {
                    Text("Showing the first \(window.lines.count) lines. Switch to Source for the rest.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(16)
        }
    }
}

struct UnsupportedFileCard: View {
    let name: String
    let size: Int?
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "doc.questionmark").font(.system(size: 40)).foregroundStyle(.secondary)
            Text(name).font(.headline).multilineTextAlignment(.center)
            if let size { Text(Int64(size).formatted(.byteCount(style: .file))).font(.subheadline).foregroundStyle(.secondary) }
            Text("Can't preview this file").font(.subheadline).foregroundStyle(.secondary)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .card()
        .padding(20)
    }
}

/// Pinch to zoom (1–8×, about the pinch point), drag to pan while zoomed (never past the image's edges),
/// double-tap to toggle `doubleTapScale` (at the tapped point) / fit.
struct ZoomableImage: View {
    typealias V = ZoomGeometry.Vector
    let image: UIImage
    let name: String
    var doubleTapScale = 2.5
    static let maxScale = 8.0
    @State private var scale = 1.0
    @State private var baseScale = 1.0
    @State private var offset = V.zero
    @State private var baseOffset = V.zero
    @State private var pinching = false
    /// The drag's translation when it started moving the image (a drag that began as a pinch starts later).
    @State private var dragOrigin: V?

    var body: some View {
        GeometryReader { geo in
            let container = V(geo.size.width, geo.size.height)
            // Gestures sit on an untransformed full-size layer, so their locations are in container points.
            Color.clear
                .contentShape(.rect)
                .overlay {
                    Image(uiImage: image)
                        .resizable().scaledToFit()
                        .scaleEffect(scale)
                        .offset(x: offset.x, y: offset.y)
                }
                .clipped()
                .gesture(MagnifyGesture()
                    .onChanged { v in
                        pinching = true
                        let s = min(Self.maxScale, max(1, baseScale * v.magnification))
                        let anchor = V(v.startLocation.x - container.x / 2, v.startLocation.y - container.y / 2)
                        scale = s
                        offset = clamped(ZoomGeometry.anchored(baseOffset, baseScale: baseScale, scale: s, anchor: anchor), s, container)
                    }
                    .onEnded { _ in
                        pinching = false
                        baseScale = scale
                        baseOffset = offset
                    })
                .simultaneousGesture(DragGesture()
                    .onChanged { v in
                        guard !pinching, scale > 1 else { dragOrigin = nil; return }
                        let t = V(v.translation.width, v.translation.height)
                        if dragOrigin == nil { dragOrigin = t; baseOffset = offset }
                        let origin = dragOrigin ?? t
                        offset = clamped(V(baseOffset.x + t.x - origin.x, baseOffset.y + t.y - origin.y), scale, container)
                    }
                    .onEnded { _ in
                        dragOrigin = nil
                        if !pinching { baseOffset = offset }
                    })
                .onTapGesture(count: 2, coordinateSpace: .local) { p in
                    withAnimation(.snappy) {
                        zoom(to: scale > 1 ? 1 : doubleTapScale, at: V(p.x - container.x / 2, p.y - container.y / 2), container)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel(name)
                .accessibilityAddTraits(.isImage)
                .accessibilityZoomAction { action in
                    withAnimation(.snappy) {
                        switch action.direction {
                        case .zoomIn: zoom(to: scale * 2, at: .zero, container)
                        case .zoomOut: zoom(to: scale / 2, at: .zero, container)
                        @unknown default: break
                        }
                    }
                }
        }
    }

    private func clamped(_ o: V, _ s: Double, _ container: V) -> V {
        let content = ZoomGeometry.fitted(V(image.size.width, image.size.height), in: container)
        return ZoomGeometry.clamp(o, scale: s, content: content, container: container)
    }

    /// Sets the scale, keeping the point at `anchor` (relative to the centre) still.
    private func zoom(to value: Double, at anchor: V, _ container: V) {
        let s = min(Self.maxScale, max(1, value))
        offset = clamped(ZoomGeometry.anchored(offset, baseScale: scale, scale: s, anchor: anchor), s, container)
        scale = s
        baseScale = s
        baseOffset = offset
    }
}
