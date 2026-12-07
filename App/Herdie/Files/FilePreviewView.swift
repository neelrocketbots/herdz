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

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppBackground())
            .navigationTitle(model.name)
            .navigationBarTitleDisplayMode(.inline)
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
            }
            .alert("Go to line", isPresented: $askLine) {
                TextField("Line number", text: $lineText).keyboardType(.numberPad)
                Button("Go") { if let n = Int(lineText), n > 0 { Task { await model.jump(to: n) } } }
                Button("Cancel", role: .cancel) {}
            }
            .environment(\.openFile, OpenFileAction { next = $0 })
            .herdieLinks(openFile: OpenFileAction { next = $0 })
            .navigationDestination(item: $next) { ref in FilePreviewScreen(model: model.model(for: ref)) }
            .task { await model.load() }
            .onDisappear { model.stopPaging() }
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

    var body: some View {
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
                            digits: digits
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
        }
    }
}

struct CodeLineRow: View {
    let number: Int
    let text: AttributedString
    let marked: Bool
    let digits: Int
    @ScaledMetric(relativeTo: .body) private var fontSize: CGFloat = 13
    @ScaledMetric(relativeTo: .body) private var digitWidth: CGFloat = 8.5

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(String(number))
                .foregroundStyle(SyntaxStyle.lineNumber)
                .frame(width: CGFloat(digits) * digitWidth, alignment: .trailing)
            Text(text.characters.isEmpty ? AttributedString(" ") : text)
                .foregroundStyle(SyntaxStyle.plain)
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
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ChatMarkdown(text: window.lines.joined(separator: "\n"))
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

/// Pinch to zoom (1–8×), drag to pan while zoomed, double-tap to toggle 2.5× / fit.
struct ZoomableImage: View {
    let image: UIImage
    let name: String
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .scaleEffect(scale)
                .offset(offset)
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .clipped()
                .gesture(
                    MagnifyGesture()
                        .onChanged { setScale(baseScale * $0.magnification, in: geo.size) }
                        .onEnded { _ in baseScale = scale; if scale == 1 { reset() } else { baseOffset = offset } }
                        .simultaneously(with: DragGesture()
                            .onChanged { v in
                                guard scale > 1 else { return }
                                offset = clamped(CGSize(width: baseOffset.width + v.translation.width,
                                                        height: baseOffset.height + v.translation.height), in: geo.size)
                            }
                            .onEnded { _ in baseOffset = offset })
                )
                .onTapGesture(count: 2) {
                    withAnimation(.snappy) {
                        if scale > 1 { reset() } else { setScale(2.5, in: geo.size); baseScale = scale }
                    }
                }
                .accessibilityLabel(name)
                .accessibilityAddTraits(.isImage)
                .accessibilityZoomAction { action in
                    withAnimation(.snappy) {
                        switch action.direction {
                        case .zoomIn: setScale(scale * 2, in: geo.size)
                        case .zoomOut: setScale(scale / 2, in: geo.size)
                        @unknown default: break
                        }
                        baseScale = scale
                        if scale == 1 { reset() } else { baseOffset = offset }
                    }
                }
        }
    }

    private func setScale(_ value: CGFloat, in container: CGSize) {
        scale = min(8, max(1, value))
        offset = clamped(offset, in: container)
    }

    /// Keeps the scaled image covering the view: pan only as far as its edge.
    private func clamped(_ value: CGSize, in container: CGSize) -> CGSize {
        let fit = min(container.width / image.size.width, container.height / image.size.height)
        let shown = CGSize(width: image.size.width * fit * scale, height: image.size.height * fit * scale)
        let maxX = max(0, (shown.width - container.width) / 2)
        let maxY = max(0, (shown.height - container.height) / 2)
        return CGSize(width: min(maxX, max(-maxX, value.width)), height: min(maxY, max(-maxY, value.height)))
    }

    private func reset() {
        scale = 1; baseScale = 1; offset = .zero; baseOffset = .zero
    }
}
