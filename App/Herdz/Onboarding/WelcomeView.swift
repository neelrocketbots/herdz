import SwiftUI

struct WelcomeView: View {
    let next: () -> Void

    var body: some View {
        // Scrolls at large text sizes instead of truncating; the button stays pinned below.
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Image("Logo").resizable().clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityHidden(true)
                    .frame(width: 64, height: 64)
                    .padding(.top, 40)
                Text("Herdz").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text("Your Herdr agents as chats. Follow them, approve them and reply from your phone.")
                    .font(.body).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 10) {
                    Text("You'll need:").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    prerequisite("Herdr running on your Mac", systemImage: "terminal")
                    prerequisite("Remote Login on (System Settings → General → Sharing)", systemImage: "lock.open")
                    prerequisite("Your phone and Mac on the same Tailscale network", systemImage: "network")
                }
                .font(.subheadline).foregroundStyle(.secondary)
                .padding(14).frame(maxWidth: .infinity, alignment: .leading).card()
                .padding(.top, 12)
            }
            .padding(20)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            Button(action: next) { Text("Connect a Mac").frame(maxWidth: .infinity) }
                .buttonStyle(.glassProminent).tint(Color.accentFill).controlSize(.large)
                .padding(.horizontal, 20).padding(.vertical, 8)
                // Fully opaque: scrolled text never shows beside the pill's rounded ends at AX5.
                .background(Color.appBackground, ignoresSafeAreaEdges: .bottom)
        }
        .background(AppBackground())
    }

    private func prerequisite(_ text: String, systemImage: String) -> some View {
        Label { Text(text).fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: systemImage) }
    }
}
