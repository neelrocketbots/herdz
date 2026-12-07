import SwiftUI

/// The hard stop for a changed host key: both SHA256 fingerprints. Used on the Checking and Agents screens.
struct HostKeyChangedView: View {
    let expected: String
    let received: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Expected").font(.caption).foregroundStyle(.secondary)
            Text(expected).font(.caption.monospaced()).textSelection(.enabled)
            Text("Got").font(.caption).foregroundStyle(.secondary).padding(.top, 2)
            Text(received).font(.caption.monospaced()).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
