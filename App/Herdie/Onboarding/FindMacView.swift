import SwiftUI
import HerdieSSH

struct FindMacView: View {
    @Binding var draft: MacDraft
    let next: () -> Void

    var body: some View {
        Form {
            Section {
                TextField("my-macbook-pro", text: $draft.host)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                TextField("Mac username", text: $draft.username)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: {
                Text("Address")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your Mac's Tailscale name or IP, and the account you log in with.")
                    if !draft.target.host.isEmpty, !TailscaleHost.isTailscale(draft.target.host) {
                        Label("This doesn't look like a Tailscale address. Herdie's key only works over Tailscale (a 100.x address or a .ts.net name).", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .background(AppBackground())
        .navigationTitle("Find your Mac")
        .onAppear { LocalNetworkPrompt.trigger() }
        .toolbar {
            Button("Continue", action: next).disabled(!draft.isValid)
        }
    }
}
