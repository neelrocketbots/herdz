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
    /// Texts sent but not yet seen as a new user record in the transcript.
    var pendingSends: [String] { pending.map(\.text) }
    /// Same sends with a stable unique id each (the same text can be pending twice).
    var pendingItems: [(id: UUID, text: String)] { pending.map { ($0.token, $0.text) } }
    private var pending: [Pending] = []
    private struct Pending {
        let token = UUID()
        let text: String
        /// User record ids that existed at send time (or were claimed since); a match must be outside this set.
        var baseline: Set<String>
    }
    private(set) var error: String?
    /// The approve sheet's own error, so chat errors don't show there (and vice versa).
    private(set) var approveError: String?
    /// True while an approval is in flight; a second approve is ignored.
    private(set) var isAnswering = false
    /// True while a stop is in flight; a second stop is ignored.
    private(set) var isStopping = false
    var draft = ""

    @ObservationIgnored private let store: HerdrStore
    @ObservationIgnored private let deps: ChatDeps
    @ObservationIgnored private var reader: TranscriptReader
    @ObservationIgnored private var session: SessionRef?
    @ObservationIgnored private var lastPid: Int32?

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
            let located = try await deps.locate(pid)
            if let located {
                session = located
            } else if pid != lastPid {
                // A new process with no session of its own: don't show the old process's conversation.
                // A fresh reader too, so a later session can't bring the old conversation back.
                session = nil
                reader = TranscriptReader(source: deps.source)
                transcript = Transcript()
                hasEarlier = false
            }
            lastPid = pid
            guard let session else { return }
            let reader = reader
            let refreshed = try await reader.refresh(session: session)
            // A pid change may have replaced the reader during the await: drop the stale result.
            guard reader === self.reader else { return }
            transcript = refreshed
            hasEarlier = await reader.hasEarlier
            resolvePending()
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = (error as? ActionError)?.message ?? "Couldn't read this conversation."
        }
    }

    /// Pairs each pending send with a distinct user record that appeared after it was sent.
    private func resolvePending() {
        var claimed = Set<String>()
        var remaining: [Pending] = []
        for p in pending {
            let match = userRecords().first { $0.text == p.text && !p.baseline.contains($0.id) && !claimed.contains($0.id) }
            if let match { claimed.insert(match.id) } else { remaining.append(p) }
        }
        for i in remaining.indices { remaining[i].baseline.formUnion(claimed) }
        pending = remaining
    }

    private func userRecords() -> [(id: String, text: String)] {
        // A phone send is usually wrapped by hc (plain user text), but a bare `/cmd args` lands as a command record.
        transcript.items.compactMap {
            switch $0 {
            case .user(let id, let text, _), .command(let id, let text): (id, text)
            default: nil
            }
        }
    }

    func loadEarlier() async {
        let before = Set(userRecords().map(\.id))
        do {
            let reader = reader
            let loaded = try await reader.loadEarlier()
            guard reader === self.reader else { return }
            transcript = loaded
            hasEarlier = await reader.hasEarlier
            // Older records revealed by paging are not new sends.
            let added = Set(userRecords().map(\.id)).subtracting(before)
            for i in pending.indices { pending[i].baseline.formUnion(added) }
        } catch is CancellationError {
        } catch {
            self.error = (error as? ActionError)?.message ?? "Couldn't load earlier messages."
        }
    }

    func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let entry = Pending(text: text, baseline: Set(userRecords().map(\.id)))
        pending.append(entry)
        draft = ""
        do {
            try await deps.send(terminalID, text)
            error = nil
        } catch {
            pending.removeAll { $0.token == entry.token }
            draft = text
            if !(error is CancellationError) {
                self.error = (error as? ActionError)?.message ?? "Couldn't send."
            }
        }
    }

    func stop() async {
        guard !isStopping else { return }
        isStopping = true
        defer { isStopping = false }
        do { _ = try await deps.stop(terminalID) } catch is CancellationError {} catch {
            self.error = (error as? ActionError)?.message ?? "Couldn't stop."
        }
    }

    /// Returns false when the prompt changed (the sheet should refresh instead of closing).
    @discardableResult
    func approve(_ decision: ApprovalDecision) async -> Bool {
        guard !isAnswering else { return false }
        isAnswering = true
        approveError = nil
        defer { isAnswering = false }
        let expected = transcript.pendingToolUse?.id
        do {
            try await deps.approve(terminalID, decision, expected) { [weak self] in
                await self?.refresh()
                return await self?.transcript.pendingToolUse?.id
            }
            return true
        } catch ActionError.promptChanged {
            await refresh()
            approveError = ActionError.promptChanged.message
            return false
        } catch is CancellationError {
            return false
        } catch {
            approveError = (error as? ActionError)?.message ?? "Couldn't answer the prompt."
            return false
        }
    }

    /// The approve sheet calls this when it appears, so an old failure isn't shown for a new prompt.
    func clearApproveError() { approveError = nil }

    /// While on screen: refresh when the terminal's turn/status changes; poll every 1.5 s while working.
    func run(onFirstRefresh: () -> Void = {}) async {
        await refresh()
        onFirstRefresh()
        var last = (terminal?.turn, terminal?.status?.state)
        while !Task.isCancelled {
            do { try await Task.sleep(for: isWorking ? .milliseconds(1500) : .milliseconds(500)) } catch { break }
            let now = (terminal?.turn, terminal?.status?.state)
            if isWorking || now != last { await refresh(); last = now }
        }
    }
}
