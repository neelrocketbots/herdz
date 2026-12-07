import SwiftUI
import HerdieCore

/// A shell pane, live: the screen (monospace, scrolled to the bottom, polled every second while visible),
/// a command field and a key bar.
struct TerminalView: View {
    @State private var model: TerminalScreenModel

    init(model: TerminalScreenModel) { _model = State(initialValue: model) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(model.lines.enumerated()), id: \.offset) { _, line in
                        Text(line.isEmpty ? " " : line)
                            .font(.system(size: 11, design: .monospaced))
                            .fixedSize()
                    }
                    Color.clear.frame(width: 1, height: 1).id("bottom")
                }
                .padding(12)
                .textSelection(.enabled)
            }
            .defaultScrollAnchor(.bottomLeading)
            .onChange(of: model.lines) { proxy.scrollTo("bottom", anchor: .bottomLeading) }
        }
        .background(AppBackground())
        .safeAreaInset(edge: .bottom) { controls }
        .navigationTitle(model.terminal?.programName ?? "Terminal")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.terminalID) { await model.run() }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            if let error = model.error {
                Text(error).font(.caption).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
            }
            KeyBar { key in Task { await model.press(key) } }
            HStack(spacing: 8) {
                TextField("Run a command…", text: $model.draft)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .onSubmit { Task { await model.send() } }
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
    let press: (TerminalKey) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(TerminalKey.allCases, id: \.self) { key in
                    Button { press(key) } label: { keyLabel(key) }
                        .buttonStyle(.glass)
                        .accessibilityLabel(key.spokenName)
                }
            }
        }
        .scrollClipDisabled()
    }

    @ViewBuilder private func keyLabel(_ key: TerminalKey) -> some View {
        if let symbol = key.symbol {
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
