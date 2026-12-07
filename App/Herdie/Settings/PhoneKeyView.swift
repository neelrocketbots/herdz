import SwiftUI
import UIKit
import HerdieSSH

/// The key this iPhone signs in with: what goes in a Mac's ~/.ssh/authorized_keys.
struct PhoneKeyView: View {
    @Environment(AppModel.self) private var model
    @State private var key: String?
    @State private var failed = false
    @State private var copies = 0

    var body: some View {
        List {
            if let key {
                Section {
                    Text(key).font(.caption.monospaced()).textSelection(.enabled)
                    LabeledContent("SHA256", value: String(HostKeyFingerprint.sha256(openSSH: key).dropFirst("SHA256:".count)))
                        .font(.caption.monospaced())
                } footer: {
                    Text("Add it to ~/.ssh/authorized_keys on a Mac.")
                }
                Section {
                    Button { UIPasteboard.general.string = key; copies += 1 } label: { Label("Copy", systemImage: "doc.on.doc") }
                        .haptic(.success, trigger: copies)
                    ShareLink(item: key) { Label("Share", systemImage: "square.and.arrow.up") }
                }
            } else if failed {
                Label("No key on this iPhone.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackground())
        .navigationTitle("This iPhone")
        .task {
            do { key = try model.ensureKey().openSSHPublicKey } catch { failed = true }
        }
    }
}
