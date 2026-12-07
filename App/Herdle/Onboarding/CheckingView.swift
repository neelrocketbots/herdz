import SwiftUI
import HerdleCore
import HerdleSSH

struct CheckingView: View {
    let draft: MacDraft
    @Environment(AppModel.self) private var model
    @State private var report: ProbeReport?
    @State private var failure: ConnectionError?
    @State private var running = false

    var body: some View {
        List {
            row("SSH to \(draft.target.host)", done: report != nil || hostPinned)
            row("Herdr found", done: report != nil, detail: report.map { "hc \($0.hcVersion)" })
            row("Connected to Herdr", done: report != nil, detail: report.map { "\($0.terminalCount) terminals" })
            row("Claude Code sessions", done: report != nil, detail: report.map { "\($0.sessionsFound) of \($0.agentCount) agents" })
            if let failure {
                Section {
                    Text(failure.message).foregroundStyle(.red)
                    if case .hostKeyChanged(let expected, let received) = failure {
                        Text("Expected \(expected)\nGot \(received)").font(.caption.monospaced())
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
                Button("Open Herdle") { model.finishOnboarding() }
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
        var mac = model.configs.current ?? MacConfig(id: UUID(), name: draft.target.host, target: draft.target, pinnedHostKey: nil)
        if mac.target != draft.target { mac = MacConfig(id: UUID(), name: draft.target.host, target: draft.target, pinnedHostKey: nil) }
        if model.configs.current?.id != mac.id { model.configs.add(mac) }
        do {
            let opener = try await model.opener(for: mac)()
            report = try await ConnectionProbe.run(opener: opener)
            await opener.shutdown()
        } catch {
            failure = SSHErrorMapping.map(error)
        }
    }
}
