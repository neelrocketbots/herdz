import SwiftUI
import HerdleCore
import HerdleSSH

struct KeyView: View {
    let draft: MacDraft
    let next: () -> Void
    @Environment(AppModel.self) private var model
    @State private var password = ""
    @State private var publicKey = ""
    @State private var working = false
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                SecureField("Mac password", text: $password)
                Button {
                    Task { await install() }
                } label: {
                    if working { ProgressView() } else { Text("Add key with password") }
                }
                .disabled(password.isEmpty || working || publicKey.isEmpty)
            } header: {
                Text("Let Herdle in")
            } footer: {
                Text("Herdle made a key on this phone. Your password is used once to add it to your Mac, and never saved.")
            }

            Section("Or run this on your Mac") {
                Text(KeyInstaller.command(for: publicKey))
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                HStack {
                    Button("Copy") { UIPasteboard.general.string = KeyInstaller.command(for: publicKey) }
                    Spacer()
                    ShareLink(item: KeyInstaller.command(for: publicKey)) { Text("AirDrop") }
                }
                Button("I ran it", action: next)
            }

            if let error {
                Section { Text(error).foregroundStyle(.red) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackground())
        .navigationTitle("Let Herdle in")
        .task {
            do { publicKey = try model.ensureKey().openSSHPublicKey } catch { self.error = "\(error)" }
        }
    }

    private func install() async {
        working = true
        defer { working = false; password = "" }
        do {
            let mac = MacConfig(id: UUID(), name: draft.target.host, target: draft.target, pinnedHostKey: nil)
            let configs = model.configs
            try await KeyInstaller.install(
                publicKey: publicKey, target: draft.target, password: password, pinnedHostKey: nil,
                onHostKey: { seen in Task { @MainActor in
                    var pinned = mac
                    pinned.pinnedHostKey = seen
                    configs.update(pinned)
                } }
            )
            next()
        } catch {
            self.error = SSHErrorMapping.map(error) == .authRefused
                ? "Password not accepted. Use the command below instead."
                : SSHErrorMapping.map(error).message
        }
    }
}
