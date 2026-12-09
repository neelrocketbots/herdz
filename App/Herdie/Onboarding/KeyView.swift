import SwiftUI
import HerdieCore
import HerdieSSH

struct KeyView: View {
    let draft: MacDraft
    let next: () -> Void
    /// Settings › Add Mac: the key goes to this Mac without making it current.
    var adding = false
    @Environment(AppModel.self) private var model
    @State private var password = ""
    @State private var publicKey = ""
    @State private var working = false
    @State private var error: String?
    @State private var errorDetails: String?
    @State private var copies = 0
    @State private var copied = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Form {
            Section {
                Text(KeyInstaller.command(for: publicKey))
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(6)
                // Borderless: in a form row, plain buttons all fire on any tap in the row (Copy opened AirDrop too).
                // At accessibility sizes each gets its own row, so the words don't break.
                if typeSize.isAccessibilitySize {
                    copyButton
                    shareButton
                } else {
                    HStack {
                        copyButton
                        Spacer()
                        shareButton
                    }
                    .buttonStyle(.borderless)
                }
                Button("I ran it", action: next).bold()
            } header: {
                Text("Run this in Terminal on your Mac")
            } footer: {
                Text("It adds the key Herdie made on this phone to ~/.ssh/authorized_keys, usable only over Tailscale. Running it twice adds nothing.")
            }

            Section {
                DisclosureGroup("Use my Mac password instead") {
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
                }
            } footer: {
                Text("Only works if your Mac allows password logins over SSH. The password is used once and never saved.")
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

    private var copyButton: some View {
        Button {
            UIPasteboard.general.string = KeyInstaller.command(for: publicKey)
            copies += 1
            copied = true
        } label: {
            Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .haptic(.success, trigger: copies)
        .task(id: copies) { if (try? await Task.sleep(for: .seconds(2))) != nil { copied = false } }
        .disabled(publicKey.isEmpty)
    }

    private var shareButton: some View {
        ShareLink(item: KeyInstaller.command(for: publicKey)) {
            Label("AirDrop", systemImage: "square.and.arrow.up").frame(minHeight: 44).contentShape(Rectangle())
        }
        .disabled(publicKey.isEmpty)
    }

    private func install() async {
        working = true
        error = nil
        errorDetails = nil
        defer { working = false; password = "" }
        do {
            let mac = adding ? model.draftMac(for: draft.target).mac : model.macConfig(for: draft.target)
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
                ? "Password not accepted. Use the command above instead."
                : SSHErrorMapping.map(error).message
        }
    }
}
