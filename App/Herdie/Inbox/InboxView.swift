import SwiftUI
import HerdieCore

/// Agents by what needs you: Needs you, Working, Done (unseen), Idle (three, then "Show N more").
struct InboxView: View {
    @Environment(AppModel.self) private var model
    @State private var inbox = InboxModel()
    @State private var showAllIdle = false

    var body: some View {
        let searching = !inbox.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let sections = inbox.sections
        let idle = Inbox.idleRows(sections.idle, expanded: showAllIdle, searching: searching)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if case .connecting = model.connectionState {
                    ProgressView().accessibilityLabel("Connecting").frame(maxWidth: .infinity)
                }
                failureCard
                needsYouSection(sections.needsYou)
                section("Working", .blue, sections.working)
                section("Done", .done, sections.done, state: .done)
                section("Idle", .secondary, idle.shown)
                if idle.hidden > 0 {
                    Button("Show \(idle.hidden) more") { withAnimation { showAllIdle = true } }
                        .font(.footnote.weight(.semibold)).padding(.horizontal, 6)
                }
                section("Terminals", .secondary, sections.terminals)
                if sections.isEmpty {
                    if model.connectionState == .connected {
                        Text(searching ? "No terminal matches “\(inbox.query)”." : "No Claude agents running in Herdr.")
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 40)
                    } else if case .failed = model.connectionState {
                    } else if model.connectionState != .connecting {
                        SpacesEmptyView(state: SpacesEmpty.kind(for: model.connectionState))
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .refreshable { await model.refresh() }
        .background(AppBackground())
        // No band behind the title: the reconnecting banner otherwise turns the bar's edge hard.
        .scrollEdgeEffectStyle(.soft, for: .top)
        .safeAreaInset(edge: .top) {
            ConnectionBanner(notice: ConnectionNotice.make(for: model.connectionState, includeConnecting: false, includeFailure: false)) {
                Task { await model.restartConnection() }
            }
        }
        .searchable(text: $inbox.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Jump to a terminal…")
        .navigationTitle("Inbox")
        .task { await inbox.run(store: model.store) }
        // Inline, always: the always-visible search drawer lays the title out inline, and `.automatic` flipped
        // it to large once scrolled. Search stays in view.
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsButton() } }
    }

    @ViewBuilder
    private func section(_ title: String, _ color: Color, _ rows: [InboxRow], state: StateSymbol? = nil) -> some View {
        if !rows.isEmpty {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(color).padding(.horizontal, 6)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    NavigationLink(value: row.isAgent ? Route.chat(row.id) : Route.terminal(row.id)) { InboxRowView(row: row, state: state) }
                        .buttonStyle(.plain)
                    if row.id != rows.last?.id { Divider().opacity(0.3) }
                }
            }
            .card()
        }
    }

    /// Each blocked agent on its own orange card: what it asks, and Review (the chat with its approve sheet open).
    @ViewBuilder
    private func needsYouSection(_ rows: [InboxRow]) -> some View {
        if !rows.isEmpty {
            Text("Needs you").font(.footnote.weight(.semibold)).foregroundStyle(Color.needsYou).padding(.horizontal, 6)
                .accessibilityAddTraits(.isHeader)
            ForEach(rows) { row in
                NavigationLink(value: Route.chat(row.id)) {
                    NeedsYouCard(row: row) {
                        model.chatModel(for: row.id).requestReview()
                        model.push(.chat(row.id))
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// A fatal error stops retrying; the card offers the ways out.
    @ViewBuilder private var failureCard: some View {
        if case .failed(let error) = model.connectionState { ConnectionFailureCard(error: error) }
    }
}

/// A blocked agent: its name and age, what it asks for, and a full-width Review button.
struct NeedsYouCard: View {
    let row: InboxRow
    let review: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let large = typeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                LetterTile(name: row.spaceName, colorKey: row.spaceKey)
                Text(row.name).font(.subheadline.weight(.semibold)).lineLimit(large ? 3 : 1)
                Spacer(minLength: 8)
                if let ms = row.statusMs {
                    TimelineView(.everyMinute) { context in
                        Text(CompactAge.text(since: Date(timeIntervalSince1970: Double(ms) / 1000), now: context.date))
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            let ask = row.ask ?? row.detail
            if !ask.isEmpty {
                Text(ask).font(.subheadline).lineLimit(large ? 6 : 3)
            }
            Button(action: review) {
                Text("Review").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 32)
                    .foregroundStyle(Color(rgb: Palette.needsYouText))
            }
            .buttonStyle(.glassProminent)
            .tint(Color(rgb: Palette.needsYouFill))
            .accessibilityHint("Opens the approval")
        }
        .padding(14)
        .background(Color(rgb: Palette.needsYouFill).opacity(0.14), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(InboxRowView.spokenLabel(row, line: row.ask ?? row.detail, state: .needsYou))
    }
}

/// Tile · **name** over its detail (`AgentNaming`) · spinner · age · chevron. At accessibility sizes the
/// names wrap and the spinner and age move under them (the chevron goes), so the text keeps the width.
struct InboxRowView: View {
    let row: InboxRow
    /// Read out for Needs-you and Done rows; their section says it on screen.
    var state: StateSymbol? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let large = typeSize.isAccessibilitySize
        HStack(alignment: large ? .top : .center, spacing: 12) {
            LetterTile(name: row.spaceName, colorKey: row.spaceKey)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.name).font(.subheadline.weight(.semibold)).lineLimit(large ? 3 : 1)
                if !row.detail.isEmpty {
                    Text(row.detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(large ? 3 : 1)
                }
                if large { HStack(spacing: 8) { status } }
            }
            Spacer(minLength: large ? 0 : 8)
            if !large {
                status
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Self.spokenLabel(row, line: row.detail, state: row.isWorking ? .working : state))
    }

    /// "Fix login, herdie, 2, Needs you, 3 minutes ago": the place's dot as a pause, the age in words.
    static func spokenLabel(_ row: InboxRow, line: String, state: StateSymbol?) -> String {
        let age = row.statusMs.map { CompactAge.spoken(since: Date(timeIntervalSince1970: Double($0) / 1000), now: .now) }
        return [AgentNaming.spoken(row.name), AgentNaming.spoken(line), state?.spoken, age]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    @ViewBuilder private var status: some View {
        if row.isWorking { ProgressView().controlSize(.small).accessibilityLabel("Working") }
        if let ms = row.statusMs {
            TimelineView(.everyMinute) { context in
                Text(CompactAge.text(since: Date(timeIntervalSince1970: Double(ms) / 1000), now: context.date))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }
}
