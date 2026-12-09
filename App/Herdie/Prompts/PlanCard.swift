import SwiftUI
import HerdieCore

/// ExitPlanMode: the plan as markdown, then Approve (ask before each edit), Revise with typed changes, the separate
/// and confirmed Approve + auto, and Reject. A button shows only when its row is on the Mac's screen.
struct PlanCard: View {
    let plan: PlanPrompt
    let enabled: Bool
    var target: ApprovalTarget? = nil
    let act: (PromptAction) -> Void
    @Environment(Preferences.self) private var prefs
    @State private var feedback = Preview.feedback
    @State private var confirmAuto = Preview.confirmAuto

    var body: some View {
        let changes = PromptText.singleLine(feedback)
        VStack(alignment: .leading, spacing: 14) {
            Label("Plan", systemImage: "list.bullet.clipboard")
                .font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if case .subagent(_, let description) = target?.source {
                SubagentAskLabel(description: description)
            }
            VStack(alignment: .leading, spacing: 8) {
                if plan.isTruncated {
                    Label("Cut short", systemImage: "scissors")
                        .font(.caption.weight(.semibold)).foregroundStyle(Color.needsYou)
                        .accessibilityLabel("Cut short. Read it all on your Mac.")
                }
                ChatMarkdown(text: plan.markdown, codeTheme: prefs.terminalTheme, copyCode: true, fileLinks: false).equatable()
                if let path = plan.path {
                    Text((path as NSString).lastPathComponent).font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
            if plan.reviseRow != nil {
                NoteField(text: $feedback, placeholder: "Changes", spoken: "What Claude should change")
            }
            VStack(spacing: 8) {
                if !changes.isEmpty {
                    PromptButton(title: "Revise", symbol: "pencil", role: .allow, spoken: "Send the changes") { act(.revisePlan(changes)) }
                        .disabled(!enabled)
                } else if plan.approveRow != nil {
                    PromptButton(title: "Approve", symbol: "checkmark", role: .allow, spoken: "Approve, and ask before each edit") { act(.approvePlan) }
                        .disabled(!enabled)
                }
                if plan.autoRow != nil, changes.isEmpty {
                    PromptButton(title: "Approve + auto", symbol: "bolt.fill", spoken: "Approve and turn on auto mode") { confirmAuto = true }
                        .disabled(!enabled)
                }
                PromptButton(title: "Reject", symbol: "xmark", spoken: "Reject the plan") { act(.cancel) }
                    .disabled(!enabled)
            }
        }
        // An alert, not a popover: it always has Cancel, and isn't tinted by the button under it.
        .alert("Turn on auto mode?", isPresented: $confirmAuto) {
            Button("Approve + auto", role: .destructive) { act(.approvePlanAuto) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Claude will edit files and run commands without asking, for the rest of this session.")
        }
    }

    /// `-herdiePreviewPromptState confirmAuto | revise`: starting states for screenshots (the simulator can't tap or type).
    private enum Preview {
        static var state: String? {
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-herdiePreviewPromptState"), i + 1 < args.count { return args[i + 1] }
            #endif
            return nil
        }
        static var confirmAuto: Bool { state == "confirmAuto" }
        static var feedback: String { state == "revise" ? "Also add a test for it" : "" }
    }
}
