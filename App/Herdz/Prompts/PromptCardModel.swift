import Foundation
import Observation
import HerdzCore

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
    /// Reads a text file on the Mac (`file.read`): the plan card shows the plan file, not the call's possibly stale
    /// `input.plan`. Nil: the input is shown (the driver still binds Approve to the file).
    @ObservationIgnored var readFile: (@Sendable (String) async throws -> String)?
    /// The plan file as last read, for one call.
    private var planFile: PlanFileRead?
    struct PlanFileRead: Equatable { var callID: String; var path: String; var text: String }

    static let cantAnswer = "Can't answer this here. Open Terminal."
    static let planChanged = "The plan changed. Check it again."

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
                               isReading: chat.isReadingPrompt, screen: currentScreen, noOpenCall: chat.noOpenCall,
                               planFile: planFileText)
    }

    /// The plan file of the pending ExitPlanMode call, when it is the call read.
    private var planFileText: String? {
        guard let planFile, let target = Self.planFileTarget(chat?.pendingApproval), planFile.callID == target.callID,
              planFile.path == target.path else { return nil }
        return planFile.text
    }

    private static func planFileTarget(_ target: ApprovalTarget?) -> (callID: String, path: String)? {
        guard let call = target?.call, call.name == "ExitPlanMode",
              let path = call.input["planFilePath"]?.stringValue, !path.isEmpty else { return nil }
        return (call.id, path)
    }

    /// Reads the pending plan's file (with each screen read): the card follows its edits. A failed read keeps what
    /// was there; Approve is bound to the file either way.
    func readPlanFile() async {
        guard let readFile, let target = Self.planFileTarget(chat?.pendingApproval),
              let text = try? await readFile(target.path),
              Self.planFileTarget(chat?.pendingApproval)?.callID == target.callID else { return }
        let read = PlanFileRead(callID: target.callID, path: target.path, text: text)
        if read != planFile { planFile = read }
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
    /// Returns whether the read showed something new (another screen, or the first one for this prompt).
    @discardableResult
    func readScreen() async -> Bool {
        guard let chat, let prompt = chat.shownPrompt else { return false }
        guard let text = await chat.readScreen(), prompt == chat.shownPrompt else { return false }
        let parsed = PromptScreen.parse(text)
        let changed = parsed != screen || screenFor != prompt
        if parsed != screen { screen = parsed }
        if screenFor != prompt { screenFor = prompt }
        await readPlanFile()
        return changed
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
        // The plan as tapped: a file that changed during the read is shown first, never answered unseen.
        let plan = tapped.planBinding(for: action)
        if let plan, card.planBinding(for: action) != plan {
            error = Self.planChanged
            return false
        }
        guard prompt != nil, let steps = PromptSteps.make(action, card: card, screen: currentScreen) else {
            error = Self.cantAnswer
            return false
        }
        let run = PromptRun(statusKind: card.statusKind ?? kind,
                            expected: ApprovalExpectation(toolUseID: callID, prompt: prompt,
                                                          unwritten: callID == nil ? drawn : nil),
                            steps: steps, plan: plan)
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
            switch failure {
            case .mismatch(let sent):
                // Cancellation after a key arrives here too: the prompt may be half answered. Before any key the card
                // stays: nothing was pressed, and a fresh screen read decides what it offers.
                if sent > 0 { stuck = Stuck(prompt: prompt) }
            case .planChanged(let current):
                // Nothing was sent. Show the plan as it reads now; one that can't be read is answered on the Mac.
                if let current, let target = Self.planFileTarget(chat.pendingApproval), target.callID == callID {
                    planFile = PlanFileRead(callID: target.callID, path: target.path, text: current)
                } else {
                    stuck = Stuck(prompt: prompt)
                }
            }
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
