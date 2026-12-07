import SwiftUI
import HerdieCore
import HerdieSSH

struct CheckingView: View {
    let draft: MacDraft
    /// Set when re-checking an onboarded Mac (Set up key again): called instead of finishing onboarding.
    var onDone: (() -> Void)? = nil
    @Environment(AppModel.self) private var model
    @State private var report: ProbeReport?
    @State private var failure: ConnectionError?
    @State private var running = false

    var body: some View {
        List {
            row("SSH to \(draft.target.host)", done: report != nil || (hostPinned && failure == nil))
            row("Herdr found", done: report != nil, detail: report.map { "hc \($0.hcVersion)" })
            row("Connected to Herdr", done: report != nil, detail: report.map { "\($0.terminalCount) terminals" })
            row("Claude Code sessions", done: report != nil, detail: report.map { "\($0.sessionsFound) of \($0.agentCount) agents" })
            if let pinned = model.configs.current?.pinnedHostKey {
                Section("This Mac's key") { HostKeyFingerprintView(openSSH: pinned) }
            }
            if let failure {
                Section {
                    Text(failure.message).foregroundStyle(.red)
                    if case .hostKeyChanged(let expected, let received) = failure {
                        HostKeyChangedView(expected: expected, received: received)
                    }
                    Button("Try again") { Task { await run() } }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackground())
        .navigationTitle("Checking")
        .toolbar {
            if report != nil {
                Button(onDone == nil ? "Open Herdie" : "Done") {
                    if let onDone { onDone() } else { model.finishOnboarding() }
                }
            }
        }
        .task { await run() }
    }

    private var hostPinned: Bool { model.configs.current?.pinnedHostKey != nil }

    private func row(_ title: String, done: Bool, detail: String? = nil) -> some View {
        HStack {
            Image(systemName: done ? "checkmark.circle.fill" : (running ? "circle.dotted" : "circle"))
                .foregroundStyle(done ? .green : .secondary)
            Text(title)
            Spacer()
            if let detail { Text(detail).foregroundStyle(.secondary) }
        }
    }

    private func run() async {
        running = true
        failure = nil
        defer { running = false }
        let mac = model.macConfig(for: draft.target)
        var opener: (any HCChannelOpener)?
        do {
            let o = try await model.opener(for: mac)()
            opener = o
            report = try await ConnectionProbe.run(opener: o)
        } catch {
            failure = SSHErrorMapping.map(error)
        }
        await opener?.shutdown()
    }
}
