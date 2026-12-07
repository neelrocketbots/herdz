import Foundation
import Observation
import HerdieCore

struct ChatDeps: Sendable {
    var locate: @Sendable (Int32) async throws -> SessionRef?
    var source: any TranscriptSource
    var send: @Sendable (String, String) async throws -> Void
    var stop: @Sendable (String) async throws -> String
    var approve: @Sendable (String, ApprovalDecision, String?, @Sendable () async throws -> String?) async throws -> Void
}

@MainActor @Observable
final class ChatModel {
    let terminalID: String
    private(set) var transcript = Transcript()
    private(set) var hasEarlier = false
    private(set) var pendingSends: [String] = []
    private(set) var error: String?
    var draft = ""

    @ObservationIgnored private let store: HerdrStore
    @ObservationIgnored private let deps: ChatDeps
    @ObservationIgnored private let reader: TranscriptReader
    @ObservationIgnored private var session: SessionRef?

    init(terminalID: String, store: HerdrStore, deps: ChatDeps) {
        self.terminalID = terminalID; self.store = store; self.deps = deps
        reader = TranscriptReader(source: deps.source)
    }

    var terminal: Terminal? { store.terminal(terminalID) }
    var isBlocked: Bool { terminal?.status?.phase == .blocked }
    var isWorking: Bool { terminal?.status?.phase == .working }

    func refresh() async {
        guard let pid = terminal?.foreground?.pid else { return }
        do {
            // Re-locate on every refresh: the session file can move (/clear).
            if let ref = try await deps.locate(pid) { session = ref }
            guard let session else { return }
            transcript = try await reader.refresh(session: session)
            hasEarlier = await reader.hasEarlier
            pendingSends.removeAll { transcript.contains(userText: $0) }
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = (error as? ActionError)?.message ?? "Couldn't read this conversation."
        }
    }

    func loadEarlier() async {
        do { transcript = try await reader.loadEarlier(); hasEarlier = await reader.hasEarlier } catch {}
    }

    func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        pendingSends.append(text)
        draft = ""
        do {
            try await deps.send(terminalID, text)
            error = nil
        } catch {
            pendingSends.removeAll { $0 == text }
            draft = text
            if !(error is CancellationError) {
                self.error = (error as? ActionError)?.message ?? "Couldn't send."
            }
        }
    }

    func stop() async {
        do { _ = try await deps.stop(terminalID) } catch is CancellationError {} catch {
            self.error = (error as? ActionError)?.message ?? "Couldn't stop."
        }
    }

    /// Returns false when the prompt changed (the sheet should refresh instead of closing).
    @discardableResult
    func approve(_ decision: ApprovalDecision) async -> Bool {
        let expected = transcript.pendingToolUse?.id
        do {
            try await deps.approve(terminalID, decision, expected) { [weak self] in
                await self?.refresh()
                return await self?.transcript.pendingToolUse?.id
            }
            return true
        } catch ActionError.promptChanged {
            await refresh()
            error = ActionError.promptChanged.message
            return false
        } catch is CancellationError {
            return false
        } catch {
            self.error = (error as? ActionError)?.message ?? "Couldn't answer the prompt."
            return false
        }
    }

    /// While on screen: refresh when the terminal's turn/status changes; poll every 1.5 s while working.
    func run() async {
        await refresh()
        var last = (terminal?.turn, terminal?.status?.state)
        while !Task.isCancelled {
            do { try await Task.sleep(for: isWorking ? .milliseconds(1500) : .milliseconds(500)) } catch { break }
            let now = (terminal?.turn, terminal?.status?.state)
            if isWorking || now != last { await refresh(); last = now }
        }
    }
}
