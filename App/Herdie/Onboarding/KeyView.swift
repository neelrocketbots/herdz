import SwiftUI
import HerdieCore
import HerdieSSH

struct KeyView: View {
    let draft: MacDraft
    let next: () -> Void
    @Environment(AppModel.self) private var model
    @State private var password = ""
    @State private var publicKey = ""
    @State private var working = false
    @State private var error: String?
    @State private var errorDetails: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Password") {
                    SecureField("Mac login password", text: $password)
                        .textContentType(.password)
                        .multilineTextAlignment(.trailing)
                }
                Button {
                    Task { await install() }
                } label: {
                    if working { ProgressView() } else { Text("Add key with password") }
                }
                .disabled(password.isEmpty || working || publicKey.isEmpty)
            } header: {
                Text("Let Herdie in")
            } footer: {
                Text("Herdie made a key on this phone. Your password is used once to add it to your Mac, and never saved.")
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
                Section {
                    Text(error).foregroundStyle(.red)
                    if let errorDetails {
                        DisclosureGroup("Details") {
                            Text(errorDetails).font(.caption.monospaced()).textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackground())
        .navigationTitle("Let Herdie in")
        .task {
            do { publicKey = try model.ensureKey().openSSHPublicKey } catch { self.error = "Couldn't create a key on this iPhone." }
        }
    }

    private func install() async {
        working = true
        error = nil
        errorDetails = nil
        defer { working = false; password = "" }
        do {
            let mac = model.macConfig(for: draft.target)
            let model = model
            try await KeyInstaller.install(
                publicKey: publicKey, target: draft.target, password: password, pinnedHostKey: mac.pinnedHostKey,
                onHostKey: { seen in Task { @MainActor in model.pinHostKeyIfNeeded(macID: mac.id, seen: seen) } }
            )
            next()
        } catch let failed as KeyInstallError {
            error = failed.message
            errorDetails = failed.details
        } catch {
            self.error = SSHErrorMapping.map(error) == .authRefused
                ? "Password not accepted. Use the command below instead."
                : SSHErrorMapping.map(error).message
        }
    }
}
