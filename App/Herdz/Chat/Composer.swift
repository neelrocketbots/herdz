import SwiftUI
import PhotosUI
import UIKit
import HerdzCore

/// The chat's input: one floating glass card. Top to bottom: the screen's notices (`notices`), the composer's own
/// (send error, microphone, dictation undo), the slash list, attachments, the key row, `approve`, then the input
/// row: + (pictures, keys), the field, and one trailing button that is the mic while the input is empty and Send
/// once it holds something. Stop lives in the top bar's More menu.
struct Composer<Notices: View, Approve: View>: View {
    @Bindable var model: ChatModel
    @Environment(Preferences.self) private var prefs
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var focused: FocusState<Bool>.Binding
    /// False while the link to the Mac is down: Send waits (the draft stays).
    var isOnline = true
    @Bindable var dictation: Dictation
    private let notices: Notices
    private let approve: Approve
    static var bashPink: Color { ComposerStyle.bashPink }
    @State private var picked: [PhotosPickerItem] = []
    @State private var showPicker = false
    @State private var pasteboardHasImage = UIPasteboard.general.hasImages
    @State private var undo: DictationUndo?
    @State private var gesture = DictationGesture()
    @State private var starts = 0
    @State private var locks = 0
    @State private var cancels = 0
    private var isBashMode: Bool { model.draft.hasPrefix("!") }

    init(model: ChatModel, focused: FocusState<Bool>.Binding, isOnline: Bool = true, dictation: Dictation,
         @ViewBuilder notices: () -> Notices, @ViewBuilder approve: () -> Approve) {
        self.model = model; self.focused = focused; self.isOnline = isOnline; self.dictation = dictation
        self.notices = notices(); self.approve = approve()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ComposerStyle.cardRadius, style: .continuous)
        VStack(spacing: 8) {
            notices
            if let error = model.error, error != ActionError.offline.message {
                ComposerNotice(symbol: "exclamationmark.triangle.fill", tint: .needsYou) { Text(error) }
            }
            if let problem = dictation.problem, !dictation.isRecording {
                MicProblemNotice(problem: problem) { dictation.problem = nil }
            }
            if let undo, undo.canUndo(current: model.draft), !dictation.isRecording {
                DictationUndoRow(undo: undo) { model.draft = undo.before; self.undo = nil }
            }
            if dictation.isRecording {
                Text(dictation.transcript.isEmpty ? "Listening…" : dictation.transcript)
                    .foregroundStyle(dictation.transcript.isEmpty ? .secondary : .primary)
                    .lineLimit(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.top, 4)
                    // Clear of the lock that rises above the mic while it is held.
                    .padding(.trailing, gesture.phase == .holding ? 44 : 0)
                    .accessibilityLabel(dictation.transcript.isEmpty ? "Listening" : "Heard: \(dictation.transcript)")
            }
            let matches = model.slashMatches
            if !matches.isEmpty {
                SlashList(commands: matches) { model.pickCommand($0) }
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            }
            if !model.attachments.isEmpty {
                AttachmentStrip(model: model)
            }
            if prefs.chatKeyRowShown {
                ChatKeyRow(model: model, items: prefs.keyBar)
                    .disabled(!isOnline)
                    .transition(.opacity)
            }
            approve
            inputRow
        }
        .padding(8)
        .glassEffect(.regular, in: shape)
        // `!` runs the rest as a shell command on the Mac (Claude Code's bash mode): pink, as in the terminal.
        .overlay {
            shape.strokeBorder(ComposerStyle.bashPink, lineWidth: 1.5)
                .opacity(isBashMode ? 1 : 0)
                .allowsHitTesting(false)
        }
        .animation(.easeOut(duration: 0.15), value: isBashMode)
        .animation(.easeOut(duration: 0.15), value: model.slashMatches.isEmpty)
        .animation(.easeOut(duration: 0.15), value: prefs.chatKeyRowShown)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: dictation.isRecording)
        .padding(.horizontal, 12).padding(.bottom, 4)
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
        .photosPicker(isPresented: $showPicker, selection: $picked, maxSelectionCount: max(1, room), matching: .images)
        // Swipe down on the input to hide the keyboard (the list also dismisses it interactively).
        .simultaneousGesture(
            DragGesture(minimumDistance: 20).onEnded { g in
                if g.translation.height > 30, abs(g.translation.height) > abs(g.translation.width) {
                    focused.wrappedValue = false
                }
            }
        )
        .onDisappear { dictation.cancel(); gesture = DictationGesture() }
        #if DEBUG
        .task { previewDictation() }
        #endif
        .haptic(.impact(weight: .medium), trigger: starts)
        .haptic(.impact(weight: .light), trigger: locks)
        .haptic(.warning, trigger: cancels)
    }

    #if DEBUG
    /// Screenshot states for `-herdzPreviewDictation`.
    private func previewDictation() {
        guard let kind = PreviewScreen.argument(after: "-herdzPreviewDictation") else { return }
        let heard = "Yes, and cap the backoff at thirty seconds so it doesn’t"
        let levels: [Float] = [0.2, 0.3, 0.5, 0.7, 0.4, 0.3, 0.6, 0.9, 0.65, 0.35, 0.25, 0.45, 0.8, 0.95, 0.55, 0.3, 0.4, 0.7, 0.5, 0.3, 0.2, 0.35]
        switch kind {
        case "recording", "locked":
            _ = gesture.touchDown()
            if kind == "locked" { _ = gesture.drag(dx: 0, dy: -DictationGesture.lockDistance); _ = gesture.touchUp(heldFor: 1) }
            dictation.previewRecording(transcript: heard, levels: levels, since: .now - 7)
        case "transcribed":
            let after = heard + " stall the queue."
            model.draft = after
            undo = DictationUndo(before: "", after: after, duration: 9)
        case "denied":
            dictation.problem = .denied
        default: break
        }
    }
    #endif

    /// What the mic's gesture asks for. Dictation writes the draft; with Send after dictation on, a stop then sends it.
    private func handle(_ effect: DictationGesture.Effect) {
        switch effect {
        case .none: break
        case .start:
            Task {
                let (ready, asked) = await dictation.prepare()
                // The permission alerts took over this press: start on the next one.
                guard ready, !asked, gesture.phase != .idle else { _ = gesture.cancel(); return }
                do {
                    try dictation.start()
                    if dictation.isRecording { starts += 1; focused.wrappedValue = false } else { _ = gesture.cancel() }
                } catch {
                    _ = gesture.cancel()
                    dictation.problem = .unavailable
                }
            }
        case .lock:
            locks += 1
        case .cancel:
            dictation.cancel()
            cancels += 1
        case .stop:
            let started = dictation.startedAt ?? .now
            Task {
                let spoken = await dictation.finish()
                let before = model.draft
                let after = DictationUndo.merge(before, spoken)
                guard after != before else { return }
                model.draft = after
                undo = DictationUndo(before: before, after: after, duration: Date.now.timeIntervalSince(started))
                // Checked after the last words: the link or a prompt may have changed while it listened.
                if DictationSend.shouldSend(enabled: prefs.sendAfterDictation, effect: effect, spoken: spoken,
                                            isOnline: model.isOnline, isBlocked: model.isBlocked) {
                    undo = nil
                    await model.send()
                }
            }
        }
    }

    private var room: Int { max(0, ImageUploadPolicy.maxImages - model.attachments.count) }

    @ViewBuilder private var inputRow: some View {
        HStack(alignment: .bottom, spacing: 6) {
            if dictation.isRecording {
                DictationBar(dictation: dictation, gesture: gesture) { handle(gesture.cancel()) }
            } else {
                plusMenu
                field
            }
            TrailingButton(model: model, isOnline: isOnline, dictation: dictation, gesture: $gesture, handle: handle)
        }
    }

    /// One + for pictures (the photo library, and Paste while the clipboard holds an image) and the key row.
    private var plusMenu: some View {
        Menu {
            Button { showPicker = true } label: { Label("Photos", systemImage: "photo.on.rectangle") }
                .disabled(model.isBlocked || room == 0)
            if pasteboardHasImage, !model.isBlocked, room > 0 {
                PasteButton(payloadType: ImagePayload.self) { payloads in
                    ImageLoading.add(payloads, to: model)
                }
            }
            Section {
                Toggle(isOn: Binding(get: { prefs.chatKeyRowShown }, set: { shown in
                    prefs.chatKeyRowShown = shown
                    if !shown { model.modifiers = ModifierLatch() }
                })) { Label("Keys", systemImage: "keyboard") }
            }
        } label: {
            Image(systemName: "plus").font(.title3.weight(.medium)).dynamicTypeSize(...ComposerStyle.iconSizeCap)
                .frame(width: 44, height: 44)
                .background(.fill.tertiary, in: .circle)
                .contentShape(.circle)
        }
        .tint(.primary)
        .accessibilityLabel("Add")
        .accessibilityHint("Photos, paste an image, or show keys")
        .accessibilityValue(prefs.chatKeyRowShown ? "Keys shown" : "")
    }

    private var placeholder: String {
        if model.isBlocked { return "Waiting for approval" }
        if let suggestion = model.visibleSuggestion { return suggestion }
        guard dictation.problem == nil else { return "Reply to Claude" }
        return prefs.sendAfterDictation ? "Reply or hold to talk and send" : "Reply to Claude or hold to talk"
    }

    private var field: some View {
        ZStack(alignment: .trailing) {
            TextField(placeholder, text: $model.draft, axis: .vertical)
                .lineLimit(1...6)
                .padding(.vertical, 11).padding(.horizontal, 6)
                // Room for the insert button, so the suggestion doesn't run under it.
                .padding(.trailing, model.visibleSuggestion != nil ? 38 : 0)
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
        .frame(maxWidth: .infinity, minHeight: 44)
    }
}

enum ComposerStyle {
    static let bashPink = Color(red: 1, green: 0.42, blue: 0.71)
    static let cardRadius: CGFloat = 28
    /// The + and mic icons follow Dynamic Type up to this size, so the input keeps room; targets stay at least 44 pt.
    static let iconSizeCap = DynamicTypeSize.accessibility2
}

/// A notice inside the composer card: an icon, a line or two of text, and an optional action.
struct ComposerNotice<Content: View, Trailing: View>: View {
    let symbol: String
    var tint: Color = .secondary
    @ViewBuilder var content: Content
    @ViewBuilder var trailing: Trailing

    init(symbol: String, tint: Color = .secondary, @ViewBuilder content: () -> Content, @ViewBuilder trailing: () -> Trailing) {
        self.symbol = symbol; self.tint = tint; self.content = content(); self.trailing = trailing()
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // At accessibility sizes the text takes the whole width and the actions go under it.
        let large = typeSize.isAccessibilitySize
        let layout = large ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            if !large {
                Image(systemName: symbol).font(.body).foregroundStyle(tint).accessibilityHidden(true)
                    .frame(width: 24)
            }
            content
                .font(.subheadline).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            HStack(spacing: 0) { trailing }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 6)
        .frame(minHeight: 44)
        .background(.fill.tertiary, in: .rect(cornerRadius: 20, style: .continuous))
    }
}

extension ComposerNotice where Trailing == EmptyView {
    init(symbol: String, tint: Color = .secondary, @ViewBuilder content: () -> Content) {
        self.init(symbol: symbol, tint: tint, content: content) { EmptyView() }
    }
}

/// A text action at a notice's end ("Retry", "Settings"): accent, 44 pt.
struct NoticeAction: View {
    let title: String
    var label: String?
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold)).padding(.horizontal, 8)
                .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentInk)
        .accessibilityLabel(label ?? title)
    }
}

/// The link to the Mac, inside the composer card: "Reconnecting…" and why, with Retry; also "Connecting…" and
/// "Not connected". Not orange: that colour means an agent needs you. VoiceOver reads the title, then why.
struct ConnectionNoticePanel: View {
    let notice: ConnectionNotice
    let retry: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ComposerNotice(symbol: "wifi.slash") {
            VStack(alignment: .leading, spacing: 1) {
                Text(notice.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                // The mapped copy ("Can't reach Mac. Is Tailscale on?", …), verbatim.
                if let detail = notice.detail { Text(detail).lineLimit(typeSize.isAccessibilitySize ? 2 : 3) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(notice.spoken)
        } trailing: {
            if notice.offersRetry { NoticeAction(title: "Retry", label: "Retry now", action: retry) }
        }
    }
}

/// Microphone or speech recognition is off for Herdz, or this iPhone has no on-device recogniser.
private struct MicProblemNotice: View {
    let problem: Dictation.Problem
    let close: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        ComposerNotice(symbol: "mic.slash") {
            switch problem {
            case .denied: Text("Herdz can’t use the microphone. Turn it on in Settings to dictate.")
            case .unavailable: Text("Dictation isn’t available for this language on this iPhone.")
            }
        } trailing: {
            if problem == .denied, let url = URL(string: UIApplication.openSettingsURLString) {
                NoticeAction(title: "Settings", label: "Open Settings") { openURL(url) }
            }
            Button(action: close) {
                Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .frame(width: 44, height: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
    }
}

/// After a dictation: how long it was, and Undo while the draft is as the dictation left it.
private struct DictationUndoRow: View {
    let undo: DictationUndo
    let action: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "mic").accessibilityHidden(true)
            Text("Dictated \(DictationUndo.clock(undo.duration))")
                .accessibilityLabel("Dictated, \(Int(undo.duration.rounded())) seconds")
            Spacer(minLength: 4)
            Button(action: action) {
                Label("Undo", systemImage: "arrow.uturn.backward").font(.footnote.weight(.semibold))
                    .padding(.horizontal, 8).frame(minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentInk)
            .accessibilityLabel("Undo dictation")
        }
        .font(.footnote).foregroundStyle(.secondary)
        .padding(.leading, 10)
    }
}

/// While dictating, in place of + and the field: a red dot and the time, the waveform, and how to cancel.
private struct DictationBar: View {
    let dictation: Dictation
    let gesture: DictationGesture
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                HStack(spacing: 6) {
                    Circle().fill(.red).frame(width: 8, height: 8)
                    Text(DictationUndo.clock(ctx.date.timeIntervalSince(dictation.startedAt ?? ctx.date)))
                        .font(.subheadline.monospacedDigit()).fixedSize()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Recording")
            Waveform(levels: dictation.levels).frame(height: 28).accessibilityHidden(true)
            if gesture.phase == .holding {
                Label("Slide to cancel", systemImage: "chevron.left")
                    .labelStyle(.titleAndIcon).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    .fixedSize().layoutPriority(1)
                    .opacity(1 - gesture.cancelProgress)
                    .accessibilityHidden(true)
            } else {
                Button("Cancel", action: cancel)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentInk)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Cancel dictation")
            }
        }
        .padding(.leading, 10)
        // The held mic grows: keep the hint out from under it.
        .padding(.trailing, gesture.phase == .holding ? 10 : 0)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }
}

/// Bars for the last input levels, newest at the right.
private struct Waveform: View {
    let levels: [Float]
    var body: some View {
        Canvas { ctx, size in
            let bar: CGFloat = 3, gap: CGFloat = 2.5
            let count = Int((size.width + gap) / (bar + gap))
            let recent = Array(levels.suffix(count))
            let pad = count - recent.count
            for i in 0..<count {
                let level = i < pad ? 0 : CGFloat(recent[i - pad])
                let h = max(3, level * size.height)
                let rect = CGRect(x: CGFloat(i) * (bar + gap), y: (size.height - h) / 2, width: bar, height: h)
                ctx.fill(Path(roundedRect: rect, cornerRadius: bar / 2), with: .color(i < pad ? Color.accentInk.opacity(0.3) : Color.accentInk))
            }
        }
    }
}

/// The input row's last button. Empty input: the mic (hold to talk). Text, a picture or a suggestion: Send.
/// Just tapped: a spinner while the send call is in flight, disabled so a double tap can't send twice.
struct TrailingButton: View {
    @Bindable var model: ChatModel
    var isOnline = true
    @Bindable var dictation: Dictation
    @Binding var gesture: DictationGesture
    let handle: (DictationGesture.Effect) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// When the icon last changed: taps in the next 600 ms are ignored, so a tap meant for the old icon
    /// doesn't land on the new one.
    @State private var changedAt = Date.distantPast

    enum Mode: Equatable { case mic, send, sending }

    private var mode: Mode {
        Self.mode(sending: model.isSending, draft: model.draft, hasAttachments: !model.attachments.isEmpty,
                  hasSuggestion: model.visibleSuggestion != nil, dictating: dictation.isRecording || gesture.phase != .idle)
    }

    nonisolated static func mode(sending: Bool, draft: String, hasAttachments: Bool = false, hasSuggestion: Bool = false, dictating: Bool = false) -> Mode {
        if dictating { return .mic }
        if sending { return .sending }
        if hasAttachments || hasSuggestion || !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .send }
        return .mic
    }

    /// Whether a change of mode swaps what the button does in a way a stray tap could regret (to or from the
    /// spinner). Mic and Send swap on the first character typed, so a quick tap then must still send.
    nonisolated static func armsTapGuard(from old: Mode, to new: Mode) -> Bool {
        old != new && [old, new].contains(.sending)
    }

    var body: some View {
        let mode = mode
        Group {
            switch mode {
            case .mic: MicButton(model: model, dictation: dictation, gesture: $gesture, handle: handle)
            case .send, .sending: sendButton(mode)
            }
        }
        .onChange(of: mode) { old, new in if Self.armsTapGuard(from: old, to: new) { changedAt = .now } }
    }

    private func sendButton(_ mode: Mode) -> some View {
        let disabled = !isOnline || model.isBlocked || mode == .sending
        return Button {
            guard Date.now.timeIntervalSince(changedAt) >= 0.6, mode == .send else { return }
            Task { await model.send() }
        } label: {
            ZStack {
                Circle().fill(Color.accentFill)
                if mode == .sending {
                    ProgressView().controlSize(.small).tint(.white)
                } else {
                    Image(systemName: "arrow.up").font(.body.weight(.semibold)).foregroundStyle(.white)
                        .dynamicTypeSize(...ComposerStyle.iconSizeCap)
                }
            }
            .frame(width: 44, height: 44)
            .opacity(disabled && mode != .sending ? 0.45 : 1)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(mode == .sending ? "Sending" : model.visibleSuggestion != nil && model.draft.isEmpty ? "Send suggestion" : "Send")
        .transition(reduceMotion ? .opacity : .scale(scale: 0.7).combined(with: .opacity))
    }
}

/// Hold to talk; slide left to cancel, up to lock; a quick tap starts and the next tap ends. VoiceOver: activate toggles.
/// The gesture's effects run in `Composer.handle`.
struct MicButton: View {
    @Bindable var model: ChatModel
    @Environment(Preferences.self) private var prefs
    @Bindable var dictation: Dictation
    @Binding var gesture: DictationGesture
    let handle: (DictationGesture.Effect) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pressedAt: Date?

    var body: some View {
        let phase = gesture.phase
        let off = model.isBlocked || dictation.problem != nil
        ZStack {
            Circle().fill(phase == .idle ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(Color.accentFill))
            // Locked, the next tap ends it: with Send after dictation, that tap sends.
            Image(systemName: phase == .locked ? (prefs.sendAfterDictation ? "arrow.up" : "stop.fill") : off ? "mic.slash" : "mic")
                .font(.title3.weight(.medium)).dynamicTypeSize(...ComposerStyle.iconSizeCap)
                .foregroundStyle(phase == .idle ? (off ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary)) : AnyShapeStyle(.white))
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        }
        .frame(width: 44, height: 44)
        .scaleEffect(phase == .holding && !reduceMotion ? 1.3 : 1)
        .animation(reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.3), value: phase)
        .overlay(alignment: .bottom) {
            if phase == .holding {
                // Slide up to here to lock.
                VStack(spacing: 6) {
                    Image(systemName: "lock")
                    Image(systemName: "chevron.up").font(.caption2.weight(.semibold))
                }
                .font(.footnote).foregroundStyle(.secondary)
                .padding(.vertical, 10).frame(width: 40)
                .glassEffect(.regular, in: .capsule)
                .offset(y: -70)
                .transition(.opacity)
                .accessibilityHidden(true)
            }
        }
        .contentShape(.circle)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { v in
                    if pressedAt == nil {
                        pressedAt = .now
                        // The dimmed mic: ask again (access may have been turned on in Settings meanwhile).
                        if dictation.problem != nil, !model.isBlocked { Task { _ = await dictation.prepare() } }
                        guard !off else { return }
                        handle(gesture.touchDown())
                    }
                    guard !off else { return }
                    handle(gesture.drag(dx: v.translation.width, dy: v.translation.height))
                }
                .onEnded { _ in
                    guard let at = pressedAt else { return }
                    pressedAt = nil
                    handle(gesture.touchUp(heldFor: Date.now.timeIntervalSince(at)))
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(phase == .idle ? "Dictate" : prefs.sendAfterDictation ? "Stop dictating and send" : "Stop dictating")
        .accessibilityHint(phase == .idle ? (off ? "Unavailable"
            : prefs.sendAfterDictation ? "Hold to talk and let go to send, or double-tap to start and again to send"
            : "Hold to talk, or double-tap to start and again to stop") : "")
        .accessibilityAction { guard !off || phase != .idle else { return }; handle(gesture.toggle()) }
        .accessibilityAction(named: "Cancel dictation") { handle(gesture.cancel()) }
    }
}
