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
    }

    @ObservationIgnored private weak var chat: ChatModel?
    private(set) var screen: PromptScreen?
    /// The prompt `screen` was read for: a read for an older prompt doesn't count.
    private var screenFor: PromptStamp?
    /// True while a card run is in flight: the chat's one in-flight gate.
    var isAnswering: Bool { chat?.isRunningPromptCard ?? false }
    private(set) var error: String?
    private(set) var stuck: Stuck?

    static let cantAnswer = "Can't answer this here. Open Terminal."

    init(chat: ChatModel) { self.chat = chat }

    /// The screen read for the prompt shown now (nil for an older read).
    var currentScreen: PromptScreen? {
        guard let chat, screenFor == chat.shownPrompt else { return nil }
        return screen
    }

#if DEBUG
    /// Whether `screenFor` equals the prompt shown now.
    var debugScreenForMatches: Bool { screenFor == chat?.shownPrompt }
#endif

    var card: PromptCard {
        guard let chat else { return .fallback(lines: [], canCancel: false) }
        let prompt = chat.shownPrompt
        if let stuck, stuck.prompt == prompt {
            return .fallback(lines: currentScreen?.lines ?? [],
                             canCancel: PromptKind.escapeIsSafe(statusKind: chat.blockedKind, msg: prompt?.msg))
        }
        return PromptCard.make(statusKind: chat.blockedKind, msg: prompt?.msg, target: chat.pendingApproval,
                               isReading: chat.isReadingPrompt, screen: currentScreen, noOpenCall: chat.noOpenCall)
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
    ///
    /// Bound to the prompt on show at the tap (`shown`, the stamp the view showed, must still be it): the run carries
    /// that stamp and call, never ones read after an await. A prompt that changes during the screen read (another
    /// stamp, call or kind of card) is refused with `.promptChanged`, Esc included. `drawn` is the screen-bound call as the
    /// view drew it (`UnwrittenCall`, block included): the card, then and after the fresh read, must be for exactly it.
    func perform(_ action: PromptAction, shown: PromptStamp? = nil, unwritten drawn: UnwrittenCall? = nil) async -> Bool {
        guard let chat, chat.claimPromptRun() else { return false }
        defer { chat.releasePromptRun() }
        error = nil
        // The prompt as tapped, captured before any await.
        let prompt = chat.shownPrompt
        let callID = chat.pendingApproval?.call.id
        let kind = chat.blockedKind
        let tapped = card
        if let shown, shown != prompt {
            error = ActionError.promptChanged.message
            return false
        }
        // Digits and labels come from the screen as it is now, not from the last poll.
        await readScreen()
        let card = self.card
        guard chat.shownPrompt == prompt, chat.pendingApproval?.call.id == callID, chat.blockedKind == kind,
              Self.sameKind(card, tapped), tapped.unwritten == drawn, card.unwritten == drawn else {
            error = ActionError.promptChanged.message
            return false
        }
        guard prompt != nil, let steps = PromptSteps.make(action, card: card, screen: currentScreen) else {
            error = Self.cantAnswer
            return false
        }
        let run = PromptRun(statusKind: card.statusKind ?? kind,
                            expected: ApprovalExpectation(toolUseID: callID, prompt: prompt,
                                                          unwritten: callID == nil ? drawn : nil),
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
            if case .mismatch = failure { stuck = Stuck(prompt: prompt) }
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

    /// The same kind of card (a fresh screen may fill in rows or notes, but not turn a plan into a fallback).
    private static func sameKind(_ a: PromptCard, _ b: PromptCard) -> Bool {
        switch (a, b) {
        case (.reading, .reading), (.permission, .permission), (.plan, .plan), (.question, .question), (.fallback, .fallback): true
        default: false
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
