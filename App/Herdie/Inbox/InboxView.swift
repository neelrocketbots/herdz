import SwiftUI
import HerdieCore

/// Agents by what needs you: Needs you, Working, Done (unseen), Idle (three, then "Show N more").
struct InboxView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var showAllIdle = false

    var body: some View {
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let sections = Inbox.sections(terminals: model.store.terminals, layout: model.store.layout, query: query)
        let idle = Inbox.idleRows(sections.idle, expanded: showAllIdle, searching: searching)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if case .connecting = model.connectionState {
                    ProgressView().accessibilityLabel("Connecting").frame(maxWidth: .infinity)
                }
                failureCard
                section("Needs you", .orange, sections.needsYou)
                section("Working", .blue, sections.working)
                section("Done", .green, sections.done)
                section("Idle", .secondary, idle.shown)
                if idle.hidden > 0 {
                    Button("Show \(idle.hidden) more") { withAnimation { showAllIdle = true } }
                        .font(.footnote.weight(.semibold)).padding(.horizontal, 6)
                }
                if sections.isEmpty {
                    if model.connectionState == .connected {
                        Text(searching ? "No terminal matches “\(query)”." : "No Claude agents running in Herdr.")
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 40)
                    } else if case .failed = model.connectionState {
                    } else if model.connectionState != .connecting {
                        SpacesEmptyView(state: SpacesEmpty.kind(for: model.connectionState))
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .background(AppBackground())
        // No band behind the title: the reconnecting banner otherwise turns the bar's edge hard.
        .scrollEdgeEffectStyle(.soft, for: .top)
        .safeAreaInset(edge: .top) {
            ConnectionBanner(notice: ConnectionNotice.make(for: model.connectionState, includeConnecting: false, includeFailure: false)) {
                Task { await model.restartConnection() }
            }
        }
        // `.always` laid the title out inline (it flipped to large once scrolled): the drawer shows on a pull instead.
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Jump to a terminal…")
        .navigationTitle("Inbox")
        // Large on the tab root, always: `.automatic` flipped it to inline depending on the scroll state.
        .navigationBarTitleDisplayMode(.large)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SettingsButton() } }
    }

    @ViewBuilder
    private func section(_ title: String, _ color: Color, _ rows: [InboxRow]) -> some View {
        if !rows.isEmpty {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(color).padding(.horizontal, 6)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    NavigationLink(value: Route.chat(row.id)) { InboxRowView(row: row) }
                        .buttonStyle(.plain)
                    if row.id != rows.last?.id { Divider().opacity(0.3) }
                }
            }
            .card()
        }
    }

    /// A fatal error stops retrying; the card offers the ways out.
    @ViewBuilder private var failureCard: some View {
        if case .failed(let error) = model.connectionState { ConnectionFailureCard(error: error) }
    }
}

/// Tile · **space / N** over the session title · spinner · age · chevron.
struct InboxRowView: View {
    let row: InboxRow

    var body: some View {
        HStack(spacing: 12) {
            LetterTile(name: row.spaceName, colorKey: row.spaceKey)
            VStack(alignment: .leading, spacing: 2) {
                Text(heading).font(.subheadline.weight(.semibold)).lineLimit(1)
                if !row.title.isEmpty {
                    Text(row.title).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if row.isWorking { ProgressView().controlSize(.small).accessibilityLabel("Working") }
            if let ms = row.statusMs {
                TimelineView(.everyMinute) { context in
                    Text(CompactAge.text(since: Date(timeIntervalSince1970: Double(ms) / 1000), now: context.date))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// "acme-web / 2": the number only when the space has more than one agent.
    private var heading: String { row.ordinal.map { "\(row.spaceName) / \($0)" } ?? row.spaceName }
}
