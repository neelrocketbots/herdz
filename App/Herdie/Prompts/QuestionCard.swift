import SwiftUI
import HerdieCore

/// AskUserQuestion: one page per question, then a review page when Claude Code shows one. Nothing reaches the Mac
/// until Submit (or, for a lone single-select question, the tap on an answer); then every key goes in one bound run.
struct QuestionCard: View {
    let set: QuestionSet
    let enabled: Bool
    var target: ApprovalTarget? = nil
    /// Whether the core can press "Chat about this" here; the sheet asks it.
    var canChat = true
    let act: (PromptAction) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var drafts: [QuestionDraft]
    @State private var page: Int

    init(set: QuestionSet, enabled: Bool, target: ApprovalTarget? = nil, canChat: Bool = true, act: @escaping (PromptAction) -> Void) {
        self.set = set
        self.enabled = enabled
        self.target = target
        self.canChat = canChat
        self.act = act
        let start = Preview.start(set)
        _drafts = State(initialValue: start.drafts)
        _page = State(initialValue: start.page)
    }

    private var reviewPage: Int { self.set.questions.count }
    /// A lone single-select question answers on the tap, like the terminal: those taps send.
    private var tapSends: Bool { !self.set.hasReview }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if case .subagent(_, let description) = target?.source { SubagentAskLabel(description: description) }
            if set.hasReview { tabs }
            if set.hasReview, page == reviewPage { review } else { question(page) }
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                if canChat {
                    PromptButton(title: "Chat", symbol: "bubble.left.and.bubble.right", spoken: "Chat about this") { act(.chatAboutQuestion) }
                        .disabled(!enabled)
                }
                PromptButton(title: "Skip", symbol: "forward", spoken: "Decline to answer") { act(.cancel) }
                    .disabled(!enabled)
            }
        }
    }

    /// Every tab on one line when it fits; else headers give way to numbers; else it scrolls. Review is never cut.
    private var tabs: some View {
        ViewThatFits(in: .horizontal) {
            tabRow(compact: false)
            tabRow(compact: true)
            ScrollView(.horizontal, showsIndicators: false) { tabRow(compact: true) }
        }
    }

    private func tabRow(compact: Bool) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(set.questions.enumerated()), id: \.offset) { i, q in
                let done = drafts[i].answer(for: q) != nil
                let name = q.header.isEmpty ? "\(i + 1)" : q.header
                Button { page = i } label: {
                    Label(compact ? "\(i + 1)" : name, systemImage: done ? "checkmark.circle.fill" : "circle")
                        .lineLimit(1)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(page == i ? .accentColor : .secondary)
                .accessibilityLabel(name)
                .accessibilityValue(done ? "Answered" : "Not answered")
                .accessibilityAddTraits(page == i ? .isSelected : [])
            }
            Button { page = reviewPage } label: {
                Label("Review", systemImage: "list.bullet")
                    .labelStyle(TabLabelStyle(iconOnly: compact))
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(page == reviewPage ? .accentColor : .secondary)
            .accessibilityLabel("Review")
            .accessibilityAddTraits(page == reviewPage ? .isSelected : [])
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private struct TabLabelStyle: LabelStyle {
        let iconOnly: Bool
        @ViewBuilder func makeBody(configuration: Configuration) -> some View {
            if iconOnly { configuration.icon } else { Label(configuration).lineLimit(1) }
        }
    }

    @ViewBuilder private func question(_ i: Int) -> some View {
        let q = set.questions[i]
        Text(q.question).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
        ForEach(Array(q.options.enumerated()), id: \.offset) { index, option in
            optionRow(i, q, index + 1, option)
        }
        if set.allowsOther(at: i) { otherRow(i, q) }
        if q.multiSelect {
            PromptButton(title: "Next", symbol: "chevron.right", spoken: "Next question") { page = i + 1 }
                .disabled(drafts[i].answer(for: q) == nil)
        }
    }

    private func optionRow(_ i: Int, _ q: Question, _ k: Int, _ option: Question.Option) -> some View {
        let on = q.multiSelect ? drafts[i].picks.contains(k) : (drafts[i].pick == k && !drafts[i].usesOther)
        return Button {
            if q.multiSelect {
                drafts[i].picks.formSymmetricDifference([k])
            } else {
                drafts[i].pick = k
                drafts[i].usesOther = false
                advance(from: i)
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: q.multiSelect ? (on ? "checkmark.square.fill" : "square") : (on ? "largecircle.fill.circle" : "circle"))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.label).font(.body.weight(.semibold))
                    if let d = option.description, !d.isEmpty { Text(d).font(.footnote).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .card()
        .disabled(tapSends && !enabled)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func otherRow(_ i: Int, _ q: Question) -> some View {
        let text = PromptText.singleLine(drafts[i].other)
        HStack(spacing: 8) {
            NoteField(text: $drafts[i].other, placeholder: "Other", spoken: "Your own answer")
            if !q.multiSelect {
                Button {
                    drafts[i].usesOther = true
                    advance(from: i)
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.title2).frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Answer with this")
                .disabled(text.isEmpty || (tapSends && !enabled))
            }
        }
        if q.multiSelect, let problem = TypedKeys.problem(in: text) {
            Label(problem, systemImage: "exclamationmark.triangle")
                .font(.footnote).foregroundStyle(Color.needsYou)
        }
    }

    @ViewBuilder private var review: some View {
        Text("Review").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
        ForEach(Array(set.questions.enumerated()), id: \.offset) { i, q in
            let answer = drafts[i].answer(for: q).map(q.display)
            Button { page = i } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(q.question).font(.subheadline).foregroundStyle(.secondary)
                    Text(answer ?? "—").font(.body.weight(.semibold))
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .card()
            .accessibilityLabel("\(q.question), \(answer ?? "not answered")")
            .accessibilityHint("Change this answer")
        }
        let ready = zip(set.questions, drafts).allSatisfy { q, d in d.answer(for: q) != nil }
        PromptButton(title: "Submit", symbol: "paperplane.fill", role: .allow, spoken: "Submit answers") { submit() }
            .disabled(!enabled || !ready)
    }

    private func advance(from i: Int) {
        if set.hasReview { page = i + 1 } else { submit() }
    }

    private func submit() {
        guard enabled else { return }
        let answers = zip(set.questions, drafts).compactMap { q, d in d.answer(for: q) }
        guard answers.count == set.questions.count, set.isValid(answers) else { return }
        act(.answer(answers))
    }

    /// `-herdiePreviewPromptState review | mush`: starting states for screenshots (the simulator can't tap or type).
    private enum Preview {
        static func start(_ set: QuestionSet) -> (drafts: [QuestionDraft], page: Int) {
            var drafts = Array(repeating: QuestionDraft(), count: set.questions.count)
            var page = 0
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-herdiePreviewPromptState"), i + 1 < args.count {
                switch args[i + 1] {
                case "review" where set.questions.count == 2:
                    drafts[0].pick = 1
                    drafts[1].picks = [1]
                    page = 2
                case "mush":
                    if let m = set.questions.firstIndex(where: \.multiSelect) { drafts[m].other = "Mush" }
                default: break
                }
            }
            #endif
            return (drafts, page)
        }
    }
}
