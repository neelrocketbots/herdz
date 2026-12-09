import SwiftUI
import PhotosUI
import UIKit
import HerdieCore

struct Composer: View {
    @Bindable var model: ChatModel
    @Environment(Preferences.self) private var prefs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var focused: FocusState<Bool>.Binding
    /// False while the link to the Mac is down: Send waits (the draft stays).
    var isOnline = true
    static let bashPink = Color(red: 1, green: 0.42, blue: 0.71)
    @State private var picked: [PhotosPickerItem] = []
    @State private var showPicker = false
    @State private var pasteboardHasImage = UIPasteboard.general.hasImages
    /// The Keys and + icons follow Dynamic Type up to this size, so the input keeps room; targets stay at least 44 pt.
    private static let iconSizeCap = DynamicTypeSize.accessibility2
    private var isBashMode: Bool { model.draft.hasPrefix("!") }
    var body: some View {
        VStack(spacing: 6) {
            let matches = model.slashMatches
            if !matches.isEmpty {
                SlashList(commands: matches) { model.pickCommand($0) }
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
            if let error = model.error, error != ActionError.offline.message { Text(error).font(.caption).foregroundStyle(.orange).lineLimit(1) }
            if !model.attachments.isEmpty {
                AttachmentStrip(model: model)
            }
            if prefs.chatKeyRowShown {
                ChatKeyRow(model: model, items: prefs.keyBar)
                    .disabled(!isOnline)
                    .transition(.opacity)
            }
            HStack(alignment: .bottom, spacing: 8) {
                let room = max(0, ImageUploadPolicy.maxImages - model.attachments.count)
                Button {
                    prefs.chatKeyRowShown.toggle()
                    if !prefs.chatKeyRowShown { model.modifiers = ModifierLatch() }
                } label: {
                    Image(systemName: prefs.chatKeyRowShown ? "keyboard.fill" : "keyboard")
                        .font(.title2).dynamicTypeSize(...Self.iconSizeCap)
                        .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                }
                .accessibilityLabel("Keys")
                .accessibilityAddTraits(prefs.chatKeyRowShown ? .isSelected : [])
                // One + for pictures: the photo library, and a paste item while the clipboard holds an image.
                Menu {
                    Button { showPicker = true } label: { Label("Photos", systemImage: "photo.on.rectangle") }
                    if pasteboardHasImage {
                        PasteButton(payloadType: ImagePayload.self) { payloads in
                            ImageLoading.add(payloads, to: model)
                        }
                    }
                } label: {
                    Image(systemName: "plus").font(.title2).dynamicTypeSize(...Self.iconSizeCap)
                        .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                }
                .disabled(model.isBlocked || room == 0)
                .accessibilityLabel("Add image")
                .photosPicker(isPresented: $showPicker, selection: $picked, maxSelectionCount: max(1, room), matching: .images)
                ZStack(alignment: .trailing) {
                TextField(model.isBlocked ? "Waiting for approval" : (model.visibleSuggestion ?? "Reply"), text: $model.draft, axis: .vertical)
                    .lineLimit(1...6).padding(10)
                    // Room for the insert button, so the suggestion doesn't run under it.
                    .padding(.trailing, model.visibleSuggestion != nil ? 34 : 0)
                    .background(.ultraThinMaterial, in: .rect(cornerRadius: 18))
                    // `!` runs the rest as a shell command on the Mac (Claude Code's bash mode): pink, as in the terminal.
                    .overlay {
                        RoundedRectangle(cornerRadius: 18)
                            .strokeBorder(Self.bashPink, lineWidth: 1.5)
                            .opacity(isBashMode ? 1 : 0)
                            .allowsHitTesting(false)
                    }
                    .animation(.easeOut(duration: 0.15), value: isBashMode)
                    // Shell and slash commands are typed literally; prose keeps the usual keyboard.
                    .textInputAutocapitalization(DraftInput.isLiteral(model.draft) ? .never : .sentences)
                    .autocorrectionDisabled(DraftInput.isLiteral(model.draft))
                    .focused(focused)
                    .accessibilityLabel(isBashMode ? "Shell command" : "Message")
                    .accessibilityHint(model.visibleSuggestion.map { "Suggestion: \($0)" } ?? "")
                    .accessibilityAction(named: "Hide keyboard") { focused.wrappedValue = false }
                    .disabled(model.isBlocked)
                // Beside the field's accessibility modifiers, so it keeps its own label.
                if model.visibleSuggestion != nil {
                    Button { model.useSuggestion() } label: {
                        Image(systemName: "text.insert").frame(width: 44, height: 44).contentShape(.rect)
                    }
                    .accessibilityLabel("Use suggestion")
                }
                }
                SendStopButton(model: model, isOnline: isOnline)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.slashMatches.isEmpty)
        .animation(.easeOut(duration: 0.15), value: prefs.chatKeyRowShown)
        // ctrl or alt armed: the next character typed is a key, not text (online only, or it would be dropped).
        .onChange(of: model.draft) { old, new in
            guard isOnline, let combo = model.interceptTyped(from: old, to: new) else { return }
            Task { await model.pressKey(combo, claimed: true) }
        }
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { for item in items { if let d = try? await item.loadTransferable(type: Data.self) { await model.addImage(d) } } }
        }
        .dropDestination(for: ImagePayload.self) { payloads, _ in
            guard !model.isBlocked else { return false }
            ImageLoading.add(payloads, to: model)
            return !payloads.isEmpty
        }
        .onReceive(NotificationCenter.default.publisher(for: UIPasteboard.changedNotification)) { _ in pasteboardHasImage = UIPasteboard.general.hasImages }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in pasteboardHasImage = UIPasteboard.general.hasImages }
        .padding(.horizontal, 12).padding(.vertical, 8)
        // Swipe down on the input to hide the keyboard (the list also dismisses it interactively).
        .simultaneousGesture(
            DragGesture(minimumDistance: 20).onEnded { g in
                if g.translation.height > 30, abs(g.translation.height) > abs(g.translation.width) {
                    focused.wrappedValue = false
                }
            }
        )
    }
}

/// Send and Stop in one place. Text in the input: Send (Claude queues it mid-turn). Just tapped: a
/// spinner while the send call is in flight, disabled so a double tap can't become a Stop.
/// Working with an empty input: Stop. Idle and empty: Send, disabled.
struct SendStopButton: View {
    @Bindable var model: ChatModel
    var isOnline = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// One line of body text plus the input's 10 pt padding top and bottom, so the button matches the input.
    @ScaledMetric(relativeTo: .body) private var line: CGFloat = 22
    private var side: CGFloat { line + 20 }
    /// When the icon last changed: taps in the next 600 ms are ignored, so a tap meant for the old icon
    /// doesn't land on the new one.
    @State private var changedAt = Date.distantPast
    @State private var stops = 0

    enum Mode: Equatable { case send, sending, stop, idle }

    private var mode: Mode {
        Self.mode(sending: model.isSending, draft: model.draft, working: model.isWorking, hasAttachments: !model.attachments.isEmpty,
                  hasSuggestion: model.visibleSuggestion != nil)
    }

    static func mode(sending: Bool, draft: String, working: Bool, hasAttachments: Bool = false, hasSuggestion: Bool = false) -> Mode {
        if sending { return .sending }
        if hasAttachments || hasSuggestion || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .send }
        if working { return .stop }
        return .idle
    }

    /// Whether a change of mode swaps what the button does or shows (to or from Stop or the spinner). Send and
    /// idle look the same, so typing the first character must not make a quick tap get ignored.
    static func armsTapGuard(from old: Mode, to new: Mode) -> Bool {
        old != new && [old, new].contains { $0 == .stop || $0 == .sending }
    }

    var body: some View {
        let mode = mode
        Button {
            guard Date.now.timeIntervalSince(changedAt) >= 0.6 else { return }
            switch mode {
            case .send: Task { await model.send() }
            case .stop: stops += 1; Task { await model.stop() }
            case .sending, .idle: break
            }
        } label: {
            Group {
                if mode == .sending {
                    ProgressView().controlSize(.small)
                } else {
                    // Filled circle the height of a one-line input, like Messages.
                    Image(systemName: mode == .stop ? "stop.circle.fill" : "arrow.up.circle.fill")
                        .resizable().scaledToFit()
                        .foregroundStyle(mode == .stop ? Color.red : mode == .idle ? Color.secondary.opacity(0.4) : Color.blue)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                }
            }
            .frame(width: side, height: side)
            // The circle keeps its size; the tap area is at least 44 x 44 pt.
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!isOnline || model.isBlocked || mode == .sending || mode == .idle || (mode == .stop && model.isStopping))
        .accessibilityLabel(mode == .stop ? "Stop Claude" : mode == .sending ? "Sending" : model.visibleSuggestion != nil ? "Send suggestion" : "Send")
        .haptic(.impact(weight: .medium), trigger: stops)
        .onChange(of: mode) { old, new in if Self.armsTapGuard(from: old, to: new) { changedAt = .now } }
    }
}
