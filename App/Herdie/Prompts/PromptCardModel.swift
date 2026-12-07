import Foundation
import Observation
import HerdieCore

/// The prompt sheet's cards beyond plain Allow and Deny: notes, plans, questions, and the fallback. It owns the
/// screen read those cards need: their digits and labels come from the screen, never from memory.
@MainActor @Observable
final class PromptCardModel {
    /// A run that stopped: the card falls back while the prompt is still `prompt`.
    struct Stuck: Equatable {
        var prompt: PromptStamp?
        var partly: Bool
    }

    @ObservationIgnored private weak var chat: ChatModel?
    private(set) var screen: PromptScreen?
    /// The prompt `screen` was read for: a read for an older prompt doesn't count.
    private var screenFor: PromptStamp?
    /// True while this card's run is in flight (the chat's one in-flight gate is held meanwhile).
    private(set) var isAnswering = false
    private(set) var error: String?
    private(set) var stuck: Stuck?

    static let cantAnswer = "Can't answer this here. Open Terminal."

    init(chat: ChatModel) { self.chat = chat }

    private var currentScreen: PromptScreen? {
        guard let chat, screenFor == chat.shownPrompt else { return nil }
        return screen
    }

    var card: PromptCard {
        guard let chat else { return .fallback(lines: [], canCancel: false) }
        let prompt = chat.shownPrompt
        if let stuck, stuck.prompt == prompt {
            return .fallback(lines: currentScreen?.lines ?? [],
                             canCancel: PromptKind.escapeIsSafe(statusKind: chat.blockedKind, msg: prompt?.msg))
        }
        return PromptCard.make(statusKind: chat.blockedKind, msg: prompt?.msg, target: chat.pendingApproval,
                               isReading: chat.isReadingPrompt, screen: currentScreen)
    }

    /// The chat's "needs you" bar: which kind of prompt waits.
    var bar: (title: String, symbol: String) {
        guard let chat else { return ("Needs your approval", "hand.raised.fill") }
        switch PromptKind.classify(statusKind: chat.blockedKind, msg: chat.shownPrompt?.msg, tool: chat.pendingApproval?.call.name) {
        case .permission: return ("Needs your approval", "hand.raised.fill")
        case .plan: return ("Plan to review", "list.bullet.clipboard.fill")
        case .question: return ("Claude asks", "questionmark.bubble.fill")
        case .unknown: return ("Needs you", "exclamationmark.bubble.fill")
        }
    }

    func clearError() { error = nil }

    /// Reads the screen for the prompt on show (capped like every chat read, `SendGate.readTimeout`). A failed
    /// read, or one that finishes after the prompt changed, keeps what was there.
    func readScreen() async {
        guard let chat, let prompt = chat.shownPrompt else { return }
        guard let text = await chat.readScreen(), prompt == chat.shownPrompt else { return }
        let parsed = PromptScreen.parse(text)
        if parsed != screen { screen = parsed }
        if screenFor != prompt { screenFor = prompt }
    }

    /// Runs `action` on the prompt the card shows. True when every key went (the sheet closes). Refused while
    /// plain Allow/Deny or anything else works the Mac's input (the chat's one in-flight gate).
    func perform(_ action: PromptAction) async -> Bool {
        guard let chat, !isAnswering, chat.claimPromptRun() else { return false }
        isAnswering = true
        error = nil
        defer {
            isAnswering = false
            chat.releasePromptRun()
        }
        // Digits and labels come from the screen as it is now, not from the last poll.
        await readScreen()
        let prompt = chat.shownPrompt
        let card = self.card
        guard prompt != nil, let steps = PromptSteps.make(action, card: card, screen: currentScreen) else {
            error = Self.cantAnswer
            return false
        }
        let run = PromptRun(statusKind: card.statusKind ?? chat.blockedKind,
                            expected: ApprovalExpectation(toolUseID: chat.pendingApproval?.call.id, prompt: prompt),
                            steps: steps)
        do {
            try await chat.sendPromptRun(run)
            stuck = nil
            chat.didAnswer(note: Self.note(action, card: card))
            return true
        } catch ActionError.promptChanged {
            await chat.refresh()
            error = ActionError.promptChanged.message
            return false
        } catch let failure as PromptDriveError {
            // Cancellation after a key arrives here too: the prompt may be half answered.
            if case .mismatch(let sent) = failure { stuck = Stuck(prompt: prompt, partly: sent > 0) }
            error = failure.message(for: run)
            return false
        } catch is CancellationError {
            // Before any key: nothing was sent.
            return false
        } catch {
            self.error = (error as? ActionError)?.message ?? "Couldn't answer the prompt."
            return false
        }
    }

    static func note(_ action: PromptAction, card: PromptCard) -> String {
        switch action {
        case .allowWithNote: return "Allowed · note sent"
        case .denyWithNote: return "Denied · note sent"
        case .approvePlan: return "Plan approved"
        case .approvePlanAuto: return "Plan approved · auto mode"
        case .revisePlan: return "Changes sent"
        case .answer: return "Answered"
        case .chatAboutQuestion: return "Chat about it"
        case .cancel:
            if case .plan = card { return "Plan rejected" }
            if case .question = card { return "Declined" }
            return "Cancelled"
        }
    }
}
