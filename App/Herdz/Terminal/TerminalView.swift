import SwiftUI
import HerdzCore

/// A shell pane, live: the screen (monospace, scrolled to the bottom, polled every second while visible),
/// a command field and a key bar.
struct TerminalView: View {
    @State private var model: TerminalScreenModel
    @Environment(Preferences.self) private var prefs
    @Environment(AppModel.self) private var app

    init(model: TerminalScreenModel) { _model = State(initialValue: model) }

    /// Within this many points of the end counts as "at the bottom".
    private static let nearBottom: CGFloat = 48
    @State private var atBottom = true
    /// Return would end editing; the field keeps the keyboard so the next command can follow.
    @FocusState private var commandFocused: Bool

    var body: some View {
        // The controls sit under the screen, not over it: terminal text never shows through their clear glass,
        // and they need no fill of their own (the theme's background runs behind both).
        VStack(spacing: 0) {
            screen
                .overlay(alignment: .bottom) { errorBanner }
                .animation(.default, value: model.error)
            controls
        }
        .animation(.default, value: model.needsApproval)
        .background(prefs.terminalTheme.backgroundColor.ignoresSafeArea())
        .navigationTitle(model.terminal?.paneTitle ?? "Terminal")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(prefs.terminalTheme.isLight ? .light : .dark, for: .navigationBar)
        .task(id: model.terminalID) { await model.run() }
        // An agent's raw terminal is its chat too: no banner about what's on screen.
        .onAppear { app.banners.appeared(model.terminalID) }
        .onDisappear { app.banners.disappeared(model.terminalID) }
        .onChange(of: model.draft) { old, new in
            if let combo = model.interceptTyped(from: old, to: new) { Task { await model.press(combo, claimed: true) } }
        }
        .onChange(of: model.error) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
    }

    private var screen: some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.lines.joined(separator: "\n"))
                        .terminalFont()
                        .foregroundStyle(prefs.terminalTheme.foregroundColor)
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

    /// A Claude prompt is open: lines are refused (`TerminalScreenModel.send`), so say why and offer Review,
    /// the chat with its approve sheet open (as the Inbox's Review does). The key bar still answers what is on screen.
    @ViewBuilder private var approvalStrip: some View {
        if model.needsApproval {
            HStack(spacing: 10) {
                Label(TerminalScreenModel.waitingForApproval, systemImage: "hand.raised.fill")
                    .font(.subheadline)
                    .foregroundStyle(Color(rgb: Palette.needsYouFill))
                Spacer(minLength: 8)
                Button {
                    app.chatModel(for: model.terminalID).requestReview()
                    app.push(.chat(model.terminalID))
                } label: {
                    Text("Review").font(.subheadline.weight(.semibold)).foregroundStyle(Color(rgb: Palette.needsYouText))
                        .padding(.horizontal, 6).frame(minHeight: 32)
                }
                .buttonStyle(.glassProminent)
                .tint(Color(rgb: Palette.needsYouFill))
                .accessibilityHint("Opens the approval")
            }
        }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            approvalStrip
            KeyBar(items: prefs.keyBar, latch: model.modifiers) { item in Task { await model.tap(item) } }
            HStack(spacing: 8) {
                TextField("Run a command…", text: $model.draft)
                    .font(.system(.body, design: .monospaced))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .focused($commandFocused)
                    .onSubmit {
                        commandFocused = true
                        Task { await model.send() }
                    }
                    .padding(10)
                    .background(.ultraThinMaterial, in: .rect(cornerRadius: 18))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .accessibilityLabel("Command")
                Button { Task { await model.send() } } label: {
                    Image(systemName: model.isSending ? "hourglass" : "arrow.up").frame(width: 36, height: 36)
                }
                .buttonStyle(.glassProminent)
                .tint(Color.accentFill)
                .accessibilityLabel("Run")
                .disabled(!model.canSend)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        // Sits on the theme's background, so it reads in the theme's scheme.
        .environment(\.colorScheme, prefs.terminalTheme.isLight ? .light : .dark)
    }
}

/// A row of keys and sticky modifiers, sent with `terminal.keys`. Scrolls sideways when it overflows.
/// Armed modifiers are tinted and read as selected.
struct KeyBar: View {
    let items: [KeyBarItem]
    var latch = ModifierLatch()
    /// Esc as the `escape` symbol instead of "esc" (the dialog sheet).
    var escapeSymbol = false
    let press: (KeyBarItem) -> Void

    init(items: [KeyBarItem], latch: ModifierLatch = ModifierLatch(), escapeSymbol: Bool = false, press: @escaping (KeyBarItem) -> Void) {
        self.items = items; self.latch = latch; self.escapeSymbol = escapeSymbol; self.press = press
    }

    /// Plain keys only (the dialog sheet, the Terminal screen until it reads the user's bar).
    init(keys: [TerminalKey] = TerminalKey.classic, escapeSymbol: Bool = false, press: @escaping (TerminalKey) -> Void) {
        self.init(items: keys.map(KeyBarItem.key), escapeSymbol: escapeSymbol) { item in
            if case .key(let key) = item { press(key) }
        }
    }

    /// A Claude Code dialog's keys: no ctrl-c (twice quits Claude) and no shift-tab (the input's mode switch).
    static let dialogKeys: [TerminalKey] = [.esc, .tab, .left, .up, .down, .right, .enter]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(items, id: \.self) { item in
                    let armed = latch.isArmed(item)
                    Button { press(item) } label: {
                        KeyCap(item: item, escapeSymbol: escapeSymbol)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(armed ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: .capsule)
                    .accessibilityLabel(item.spokenName)
                    .accessibilityAddTraits(armed ? .isSelected : [])
                    .accessibilityShowsLargeContentViewer { KeyCap(item: item, escapeSymbol: escapeSymbol) }
                }
            }
        }
        .scrollClipDisabled()
        // Keys stop growing at the first accessibility size, so the row still holds a useful handful;
        // a long press shows the key large.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

/// A key's face: its symbol, or its text in monospace. The bar and the key bar editor both draw keys with it.
struct KeyCap: View {
    let item: KeyBarItem
    var escapeSymbol = false

    var body: some View {
        if let symbol = item == .key(.esc) && escapeSymbol ? "escape" : item.symbol {
            Image(systemName: symbol).padding(.horizontal, 8)
        } else {
            Text(item.label).font(.system(.footnote, design: .monospaced).weight(.semibold)).lineLimit(1).fixedSize().padding(.horizontal, 10)
        }
    }
}
