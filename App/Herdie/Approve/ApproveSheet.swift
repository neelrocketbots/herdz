import SwiftUI
import HerdieCore

struct ApproveContent: Equatable {
    var title: String
    var target: String?
    var diff: [DiffLine]
    var decisions: [ApprovalDecision]

    init(pending: ToolCall?) {
        if let pending {
            let s = ToolSummary(pending)
            title = s.title; target = s.target; diff = s.diff
            decisions = [.yes, .no]
        } else {
            title = "Couldn't read this prompt"; target = nil; diff = []
            decisions = [.no]
        }
    }

    static func label(_ d: ApprovalDecision) -> String {
        switch d { case .yes: "Yes"; case .no: "No" }
    }
}

struct ApproveSheet: View {
    @Bindable var model: ChatModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let content = ApproveContent(pending: model.transcript.pendingToolUse)
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(content.title).font(.title3.weight(.semibold))
                    if let target = content.target { Text(target).font(.callout.monospaced()).textSelection(.enabled) }
                    if !content.diff.isEmpty { DiffView(lines: content.diff).padding(10).card() }
                    if let error = model.approveError { Text(error).font(.footnote.weight(.semibold)).foregroundStyle(.orange) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .onAppear { model.clearApproveError() }
            .onChange(of: model.approveError) { _, error in
                if let error { AccessibilityNotification.Announcement(error).post() }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    ForEach(content.decisions, id: \.self) { d in
                        Button { Task { await answer(d) } } label: { Text(ApproveContent.label(d)).frame(maxWidth: .infinity).padding(.vertical, 6) }
                            .buttonStyle(.borderedProminent)
                            .tint(d == .no ? .red : .green)
                            .disabled(model.isAnswering)
                    }
                }
                .padding()
            }
            .navigationTitle("Approve")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func answer(_ d: ApprovalDecision) async {
        // false: the prompt changed; stay open to show the refreshed request and model.approveError.
        if await model.approve(d) { dismiss() }
    }
}
