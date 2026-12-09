import SwiftUI
import HerdieCore

/// Another agent became blocked or finished: one banner at a time, at the top of the app.
@MainActor @Observable
final class AgentBanners {
    struct Banner: Identifiable, Equatable {
        let id = UUID()
        let alert: AgentAlert
        let name: String
        let detail: String
    }

    private(set) var current: Banner?
    /// The chat on screen: its own changes never banner.
    var visibleChatID: String?
    @ObservationIgnored private var last: [String: AlertWatch]?

    /// A new connection or Mac: banners start over from `baseline`, or from the next snapshot when nil.
    /// `baseline`: what the store holds now. A reconnect whose snapshot equals it publishes nothing, so the
    /// next real change must compare against it rather than become the baseline.
    func reset(baseline: [String: AlertWatch]? = nil) { last = baseline; current = nil }

    /// `names(address)`: the agent's name and the line under it (`InboxRow.name`, `.detail`), or nil when the agent can't be named (no banner).
    func observe(_ snapshot: [String: AlertWatch], names: (String) -> (name: String, detail: String)?) {
        defer { last = snapshot }
        guard let old = last else { return }
        for alert in AgentAlerts.changes(from: old, to: snapshot, excluding: visibleChatID) {
            guard let n = names(alert.address) else { continue }
            // A showing blocked banner is not replaced by a finished one.
            if case .blocked? = current?.alert, case .finished = alert { return }
            current = Banner(alert: alert, name: n.name, detail: n.detail)
            return
        }
    }

    #if DEBUG
    func previewShow(_ alert: AgentAlert, name: String, detail: String) { current = Banner(alert: alert, name: name, detail: detail) }
    #endif

    func dismiss(_ id: UUID) { if current?.id == id { current = nil } }

    /// Follows the store for as long as the app runs.
    func run(store: HerdrStore) async {
        for await snapshot in store.watchAll({ AgentAlerts.snapshot($0.terminals) }) {
            observe(snapshot) { address in
                Inbox.sections(terminals: store.terminals, layout: store.layout).row(id: address).map { ($0.name, $0.detail) }
            }
        }
    }
}

/// The banner, over everything at the root. A tap opens its chat; a swipe up dismisses it.
/// It stays 4 s, or 10 s with VoiceOver, which announces it. Reduce Motion fades it instead of sliding it.
struct AgentBannerOverlay: View {
    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let banners = app.banners
        ZStack {
            if let banner = banners.current {
                Button {
                    banners.dismiss(banner.id)
                    app.open(.chat(banner.alert.address))
                } label: { content(banner) }
                .buttonStyle(.plain)
                .padding(.horizontal, 12)
                .gesture(DragGesture(minimumDistance: 12).onEnded { g in if g.translation.height < -12 { banners.dismiss(banner.id) } })
                .accessibilityLabel(AgentNaming.spoken("\(banner.name), \(Self.word(banner.alert)), \(banner.detail)"))
                .accessibilityHint("Opens the chat")
                .accessibilityAction(named: "Dismiss") { banners.dismiss(banner.id) }
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                .task(id: banner.id) {
                    AccessibilityNotification.Announcement(AgentNaming.spoken("\(banner.name), \(Self.word(banner.alert))")).post()
                    try? await Task.sleep(for: voiceOver ? .seconds(10) : .seconds(4))
                    if !Task.isCancelled { banners.dismiss(banner.id) }
                }
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.2) : .snappy, value: banners.current?.id)
        // On the always-present container so the first banner fires too.
        .haptic(banners.current.map { Self.feedback($0.alert) } ?? .success, trigger: banners.current?.id) { _, new in new != nil }
    }

    private func content(_ banner: AgentBanners.Banner) -> some View {
        HStack(spacing: 10) {
            Image(systemName: Self.symbol(banner.alert)).foregroundStyle(Self.tint(banner.alert)).font(.title3).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(banner.name).font(.subheadline.weight(.semibold)).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                if !banner.detail.isEmpty { Text(banner.detail).font(.footnote).foregroundStyle(.secondary).lineLimit(typeSize.isAccessibilitySize ? 2 : 1) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 44)
        .glassEffect(.regular.tint(Color(.systemBackground).opacity(0.75)).interactive(), in: .rect(cornerRadius: 20))
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }

    static func word(_ alert: AgentAlert) -> String { if case .blocked = alert { "Needs you" } else { "Done" } }
    static func symbol(_ alert: AgentAlert) -> String { if case .blocked = alert { StateSymbol.needsYou.symbol } else { StateSymbol.done.symbol } }
    static func tint(_ alert: AgentAlert) -> Color { if case .blocked = alert { .needsYou } else { .done } }
    static func feedback(_ alert: AgentAlert) -> SensoryFeedback { if case .blocked = alert { .warning } else { .success } }
}
