import SwiftUI
import HerdleSSH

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

/// The pinned key's fingerprint on first trust, with how to check it on the Mac.
struct HostKeyFingerprintView: View {
    let openSSH: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(HostKeyFingerprint.sha256(openSSH: openSSH))
                .font(.caption.monospaced()).textSelection(.enabled)
            Text("To check it, run this on your Mac and compare:")
                .font(.caption).foregroundStyle(.secondary)
            Text(HostKeyFingerprint.verifyCommand(openSSH: openSSH))
                .font(.caption.monospaced()).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
