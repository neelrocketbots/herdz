import SwiftUI
import HerdleCore

struct AgentsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header
                    failureCard
                    let g = model.store.groups
                    section("Needs you", .orange, g.needsYou, highlight: true)
                    section("Working", .blue, g.working)
                    section("Done", .green, g.done)
                    section("Idle", .secondary, g.idle)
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
            .font(.caption).padding(.vertical, 4).frame(maxWidth: .infinity).background(.orange.opacity(0.25))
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
    private func section(_ title: String, _ color: Color, _ items: [Terminal], highlight: Bool = false) -> some View {
        if !items.isEmpty {
            Text(title).font(.footnote.weight(.semibold)).foregroundStyle(color).padding(.horizontal, 6)
            VStack(spacing: 0) {
                ForEach(items) { t in
                    AgentRow(terminal: t, highlight: highlight)
                        .contentShape(Rectangle())
                        .onTapGesture { model.markSeen(t.address) }
                    if t.id != items.last?.id { Divider().opacity(0.3) }
                }
            }
            .card()
        }
    }
}

struct AgentRow: View {
    let terminal: Terminal
    var highlight = false

    var body: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(highlight ? AnyShapeStyle(.orange) : AnyShapeStyle(LinearGradient(colors: [.blue, .indigo], startPoint: .top, endPoint: .bottom)))
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(terminal.displayName).font(.subheadline.weight(.semibold))
                    Spacer()
                    if let ms = terminal.statusMs {
                        Text(Date(timeIntervalSince1970: Double(ms) / 1000), style: .relative)
                            .font(.caption).foregroundStyle(.secondary)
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
