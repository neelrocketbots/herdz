import SwiftUI
import HerdieCore

/// The link to the Mac, above a screen's content: an icon and "Reconnecting…" with the reason and a retry
/// button, and on pushed screens also "Connecting…" and "Not connected". Nothing while connected.
struct ConnectionBanner: View {
    let notice: ConnectionNotice?
    var retry: () -> Void = {}

    var body: some View {
        if let notice {
            HStack(spacing: 10) {
                Image(systemName: "wifi.exclamationmark").font(.caption.weight(.semibold)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(notice.title).font(.caption.weight(.semibold))
                    // The mapped copy ("Can't reach Mac. Is Tailscale on?", …), verbatim.
                    if let detail = notice.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(notice.offersRetry ? ActionError.offline.message : [notice.title, notice.detail].compactMap { $0 }.joined(separator: ". "))
                Spacer(minLength: 8)
                if notice.offersRetry {
                    Button(action: retry) {
                        Image(systemName: "arrow.clockwise").font(.caption.weight(.semibold)).frame(minWidth: 44, minHeight: 44).contentShape(.rect).padding(.vertical, -8)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Retry now")
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.25), ignoresSafeAreaEdges: [])
        }
    }
}
