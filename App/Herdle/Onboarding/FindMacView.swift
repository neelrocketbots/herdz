import SwiftUI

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
                Text("Your Mac's Tailscale name or IP, and the account you log in with.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackground())
        .navigationTitle("Find your Mac")
        .toolbar {
            Button("Continue", action: next).disabled(!draft.isValid)
        }
    }
}
