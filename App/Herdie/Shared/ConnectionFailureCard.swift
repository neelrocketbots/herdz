import SwiftUI
import HerdieCore
import HerdieSSH

/// A fatal connection error and its ways out. Trusting a key and forgetting a Mac always confirm first,
/// naming the Mac and saying what happens.
struct ConnectionFailureCard: View {
    let error: ConnectionError
    @Environment(AppModel.self) private var model
    @State private var trustFingerprint: String?
    @State private var confirmForget = false
    @State private var settingUpKey = false

    private var macName: String { model.configs.current?.name ?? "this Mac" }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(error.message).font(.subheadline.weight(.semibold)).foregroundStyle(.red)
            if case .hostKeyChanged(let expected, let received) = error {
                HostKeyChangedView(expected: expected, received: received)
                if let seen = model.newHostKey(matching: received) {
                    Text("Reinstalled macOS? Check on your Mac:").font(.caption).foregroundStyle(.secondary)
                    Text(HostKeyFingerprint.verifyCommand(openSSH: seen)).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
            HStack(spacing: 10) {
                ForEach(error.recoveries, id: \.self) { button(for: $0) }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
        .confirmationDialog("Trust \(macName)'s new key?",
                            isPresented: Binding(get: { trustFingerprint != nil }, set: { if !$0 { trustFingerprint = nil } }),
                            titleVisibility: .visible, presenting: trustFingerprint) { fingerprint in
            Button("Trust new key", role: .destructive) { Task { await model.trustNewHostKey(fingerprint: fingerprint) } }
            Button("Cancel", role: .cancel) {}
        } message: { fingerprint in
            Text("Connect to \(macName) only with key \(fingerprint). An impostor would also show a new key.")
        }
        .confirmationDialog("Forget \(macName)?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget this Mac", role: .destructive) { Task { await model.forgetCurrentMac() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes \(macName), its key and saved chats, then restarts setup. This iPhone's key stays in the Mac's ~/.ssh/authorized_keys.")
        }
        .sheet(isPresented: $settingUpKey) { KeySetupSheet() }
    }

    @ViewBuilder
    private func button(for recovery: ConnectionRecovery) -> some View {
        switch recovery {
        case .tryAgain:
            Button { Task { await model.restartConnection() } } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.glass).accessibilityLabel("Try again")
        case .trustNewKey:
            if case .hostKeyChanged(_, let received) = error, model.newHostKey(matching: received) != nil {
                Button { trustFingerprint = received } label: { Image(systemName: "checkmark.shield") }
                    .buttonStyle(.glassProminent).accessibilityLabel("Trust new key")
            }
        case .setUpKeyAgain:
            Button { settingUpKey = true } label: { Image(systemName: "key") }
                .buttonStyle(.glassProminent).accessibilityLabel("Set up key again")
        case .forgetMac:
            Button(role: .destructive) { confirmForget = true } label: { Image(systemName: "trash") }
                .buttonStyle(.glass).accessibilityLabel("Forget this Mac")
        }
    }
}

/// "Set up key again": the onboarding Key and Checking steps for the current Mac, then a fresh connection.
struct KeySetupSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var checking = false

    var body: some View {
        let target = model.configs.current?.target
        let draft = MacDraft(host: target?.host ?? "", username: target?.username ?? "")
        NavigationStack {
            KeyView(draft: draft) { checking = true }
                .navigationDestination(isPresented: $checking) {
                    CheckingView(draft: draft) {
                        dismiss()
                        Task { await model.restartConnection() }
                    }
                }
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
