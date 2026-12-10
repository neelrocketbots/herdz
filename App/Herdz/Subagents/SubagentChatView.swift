import SwiftUI
import HerdzCore

/// A subagent's conversation: a header with its state, time and model, the same rows as the chat, its report as a
/// card at the end, and a composer whose messages the main agent passes on.
struct SubagentChatView: View {
    let model: SubagentChatModel
    /// The parent chat: the summary (from its transcript) and the relayed send. Nil: read-only.
    var main: ChatModel?
    /// Which disclosure rows are open, by item id (the rows are recycled).
    @State private var open: Set<String> = []

    var body: some View {
        let summary = model.agent.flatMap { agent in main?.subagentSummary(agent) }
        let report = summary?.isFinished == true ? summary?.report : nil
        let items = Self.rows(model.transcript.items, report: report)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let agent = model.agent {
                    SubagentHeader(agent: agent, summary: summary, clock: main?.macNow ?? { $0.timeIntervalSince1970 })
                        .padding(.bottom, 4)
                }
                ForEach(items) { item in
                    ChatItemRow(item: item).id(item.id)
                        .onAppear { if item.id == items.first?.id { model.topReached() } }
                }
                if let report, model.isLoaded {
                    SubagentReportCard(report: report, failed: summary?.status == .failed)
                }
                Color.clear.frame(height: 1).id("bottom")
            }
            .padding(.horizontal, 16)
        }
        .background(ChatBackground())
        // Opens on the end, and stays there as it grows; a short conversation sits at the top, under its header.
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .defaultScrollAnchor(.top, for: .alignment)
        .scrollDismissesKeyboard(.interactively)
        .overlay {
            if !model.isLoaded {
                ProgressView().accessibilityLabel("Loading")
            } else if model.transcript.items.isEmpty {
                // Icon first, short copy: a failed read shows the warning, an empty one the people.
                VStack(spacing: 8) {
                    Image(systemName: model.error == nil ? "person.2" : "exclamationmark.triangle").font(.largeTitle)
                    if let error = model.error { Text(error).font(.footnote) }
                }
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(model.error ?? "Nothing yet")
            }
        }
        .safeAreaBar(edge: .bottom) {
            if let main { RelayComposer(main: main, agentID: model.agentID) }
        }
        .environment(\.rowExpansion, RowExpansion(open: open, set: { id, isOpen in
            if isOpen { open.insert(id) } else { open.remove(id) }
        }))
        .environment(\.agentWorking, model.agent?.phase == .running)
        .environment(\.awaitingToolID, model.awaitingToolID)
        .copiedFlashHost()
        .navigationTitle(model.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.run() }
        // Its state, time and tool calls come from the parent's listing: keep it fresh while this screen is open
        // (the chat underneath may not be refreshing while covered).
        .task {
            guard let main else { return }
            while !Task.isCancelled {
                await main.refreshSubagents(tails: main.isBlocked ? .unfinished : .running)
                // Done: that listing was its last change. Nothing on this screen moves after it.
                if model.agent?.phase == .done { break }
                do { try await Task.sleep(for: PollPace.delay(base: ChatModel.subagentInterval, saving: DataSaver.isOn)) } catch { break }
            }
        }
    }

    /// The rows, less the closing reply when the report card shows the same text.
    nonisolated static func rows(_ items: [ChatItem], report: String?) -> [ChatItem] {
        guard let report = report?.trimmingCharacters(in: .whitespacesAndNewlines),
              let i = items.lastIndex(where: { if case .assistant = $0 { true } else { false } }),
              case .assistant(_, let text) = items[i], text.trimmingCharacters(in: .whitespacesAndNewlines) == report else { return items }
        var out = items
        out.remove(at: i)
        return out
    }
}

/// State, time, tool calls, type and model of a subagent, above its conversation.
struct SubagentHeader: View {
    let agent: SubagentState
    let summary: SubagentSummary?
    let clock: (Date) -> TimeInterval
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let status = summary?.status ?? Self.status(agent.phase)
        let type = summary?.type ?? agent.meta?.agentType
        let model = (summary?.model ?? agent.meta?.model).map(ModelContext.displayName)
        let kind = [type, model].compactMap { $0 }.joined(separator: " · ")
        Ticking(running: status == .running && summary?.started != nil) { date in
            let seconds = seconds(status: status, at: date)
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            VStack(alignment: .leading, spacing: 4) {
                layout {
                    HStack(spacing: 6) {
                        SubagentStatusBadge(status: status)
                        Text(ActivityLabels.status(status)).font(.subheadline.weight(.semibold))
                            .foregroundStyle(status == .failed ? Color.needsYou : .primary)
                    }
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
                    ActivityFacts(seconds: seconds, toolUses: summary?.toolUses)
                }
                if !kind.isEmpty { Text(kind).font(.caption).foregroundStyle(.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).card()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([ActivityLabels.status(status), seconds.map(ShortDuration.spoken),
                                 summary?.toolUses.map(ActivityLabels.tools), type.map { "type \($0)" }, model.map { "model \($0)" }]
                .compactMap { $0 }.joined(separator: ", "))
        }
    }

    private func seconds(status: SubagentSummary.Status, at date: Date) -> Int? {
        if status == .running, let started = summary?.started { return max(0, Int(clock(date)) - Int(started)) }
        return summary?.seconds
    }

    nonisolated static func status(_ phase: SubagentPhase) -> SubagentSummary.Status {
        switch phase {
        case .running: .running
        case .quiet: .quiet
        case .done: .done
        }
    }
}

/// What the subagent handed back, set apart at the end of its conversation.
struct SubagentReportCard: View {
    let report: String
    var failed = false
    @Environment(\.githubRepo) private var repo
    @Environment(Preferences.self) private var prefs

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(failed ? "Report · failed" : "Report", systemImage: failed ? "xmark.octagon.fill" : "doc.text")
                .font(.caption.weight(.semibold))
                .foregroundStyle(failed ? Color.needsYou : .secondary)
            ChatMarkdown(text: report, repo: repo, selectable: false, codeTheme: prefs.terminalTheme, copyCode: true).equatable()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12).padding(.leading, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        // An accent edge inside the card's corners: the report, set apart from the replies above it.
        .overlay(alignment: .leading) { Rectangle().fill(Color.accentColor).frame(width: 4).accessibilityHidden(true) }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(failed ? "Report, failed" : "Report")
        .messageActions(report)
    }
}

/// Running, quiet or done, as one icon (labelled for VoiceOver).
struct SubagentPhaseBadge: View {
    let phase: SubagentPhase
    var body: some View { SubagentStatusBadge(status: SubagentHeader.status(phase)) }
}
