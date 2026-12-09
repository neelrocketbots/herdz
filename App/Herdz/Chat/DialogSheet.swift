import SwiftUI
import HerdzCore

/// The dialog open in the terminal (`/model`, `/config`, …), read from the screen, with the keys to drive it.
/// The footer sheet's layout with the key bar below the text. Re-read while open; closes itself once the input box is back.
struct DialogSheet: View {
    let model: ChatModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    /// The sheet opened or a key was pressed: re-reads run for `rereadLimit` after this.
    @State private var activeSince = ContinuousClock.now
    /// Re-reads stop this long after the last key (or the sheet opening); a key starts them again.
    static let rereadLimit: Duration = .seconds(180)

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let lines = model.dialog { DialogText(lines: lines) } else { Spacer() }
                VStack(spacing: 6) {
                    if let error = model.error { Text(error).font(.caption).foregroundStyle(.orange).lineLimit(1) }
                    // The letters and digits this dialog names (`s to use this session only`, `2. Opus`), then the
                    // usual keys. Esc as "esc": the escape symbol read as refresh.
                    let hinted = DialogHints.keys(in: model.dialog ?? [])
                    if !hinted.isEmpty {
                        HintKeys(keys: hinted) { name in
                            activeSince = .now
                            Task { await model.pressDialogKey(named: name) }
                        }
                        .disabled(model.isPressingDialogKey)
                    }
                    KeyBar(keys: KeyBar.dialogKeys) { key in
                        activeSince = .now
                        Task { await model.pressDialogKey(key) }
                    }
                        .disabled(model.isPressingDialogKey)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
            // Named by its command ("/cost"); a bare icon said nothing.
            .navigationTitle(model.dialogCommand ?? "Dialog")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Close")
                }
            }
            // Only while the app is active, and for `rereadLimit`: a sheet left open doesn't read forever.
            .task(id: RereadKey(active: scenePhase == .active, since: activeSince)) {
                guard scenePhase == .active else { return }
                while !Task.isCancelled, ContinuousClock.now - activeSince < Self.rereadLimit {
                    try? await Task.sleep(for: TerminalFooter.refreshInterval)
                    if !Task.isCancelled, !model.isPressingDialogKey { await model.checkForDialog() }
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .presentationDetents([.medium, .large])
        .onChange(of: model.dialog == nil) { _, gone in if gone { dismiss() } }
        // Back in the app: read again for another `rereadLimit`.
        .onChange(of: scenePhase) { _, phase in if phase == .active { activeSince = .now } }
    }
}

private struct RereadKey: Equatable { let active: Bool; let since: ContinuousClock.Instant }

/// Single-character keys a dialog asks for, drawn like the key bar's caps.
private struct HintKeys: View {
    let keys: [String]
    let press: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(keys, id: \.self) { key in
                    Button { press(key) } label: {
                        Text(key).font(.system(.body, design: .monospaced).weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44).contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .accessibilityLabel(key.first?.isNumber == true ? "Option \(key)" : "Key \(key)")
                }
            }
        }
        .scrollClipDisabled()
    }
}

/// The dialog's lines, monospaced, shrunk as one (down to 0.6) so the widest line fits; the columns stay
/// lined up. Wider still: it scrolls sideways.
struct DialogText: View {
    let lines: [String]
    @Environment(Preferences.self) private var prefs
    @ScaledMetric(relativeTo: .footnote) private var size: CGFloat = 13
    @State private var natural: CGFloat = 0
    @State private var available: CGFloat = 0
    private static let padding: CGFloat = 16
    private static let minimumScale: CGFloat = 0.6

    private var scale: CGFloat {
        guard natural > 0, available > 0 else { return 1 }
        return min(1, max(Self.minimumScale, available / natural))
    }

    var body: some View {
        let widest = lines.max { $0.count < $1.count } ?? ""
        ScrollView([.vertical, .horizontal]) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line.isEmpty ? " " : line).lineLimit(1)
                }
            }
            .font(TerminalFonts.font(family: prefs.terminalFont, size: size * scale))
            .foregroundStyle(prefs.terminalTheme.foregroundColor)
            .textSelection(.enabled)
            .fixedSize()
            .padding(Self.padding)
            .background(alignment: .topLeading) {
                // The widest line at full size, measured.
                Text(widest).font(TerminalFonts.font(family: prefs.terminalFont, size: size)).lineLimit(1).fixedSize().hidden()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { natural = $0 }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(lines.filter { !$0.allSatisfy(\.isWhitespace) }.joined(separator: ". "))
        }
        .defaultScrollAnchor(.topLeading)
        .background(prefs.terminalTheme.backgroundColor)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 - 2 * Self.padding }
    }
}

/// In the composer card while a dialog is open on the Mac: show it, or Esc it.
struct DialogChip: View {
    let open: () -> Void
    let escape: () -> Void
    var busy = false
    /// The dialog's command ("/cost"), shown instead of "Dialog" when known.
    var command: String? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Short visible labels: two bare icons read as unrelated (the escape glyph looked like refresh).
        // At accessibility sizes the words would crowd the composer: icons only, the labels stay for VoiceOver.
        let style = typeSize.isAccessibilitySize ? AnyLabelStyle(.iconOnly) : AnyLabelStyle(.titleAndIcon)
        ComposerNotice(symbol: "macwindow") {
            Text(command.map { "\($0) is open on your Mac" } ?? "A dialog is open on your Mac").lineLimit(2)
        } trailing: {
            Button(action: open) {
                Label("Show", systemImage: "macwindow").labelStyle(style).font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 6).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
            }
            .foregroundStyle(Color.accentInk)
            .accessibilityLabel(command.map { "Show \($0) on your Mac" } ?? "Show dialog on your Mac")
            Button(action: escape) {
                Label("Dismiss", systemImage: "xmark.circle").labelStyle(style).font(.subheadline)
                    .padding(.horizontal, 6).frame(minWidth: 44, minHeight: 44).contentShape(.rect)
            }
            .foregroundStyle(.secondary)
            .accessibilityLabel("Dismiss dialog")
            .disabled(busy)
        }
        .buttonStyle(.plain)
    }
}

/// A label style picked at run time.
private struct AnyLabelStyle: LabelStyle {
    private let make: (Configuration) -> AnyView
    init<S: LabelStyle>(_ style: S) { make = { AnyView(Label($0).labelStyle(style)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}
