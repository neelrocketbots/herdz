import SwiftUI
import HerdieCore

/// The link to the Mac, above a screen's content: a glass capsule with "Reconnecting…" and a retry button,
/// and on pushed screens also "Connecting…" and "Not connected". Nothing while connected.
/// Not orange: that colour means an agent needs you. The reason shows on one line below the title and is
/// always read by VoiceOver; at accessibility sizes only the title shows, so the banner stays short.
struct ConnectionBanner: View {
    let notice: ConnectionNotice?
    var retry: () -> Void = {}
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let notice {
            HStack(spacing: 10) {
                Image(systemName: "wifi.slash").font(.subheadline).foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(notice.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    // The mapped copy ("Can't reach Mac. Is Tailscale on?", …), verbatim.
                    if let detail = notice.detail, !typeSize.isAccessibilitySize {
                        Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(notice.title)
                .accessibilityHint(notice.detail ?? "")
                Spacer(minLength: 4)
                if notice.offersRetry {
                    Button(action: retry) {
                        Image(systemName: "arrow.clockwise").font(.subheadline.weight(.semibold))
                            .frame(minWidth: 44, minHeight: 44).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Retry now")
                }
            }
            .padding(.leading, 16).padding(.trailing, notice.offersRetry ? 4 : 16)
            .frame(minHeight: 44)
            .glassEffect(.regular, in: .capsule)
            .padding(.horizontal, 12).padding(.vertical, 4)
            .frame(maxWidth: .infinity)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }
}
