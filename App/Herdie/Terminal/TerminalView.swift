import SwiftUI
import HerdieCore

/// A shell pane, live: the screen (monospace, scrolled to the bottom, polled every second while visible),
/// a command field and a key bar.
struct TerminalView: View {
    @State private var model: TerminalScreenModel

    init(model: TerminalScreenModel) { _model = State(initialValue: model) }

    /// Within this many points of the end counts as "at the bottom".
    private static let nearBottom: CGFloat = 48
    @State private var atBottom = true

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.lines.joined(separator: "\n"))
                        .font(.system(.caption, design: .monospaced))
                        .fixedSize()
                        .textSelection(.enabled)
                    Color.clear.frame(width: 1, height: 1).id("bottom")
                }
                .padding(12)
            }
            .defaultScrollAnchor(.bottomLeading)
            .onScrollGeometryChange(for: Bool.self) { geo in
                geo.contentSize.height - geo.contentOffset.y - geo.containerSize.height < Self.nearBottom
            } action: { _, near in atBottom = near }
            .onChange(of: model.lines) {
                if atBottom { proxy.scrollTo("bottom", anchor: .bottomLeading) }
            }
        }
        .overlay(alignment: .bottom) { errorBanner }
        .animation(.default, value: model.error)
        .background(AppBackground())
        .safeAreaInset(edge: .bottom) { controls }
        .navigationTitle(model.terminal?.programName ?? "Terminal")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.terminalID) { await model.run() }
        .onChange(of: model.error) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
    }

    @ViewBuilder private var errorBanner: some View {
        if let error = model.error {
            Text(error)
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.ultraThinMaterial, in: .capsule)
                .padding(.bottom, 8)
                .transition(.opacity)
                .accessibilityHidden(true)
        }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            KeyBar { key in Task { await model.press(key) } }
            HStack(spacing: 8) {
                TextField("Run a command…", text: $model.draft)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .onSubmit { Task { await model.send() } }
                    .disabled(model.isSending)
                    .padding(10)
                    .background(.ultraThinMaterial, in: .rect(cornerRadius: 18))
                    .accessibilityLabel("Command")
                Button { Task { await model.send() } } label: {
                    Image(systemName: model.isSending ? "hourglass" : "arrow.up").frame(width: 36, height: 36)
                }
                .buttonStyle(.glassProminent)
                .accessibilityLabel("Run")
                .disabled(!model.canSend)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

/// esc, ctrl-c, tab, shift-tab, arrows, enter: sent with `terminal.keys`. Scrolls sideways when it overflows.
struct KeyBar: View {
    var keys: [TerminalKey] = TerminalKey.allCases
    /// Esc as the `escape` symbol instead of "esc" (the dialog sheet).
    var escapeSymbol = false
    let press: (TerminalKey) -> Void

    /// A Claude Code dialog's keys: no ctrl-c (twice quits Claude) and no shift-tab (the input's mode switch).
    static let dialogKeys = TerminalKey.allCases.filter { $0 != .ctrlC && $0 != .shiftTab }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(keys, id: \.self) { key in
                    Button { press(key) } label: { keyLabel(key) }
                        .buttonStyle(.glass)
                        .accessibilityLabel(key.spokenName)
                }
            }
        }
        .scrollClipDisabled()
    }

    @ViewBuilder private func keyLabel(_ key: TerminalKey) -> some View {
        if let symbol = key == .esc && escapeSymbol ? "escape" : key.symbol {
            Image(systemName: symbol).frame(minWidth: 22)
        } else {
            Text(key.label).font(.system(.footnote, design: .monospaced).weight(.semibold))
        }
    }
}

extension TerminalKey {
    /// Text for keys with no good symbol.
    var label: String {
        switch self {
        case .esc: "esc"
        case .ctrlC: "^C"
        case .shiftTab: "⇧tab"
        default: spokenName
        }
    }

    /// SF Symbol, where one reads clearly.
    var symbol: String? {
        switch self {
        case .tab: "arrow.right.to.line"
        case .left: "arrow.left"
        case .up: "arrow.up"
        case .down: "arrow.down"
        case .right: "arrow.right"
        case .enter: "return"
        case .esc, .ctrlC, .shiftTab: nil
        }
    }

    var spokenName: String {
        switch self {
        case .esc: "Escape"
        case .ctrlC: "Control C"
        case .tab: "Tab"
        case .shiftTab: "Shift Tab"
        case .left: "Left arrow"
        case .up: "Up arrow"
        case .down: "Down arrow"
        case .right: "Right arrow"
        case .enter: "Return"
        }
    }
}
