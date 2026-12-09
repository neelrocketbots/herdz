import SwiftUI
import HerdzCore
import HerdzSSH

struct CheckingView: View {
    let draft: MacDraft
    /// Set when re-checking an onboarded Mac (Set up key again): called instead of finishing onboarding.
    var onDone: (() -> Void)? = nil
    /// Settings › Add Mac: check this Mac without making it current.
    var adding = false
    /// Settings › Add Mac: the checks passed for this Mac (its id), before Done is tapped.
    var onPassed: ((UUID) -> Void)? = nil
    /// Back to the address form, after a failure (onboarding, Add Mac, Edit).
    var onEdit: (() -> Void)? = nil
    @Environment(AppModel.self) private var model
    @State private var report: ProbeReport?
    @State private var failure: ConnectionError?
    @State private var running = false
    /// The check ran (or runs) for this target: before that nothing is ticked.
    @State private var started = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        List {
            row(.ssh, "SSH to \(SettingsInfo.address(draft.target))")
            row(.herdr, "Herdr found", detail: report.map { "hc \($0.hcVersion)" })
            row(.connected, "Connected to Herdr", detail: report.map { "\($0.terminalCount) terminals" })
            row(.sessions, "Claude Code sessions", detail: report.map { "\($0.sessionsFound) of \($0.agentCount) agents" })
            // This target's key, never the last Mac's (`current` only becomes this one once the check runs).
            if let pinned = model.pinnedHostKey(for: draft.target) {
                Section {
                    HostKeyFingerprintView(openSSH: pinned)
                } header: {
                    Text("This Mac's key")
                } footer: {
                    Label("Saved the first time Herdz saw this Mac. A different key is refused.", systemImage: "lock.shield")
                }
            }
            if let failure {
                Section {
                    Text(failure.message(port: draft.target.port)).foregroundStyle(.red)
                    if case .hostKeyChanged(let expected, let received) = failure {
                        HostKeyChangedView(expected: expected, received: received)
                    }
                    Button { Task { await run() } } label: { Label("Try again", systemImage: "arrow.clockwise") }
                    if let onEdit {
                        Button(action: onEdit) { Label("Edit address", systemImage: "pencil") }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackground())
        .navigationTitle("Checking")
        .safeAreaInset(edge: .bottom) {
            if report != nil {
                Button { if let onDone { onDone() } else { model.finishOnboarding() } } label: {
                    Text(onDone == nil ? "Open Herdz" : "Done").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent).tint(Color.accentFill).controlSize(.large)
                .padding(.horizontal, 20).padding(.vertical, 8)
                .background(Color.appBackground, ignoresSafeAreaEdges: .bottom)
            }
        }
        .onChange(of: failure) { _, new in
            if let new { AccessibilityNotification.Announcement(new.message(port: draft.target.port)).post() }
        }
        .task { await run() }
    }

    /// SSH reached the host key: only once this target's check has started.
    private var hostPinned: Bool { started && model.pinnedHostKey(for: draft.target) != nil }

    private func row(_ step: CheckStep, _ title: String, detail: String? = nil) -> some View {
        let state = OnboardingCheck.state(of: step, finished: report != nil, running: running, failure: failure, hostPinned: hostPinned)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout())
        return layout {
            switch state {
            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.done)
            case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
            case .checking: ProgressView()
            case .pending: Image(systemName: "circle").foregroundStyle(.secondary)
            }
            Text(title).fixedSize(horizontal: false, vertical: true)
            if !typeSize.isAccessibilitySize { Spacer() }
            if let detail { Text(detail).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(state.spoken)
    }

    private func run() async {
        running = true
        started = true
        failure = nil
        defer { running = false }
        let mac = adding ? model.draftMac(for: draft.target).mac : model.macConfig(for: draft.target)
        var opener: (any HCChannelOpener)?
        do {
            let o = try await model.opener(for: mac)()
            opener = o
            report = try await ConnectionProbe.run(opener: o)
            model.markVerified(mac.id)
            onPassed?(mac.id)
        } catch {
            failure = SSHErrorMapping.map(error)
        }
        await opener?.shutdown()
    }
}
