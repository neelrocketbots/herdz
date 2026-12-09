import SwiftUI
import HerdzCore

/// The chat's name and "status · place" in a glass capsule, centred in the navigation bar.
struct ChatTitleCapsule: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
            if !subtitle.isEmpty {
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .padding(.horizontal, 16)
        .frame(minHeight: 44)
        .glassEffect(.regular, in: .capsule)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// How full the context window is: a ring with the percentage inside, orange from 80%. Tap: the Mac's status line.
struct ContextRing: View {
    let meter: ContextMeter
    let open: (() -> Void)?

    nonisolated static func isHigh(_ percent: Int) -> Bool { percent >= 80 }

    var body: some View {
        let percent = min(100, max(0, meter.percent))
        Button { open?() } label: {
            ZStack {
                Circle().stroke(.quaternary, lineWidth: 3)
                Circle().trim(from: 0, to: max(0.02, Double(percent) / 100))
                    .stroke(Self.isHigh(percent) ? Color.needsYou : Color.accentInk, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(percent)").font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .minimumScaleFactor(0.7)
            }
            .frame(width: 28, height: 28)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(open == nil)
        .accessibilityLabel("Context \(percent) percent used, \(ContextMeter.short(meter.usedTokens)) of \(ContextMeter.short(meter.windowTokens)) tokens")
        .accessibilityHint(open == nil ? "" : "Shows the bottom of the Mac's terminal")
    }
}

/// The More menu's first section: model, context, branch and pull request, read-only (the PR opens its page).
struct ChatInfoSection: View {
    let meter: ContextMeter?
    let repo: RepoStatus?
    @Environment(\.openURL) private var openURL

    var body: some View {
        if meter != nil || repo?.branch != nil || repo?.pullRequest != nil {
            Section {
                if let meter {
                    Label(meter.modelName, systemImage: "cpu")
                        .accessibilityLabel("Model \(meter.modelName)")
                    Label("Context \(meter.percent)% · \(ContextMeter.short(meter.usedTokens)) of \(ContextMeter.short(meter.windowTokens))",
                          systemImage: StatusSymbols.gaugeSymbol(meter.percent))
                        .accessibilityLabel("Context \(meter.percent) percent used, \(ContextMeter.short(meter.usedTokens)) of \(ContextMeter.short(meter.windowTokens)) tokens")
                }
                if let branch = repo?.branch {
                    Label(branch, systemImage: "arrow.triangle.branch")
                        .accessibilityLabel("Branch \(branch)")
                }
                if let pr = repo?.pullRequest {
                    let title = "PR #\(pr.number) · \(pr.state.lowercased())"
                    if let url = URL(string: pr.url), url.scheme?.hasPrefix("http") == true {
                        Button { openURL(url) } label: { Label(title, systemImage: StatusSymbols.prSymbol(pr.state)) }
                            .accessibilityLabel("Pull request \(pr.number), \(pr.state.lowercased())")
                            .accessibilityHint("Opens it in the browser")
                    } else {
                        Label(title, systemImage: StatusSymbols.prSymbol(pr.state))
                            .accessibilityLabel("Pull request \(pr.number), \(pr.state.lowercased())")
                    }
                }
            }
        }
    }
}

/// Stop, from the More menu: taps in the 600 ms after Claude started working are ignored, so a tap meant for
/// something else as the item appears can't stop it.
enum StopGuard {
    static let delay: TimeInterval = 0.6
    static func allows(now: Date, workingSince: Date?) -> Bool {
        guard let workingSince else { return true }
        return now.timeIntervalSince(workingSince) >= delay
    }
}
