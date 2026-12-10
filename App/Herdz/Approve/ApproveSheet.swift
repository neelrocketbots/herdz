import SwiftUI
import UIKit
import HerdzCore

/// The prompt sheet: one card per kind of prompt (permission with notes, plan, question, or the fallback).
struct ApproveSheet: View {
    @Bindable var model: ChatModel
    /// Closes the sheet and shows the raw terminal (for a prompt that can't be answered here); nil where it can't be pushed.
    var openTerminal: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    /// Re-armed whenever the card changes: a tap within `TapGuard.delay` of it is ignored.
    @State private var tapGuard = TapGuard()
    @State private var armed = false
    /// The card the guard was armed for: a tap on any other (one frame before `.task` re-arms) is ignored.
    @State private var guarded: GuardKey?
    /// A note for Allow or Deny; sent with the answer when not blank.
    @State private var note = ""

    /// What the guard is armed for: the prompt, the card (without the fallback's live lines), and whose call it is.
    /// The same command from another agent (another call id), or a new prompt with the same card, re-arms.
    private struct GuardKey: Equatable {
        var prompt: PromptStamp?
        var card: PromptCard
        var target: ApprovalTarget?
    }

    private struct ScreenReadKey: Equatable { var prompt: PromptStamp?; var active: Bool }

    private var notesAllow: Bool {
        if case .permission(_, let notes) = model.prompts.card { notes.allow } else { false }
    }

    private var currentKey: GuardKey {
        GuardKey(prompt: model.shownPrompt, card: model.prompts.card.armingKey, target: model.pendingApproval)
    }
    /// The chat's one in-flight gate: no tap while plain Allow/Deny or a card run works the Mac's input.
    private var canTap: Bool { armed && !model.isAnswering && !model.isRunningPromptCard }

    var body: some View {
        let card = model.prompts.card
        let key = GuardKey(prompt: model.shownPrompt, card: card.armingKey, target: model.pendingApproval)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch card {
                    case .reading:
                        Text("Reading the prompt…").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        subagentLabel(key.target)
                        ProgressView().accessibilityLabel("Reading the prompt")
                    case .permission(let prompt, let notes):
                        permission(prompt, notes: notes, target: key.target, shown: key.prompt)
                    case .plan(let plan):
                        PlanCard(plan: plan, enabled: canTap, target: key.target) { act($0, shown: key.prompt) }
                    case .question(let set):
                        // A lone multiSelect needs the screen to say how it lays out: no steps, no card.
                        if canBuildSteps(set, card: card) {
                            QuestionCard(set: set, enabled: canTap, target: key.target, canChat: canChat(card: card)) { act($0, shown: key.prompt) }
                                .id(promptID(key))
                        } else {
                            fallback(lines: model.prompts.currentScreen?.lines ?? [], canCancel: true, target: key.target, shown: key.prompt)
                        }
                    case .fallback(let lines, let canCancel):
                        fallback(lines: lines, canCancel: canCancel, target: key.target, shown: key.prompt)
                    }
                    if model.isAnswering || model.isRunningPromptCard {
                        // The keys go one by one, each after a screen check: say it is under way.
                        ProgressView().frame(maxWidth: .infinity, minHeight: 44).accessibilityLabel("Sending")
                    } else if let error = model.approveError ?? model.prompts.error {
                        Text(error).font(.footnote.weight(.semibold)).foregroundStyle(Color.needsYou)
                        // A card that refused keeps its buttons; the Mac is one tap away (the fallback has its own).
                        if !card.isFallback, let openTerminal {
                            PromptButton(title: "Terminal", symbol: "apple.terminal", spoken: "Open terminal", action: openTerminal)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            // A drag puts the keyboard away, so it never hides the buttons for long (AX5).
            .scrollDismissesKeyboard(.interactively)
            .onAppear { model.clearApproveError(); model.prompts.clearError() }
            .onChange(of: model.approveError) { _, error in
                if let error { AccessibilityNotification.Announcement(error).post() }
            }
            .onChange(of: model.prompts.error) { _, error in
                if let error { AccessibilityNotification.Announcement(error).post() }
            }
            .onChange(of: model.shownPrompt) { _, _ in note = "" }
            // The field went away: its note goes too, so it can't hold Allow or Deny back unseen.
            .onChange(of: notesAllow) { _, allow in if !allow { note = "" } }
            .haptic(.error, trigger: model.approveError ?? model.prompts.error) { _, error in error != nil }
            .navigationTitle("Claude needs you")
            .navigationSubtitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Not an xmark: that means Deny on this sheet. This only puts the prompt off.
                    Button { dismiss() } label: { Label("Later", systemImage: "chevron.down") }
                }
            }
        }
        .copiedFlashHost()
        .presentationDetents(detents(card))
        .task(id: key) {
            tapGuard = TapGuard()
            guarded = key
            armed = false
            try? await Task.sleep(for: TapGuard.delay)
            // A newer card cancelled this wait and armed its own guard.
            guard !Task.isCancelled else { return }
            armed = true
        }
        // The screen, for the cards' digits and notes and the fallback: at once for each prompt, then every 2 s while
        // the app is active, stretching to 8 s while it stays the same (`PollPace`). A new prompt restarts this.
        .task(id: ScreenReadKey(prompt: model.shownPrompt, active: scenePhase == .active)) {
            guard scenePhase == .active else { return }
            var unchanged = 0
            while !Task.isCancelled {
                unchanged = await model.prompts.readScreen() ? 0 : unchanged + 1
                let wait = PollPace.delay(base: TerminalFooter.refreshInterval, unchanged: unchanged, saving: DataSaver.isOn)
                do { try await Task.sleep(for: wait) } catch { break }
            }
        }
    }

    @ViewBuilder private func subagentLabel(_ target: ApprovalTarget?) -> some View {
        if case .subagent(_, let description) = target?.source {
            SubagentAskLabel(description: description)
        }
    }

    /// Whether the core can build the keys for a valid answer to this set on the screen as read now.
    private func canBuildSteps(_ set: QuestionSet, card: PromptCard) -> Bool {
        guard set.questions.count == 1, set.questions[0].multiSelect else { return true }
        return PromptSteps.make(.answer([.multi([1], other: nil)]), card: card, screen: model.prompts.currentScreen) != nil
    }

    private func canChat(card: PromptCard) -> Bool {
        PromptSteps.make(.chatAboutQuestion, card: card, screen: model.prompts.currentScreen) != nil
    }

    /// A new prompt (or another agent's call) starts the card afresh: no draft carries over.
    private func promptID(_ key: GuardKey) -> String {
        "\(key.prompt?.statusMs.map(String.init) ?? "-")|\(key.prompt?.msg ?? "-")|\(key.target?.call.id ?? "-")"
    }

    @ViewBuilder private func fallback(lines: [String], canCancel: Bool, target: ApprovalTarget?, shown: PromptStamp?) -> some View {
        FallbackCard(lines: lines, canCancel: canCancel, enabled: canTap, openTerminal: openTerminal, target: target) {
            act(.cancel, shown: shown)
        }
        #if DEBUG
        // Diagnostics only on request: they are not product UI (`-herdzDebugPromptFacts`).
        if ProcessInfo.processInfo.arguments.contains("-herdzDebugPromptFacts") {
            Text(model.debugPromptFacts)
                .font(.system(.caption2, design: .monospaced)).foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        #endif
    }

    @ViewBuilder private func permission(_ prompt: ApprovalPrompt, notes: PermissionNotes, target: ApprovalTarget?,
                                         shown: PromptStamp?) -> some View {
        let rule = PermissionNoteRule(typed: note, notes: notes)
        let withNote = rule.hasNote
        Text(prompt.question).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
        subagentLabel(target)
        ApprovalRequestCard(prompt: prompt, cwd: model.previewCwd)
        if notes.allow { NoteField(text: $note, placeholder: "Note", spoken: "Note for Claude") }
        // The decisions sit after the whole request, never over it: reaching Allow means scrolling past it.
        VStack(spacing: 8) {
            ForEach(prompt.decisions, id: \.self) { d in
                PromptButton(title: ApprovalPrompt.label(d),
                             symbol: d == .yes ? (withNote ? "checkmark.message" : "checkmark") : (withNote ? "exclamationmark.message" : "xmark"),
                             role: d == .yes ? .allow : .deny,
                             spoken: withNote ? "\(ApprovalPrompt.label(d)) with note" : nil) {
                    Task { await answer(d, shown: shown, unwritten: prompt.unwritten) }
                }
                .disabled(!canTap || !rule.offers(d))
                .accessibilityHint(rule.offers(d) ? "" : "Clear the note to deny")
            }
            if prompt.decisions.contains(where: { !rule.offers($0) }) {
                Text("Clear the note to deny.").font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.top, 4)
    }

    private func detents(_ card: PromptCard) -> Set<PresentationDetent> {
        switch card {
        // Large whenever the request might not fit above the fold at medium.
        case .permission(let prompt, _):
            prompt.opensLarge(accessibilitySize: typeSize.isAccessibilitySize) ? [.large] : [.medium, .large]
        case .reading: [.medium, .large]
        case .plan, .question, .fallback: [.large]
        }
    }

    /// `unwritten`: the screen-bound call as drawn, its block included; answered only while the card is still it.
    private func answer(_ d: ApprovalDecision, shown: PromptStamp?, unwritten: UnwrittenCall?) async {
        // The same rule as the disabled look, checked at the tap: the look can lag a frame behind.
        guard guarded == currentKey, tapGuard.allows() else { return }
        // Only a note whose field is on show counts (the same rule as the buttons).
        let notes: PermissionNotes = if case .permission(_, let n) = model.prompts.card { n } else { PermissionNotes(allow: false, deny: false) }
        let text = PermissionNoteRule(typed: note, notes: notes).note
        if !text.isEmpty {
            if await model.prompts.perform(d == .yes ? .allowWithNote(text) : .denyWithNote(text), shown: shown, unwritten: unwritten) { dismiss() }
            return
        }
        // false: the prompt changed; stay open to show the refreshed request and model.approveError.
        if await model.approve(d, unwritten: unwritten) { dismiss() }
    }

    /// Runs a card action on the prompt as drawn (`shown`): refused if another prompt has replaced it.
    private func act(_ action: PromptAction, shown: PromptStamp?) {
        Task {
            guard guarded == currentKey, tapGuard.allows() else { return }
            if await model.prompts.perform(action, shown: shown) { dismiss() }
        }
    }
}

/// Which note goes with Allow or Deny: only one typed into a field on show (a hidden field's note never counts).
struct PermissionNoteRule {
    /// The note to send, on one line; empty when none counts.
    let note: String
    let notes: PermissionNotes

    init(typed: String, notes: PermissionNotes) {
        self.notes = notes
        note = notes.allow ? PromptText.singleLine(typed) : ""
    }

    var hasNote: Bool { !note.isEmpty }

    /// Whether `decision` can be tapped: without a note always; with one, only where the prompt takes it.
    func offers(_ decision: ApprovalDecision) -> Bool {
        !hasNote || (decision == .yes ? notes.allow : notes.deny)
    }
}

/// The request in full: tool, diff counts, the command or path (with Copy), and the diff (or, for a call not written
/// yet, the Mac's prompt).
struct ApprovalRequestCard: View {
    let prompt: ApprovalPrompt
    /// The chat's working folder: a file inside it shows relative to it.
    var cwd: String? = nil
    @State private var copies = 0
    /// A long path shows its start and end; a tap shows it all.
    @State private var pathExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let tool = prompt.tool { Text(tool).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                if let stats = prompt.diffStats, let spoken = prompt.spokenDiffStats {
                    Text(stats).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityLabel(spoken)
                }
                if prompt.isTruncated {
                    Label("Cut short", systemImage: "scissors")
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.needsYou)
                        .accessibilityLabel("Cut short. Check it on your Mac.")
                }
                Spacer()
                if let target = prompt.target {
                    Button { UIPasteboard.general.string = target; copies += 1 } label: {
                        Image(systemName: copies > 0 ? "checkmark" : "doc.on.doc")
                            .contentTransition(.symbolEffect(.replace))
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel(copies > 0 ? "Copied" : "Copy").buttonStyle(.borderless)
                    .haptic(.success, trigger: copies)
                }
            }
            if let target = prompt.target {
                if prompt.targetIsPath {
                    // A command is always shown whole; a path may be cut in the middle (the file name stays), and
                    // VoiceOver and Copy get it in full.
                    Text(FilePaths.relative(target, to: cwd) ?? target)
                        .font(.callout.monospaced())
                        .lineLimit(pathExpanded ? nil : 2).truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentShape(Rectangle())
                        .onTapGesture { pathExpanded.toggle() }
                        .accessibilityLabel(target)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityHint(pathExpanded ? "" : "Shows the whole path")
                } else {
                    Text(target).font(.callout.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !prompt.diff.isEmpty { DiffView(lines: prompt.diff) }
            // A call not written yet: the request is what the Mac's prompt shows, verbatim.
            if !prompt.screenLines.isEmpty {
                DialogText(lines: prompt.screenLines).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }
}

/// Says that a subagent, not the main agent, is asking.
struct SubagentAskLabel: View {
    let description: String?
    var body: some View {
        Label(description ?? "Subagent", systemImage: "person.2.fill")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .accessibilityLabel(SubagentLabels.asked(description: description))
    }
}
