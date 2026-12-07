import SwiftUI
import HerdieCore

struct AgentsView: View {
    @Environment(AppModel.self) private var model
    @State private var openChat: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    failureCard
                    let g = model.store.groups
                    section("Needs you", .orange, g.needsYou, avatar: AnyShapeStyle(.orange))
                    section("Working", .blue, g.working, avatar: AnyShapeStyle(LinearGradient(colors: [.blue, .indigo], startPoint: .top, endPoint: .bottom)))
                    section("Done", .green, g.done, avatar: AnyShapeStyle(.green))
                    section("Idle", .secondary, g.idle, avatar: AnyShapeStyle(.gray))
                    if model.store.agents.isEmpty, model.connection?.state == .connected {
                        Text("No Claude agents running in Herdr.")
                            .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.top, 40)
                    }
                }
                .padding(.horizontal, 16)
            }
            .background(AppBackground())
            .safeAreaInset(edge: .top) { reconnectingBar }
            .navigationTitle("Agents")
            .navigationDestination(item: $openChat) { id in ChatView(model: model.chatModel(for: id)) }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Circle().fill(model.connection?.state == .connected ? .green : .orange).frame(width: 7, height: 7)
            Text([model.configs.current?.name, stateText].compactMap { $0 }.joined(separator: " · "))
                .font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
    }

    private var stateText: String {
        switch model.connection?.state {
        case .connected: "connected"
        case .connecting, .none: "connecting…"
        case .reconnecting: "reconnecting…"
        case .idle: "offline"
        case .failed: "not connected"   // the error and "Try again" are in the card below
        }
    }

    @ViewBuilder private var reconnectingBar: some View {
        if case .reconnecting(_, let lastError) = model.connection?.state {
            VStack(spacing: 1) {
                Text("Reconnecting…")
                // The mapped copy ("Can't reach Mac. Is Tailscale on?", "Remote Login is off.", …), verbatim.
                if let lastError { Text(lastError.message).foregroundStyle(.secondary) }
            }
            .font(.caption).padding(.vertical, 4).frame(maxWidth: .infinity).background(.orange.opacity(0.25), ignoresSafeAreaEdges: [])
        }
    }

    /// A fatal error stops retrying; this is how the user retries.
    @ViewBuilder private var failureCard: some View {
        if case .failed(let error) = model.connection?.state {
            VStack(alignment: .leading, spacing: 10) {
                Text(error.message).font(.subheadline.weight(.semibold)).foregroundStyle(.red)
                if case .hostKeyChanged(let expected, let received) = error {
                    HostKeyChangedView(expected: expected, received: received)
                }
                Button("Try again") { Task { await model.restartConnection() } }
                    .buttonStyle(.glass)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ color: Color, _ items: [Terminal], avatar: AnyShapeStyle) -> some View {
        if !items.isEmpty {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(color).padding(.horizontal, 6)
            VStack(spacing: 0) {
                ForEach(items) { t in
                    Button { model.markSeen(t.address); openChat = t.address } label: {
                        AgentRow(terminal: t, avatar: avatar).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if t.id != items.last?.id { Divider().opacity(0.3) }
                }
            }
            .card()
        }
    }
}

struct AgentRow: View {
    let terminal: Terminal
    /// The section's colour (orange Needs you, blue Working, green Done, grey Idle).
    let avatar: AnyShapeStyle

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(avatar)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(terminal.displayName).font(.subheadline.weight(.semibold))
                    Spacer()
                    if let ms = terminal.statusMs {
                        TimelineView(.everyMinute) { context in
                            Text(CompactAge.text(since: Date(timeIntervalSince1970: Double(ms) / 1000), now: context.date))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Text(terminal.status?.msg ?? terminal.title)
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(minHeight: 44)
    }
}

/// "now", "1m", "20m", "2h", "3d": how long since an agent's status changed, without ticking seconds.
enum CompactAge {
    static func text(since date: Date, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(seconds / 60)m"
        case ..<86400: return "\(seconds / 3600)h"
        default: return "\(seconds / 86400)d"
        }
    }
}
