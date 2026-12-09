import SwiftUI
import HerdzCore
import HerdzSSH

/// A fatal connection error and its ways out. Trusting a key and forgetting a Mac always confirm first,
/// naming the Mac and saying what happens.
struct ConnectionFailureCard: View {
    let error: ConnectionError
    @Environment(AppModel.self) private var model
    @State private var trustFingerprint: String?
    @State private var confirmForget = false
    @State private var settingUpKey = false
    @State private var keyMoved = false

    /// Try again leads when the key change is the likely cause; elsewhere the other action does.
    private var prominentRetry: Bool { if case .hostKeyChanged = error { true } else { false } }

    private var macName: String { model.configs.current?.name ?? "this Mac" }
    private var target: SSHTarget? { model.configs.current?.target }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(target.map { error.message(port: $0.port) } ?? error.message).font(.subheadline.weight(.semibold)).foregroundStyle(.red)
            // Which address failed: a typo in the user or port shows here.
            if let target {
                Text(SettingsInfo.address(target)).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if case .hostKeyChanged(let expected, let received) = error {
                HostKeyChangedView(expected: expected, received: received)
                if let seen = model.newHostKey(matching: received) {
                    Text("Reinstalled macOS? Check on your Mac:").font(.caption).foregroundStyle(.secondary)
                    Text(HostKeyFingerprint.verifyCommand(openSSH: seen)).font(.caption.monospaced()).textSelection(.enabled)
                }
            }
            if error == .authRefused {
                Text("This iPhone's key may be gone from ~/.ssh/authorized_keys on the Mac, or the account changed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if keyMoved {
                Text("The Mac shows a different key now. Try again.").font(.caption).foregroundStyle(.orange)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { ForEach(error.recoveries, id: \.self) { button(for: $0) } }
                VStack(alignment: .leading, spacing: 10) { ForEach(error.recoveries, id: \.self) { button(for: $0) } }
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
        .confirmationDialog("Trust \(macName)'s new key?",
                            isPresented: Binding(get: { trustFingerprint != nil }, set: { if !$0 { trustFingerprint = nil } }),
                            titleVisibility: .visible, presenting: trustFingerprint) { fingerprint in
            Button("Trust new key", role: .destructive) { Task { keyMoved = await !model.trustNewHostKey(fingerprint: fingerprint) } }
            Button("Cancel", role: .cancel) {}
        } message: { fingerprint in
            Text("\(macName) will be trusted only with key \(fingerprint), and the old key stops working. Do this only if you reset the Mac's SSH keys or reinstalled macOS: an impostor would also show a new key.")
        }
        .confirmationDialog("Forget \(macName)?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget this Mac", role: .destructive) { Task { await model.forgetCurrentMac() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Removes \(macName), the Mac's host key and saved chats, then restarts setup. This iPhone's key stays in the Mac's ~/.ssh/authorized_keys.")
        }
        .sheet(isPresented: $settingUpKey) { KeySetupSheet() }
    }

    @ViewBuilder
    private func button(for recovery: ConnectionRecovery) -> some View {
        switch recovery {
        case .tryAgain:
            if prominentRetry {
                Button { keyMoved = false; Task { await model.restartConnection() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.glassProminent).tint(Color.accentFill).accessibilityLabel("Try again")
            } else {
                Button { keyMoved = false; Task { await model.restartConnection() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.glass).accessibilityLabel("Try again")
            }
        case .trustNewKey:
            if case .hostKeyChanged(_, let received) = error, model.newHostKey(matching: received) != nil {
                Button { trustFingerprint = received } label: { Label("Trust new key…", systemImage: "checkmark.shield") }
                    .buttonStyle(.glass)
            }
        case .setUpKeyAgain:
            Button { settingUpKey = true } label: { Image(systemName: "key") }
                .buttonStyle(.glassProminent).tint(Color.accentFill).accessibilityLabel("Set up key again")
        case .forgetMac:
            Button(role: .destructive) { confirmForget = true } label: { Label("Forget this Mac…", systemImage: "trash") }
                .buttonStyle(.glass)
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
        let draft = MacDraft(host: target?.host ?? "", username: target?.username ?? "", port: String(target?.port ?? 22))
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
