import SwiftUI

struct WelcomeView: View {
    let next: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            Image("Logo").resizable().clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .accessibilityHidden(true)
                .frame(width: 64, height: 64)
            Text("Herdie").font(.system(size: 34, weight: .bold))
            Text("Your Herdr agents as chats. Follow them, approve them and reply from your phone.")
                .font(.body).foregroundStyle(.secondary)
            Spacer()
            VStack(alignment: .leading, spacing: 6) {
                Text("You'll need:")
                Text("• Herdr running on your Mac")
                Text("• Remote Login on (System Settings → General → Sharing)")
                Text("• Your phone and Mac on the same Tailscale network")
            }
            .font(.footnote).foregroundStyle(.secondary)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
            Button("Connect a Mac", action: next)
                .buttonStyle(.glassProminent).controlSize(.large).frame(maxWidth: .infinity)
        }
        .padding(20)
        .background(AppBackground())
    }
}
