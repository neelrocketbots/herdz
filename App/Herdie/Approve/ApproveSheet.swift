import SwiftUI
import UIKit
import HerdieCore

struct ApproveSheet: View {
    @Bindable var model: ChatModel
    /// Opens the raw terminal when the request can't be read here; nil where it can't be pushed.
    var openTerminal: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Re-armed whenever the request changes: a tap within `TapGuard.delay` of it is ignored.
    @State private var tapGuard = TapGuard()
    @State private var armed = false
    /// The request the guard was armed for: a tap on any other (one frame before `.task` re-arms) is ignored.
    @State private var guarded: GuardKey?

    /// What the guard is armed for: the request as shown, and whose call it is. The same command from another
    /// agent (another call id) re-arms.
    private struct GuardKey: Equatable {
        var prompt: ApprovalPrompt
        var target: ApprovalTarget?
    }

    private var currentKey: GuardKey {
        let target = model.pendingApproval
        return GuardKey(prompt: ApprovalPrompt(pending: target?.call, isReading: model.isReadingPrompt), target: target)
    }

    var body: some View {
        let key = currentKey
        let prompt = key.prompt
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(prompt.question).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    if case .subagent(_, let description) = key.target?.source {
                        SubagentAskLabel(description: description)
                    }
                    switch prompt.status {
                    case .ready:
                        ApprovalRequestCard(prompt: prompt)
                    case .reading:
                        ProgressView().accessibilityLabel("Reading the prompt")
                    case .unreadable:
                        // The question already says it couldn't be read: the way forward is the terminal itself.
                        if let openTerminal {
                            Button(action: openTerminal) {
                                Label("Terminal", systemImage: "terminal")
                                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("Open terminal")
                        }
                    }
                    if let error = model.approveError { Text(error).font(.footnote.weight(.semibold)).foregroundStyle(.orange) }
                    // The decisions sit after the whole request, never over it: reaching Allow means scrolling past it.
                    VStack(spacing: 8) {
                        ForEach(prompt.decisions, id: \.self) { d in
                            Button { Task { await answer(d) } } label: {
                                Label(ApprovalPrompt.label(d), systemImage: d == .no ? "xmark" : "checkmark")
                                    .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                                    .foregroundStyle(Color(rgb: d == .no ? Palette.denyText : Palette.allowText))
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color(rgb: d == .no ? Palette.denyFill : Palette.allowFill))
                            .disabled(model.isAnswering || !armed)
                        }
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .onAppear { model.clearApproveError() }
            .onChange(of: model.approveError) { _, error in
                if let error { AccessibilityNotification.Announcement(error).post() }
            }
            .sensoryFeedback(.error, trigger: model.approveError) { _, error in error != nil }
            .navigationTitle("Claude needs you")
            .navigationSubtitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Label("Later", systemImage: "xmark") }
                }
            }
        }
        // Large whenever the request might not fit above the fold at medium.
        .presentationDetents(prompt.opensLarge(accessibilitySize: typeSize.isAccessibilitySize) ? [.large] : [.medium, .large])
        .task(id: key) {
            tapGuard = TapGuard()
            guarded = key
            armed = false
            try? await Task.sleep(for: TapGuard.delay)
            // A newer request cancelled this wait and armed its own guard.
            guard !Task.isCancelled else { return }
            armed = true
        }
    }

    private func answer(_ d: ApprovalDecision) async {
        // The same rule as the disabled look, checked at the tap: the look can lag a frame behind.
        guard guarded == currentKey, tapGuard.allows() else { return }
        // false: the prompt changed; stay open to show the refreshed request and model.approveError.
        if await model.approve(d) { dismiss() }
    }
}

/// The request in full: tool, diff counts, the command or path (with Copy), and the diff.
struct ApprovalRequestCard: View {
    let prompt: ApprovalPrompt
    @State private var copies = 0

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
                        .font(.caption.weight(.semibold)).foregroundStyle(.orange)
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
                    .sensoryFeedback(.success, trigger: copies)
                }
            }
            if let target = prompt.target {
                Text(target).font(.callout.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if !prompt.diff.isEmpty { DiffView(lines: prompt.diff) }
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
