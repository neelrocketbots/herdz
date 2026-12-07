import Foundation
import Observation
import HerdieCore

/// One subagent's own transcript, read-only. Reads only while its screen is open.
@MainActor @Observable
final class SubagentChatModel {
    let agentID: String
    private(set) var transcript = Transcript()
    private(set) var hasEarlier = false
    private(set) var isLoadingEarlier = false
    private(set) var isLoaded = false
    private(set) var error: String?

    @ObservationIgnored private let session: SessionRef
    @ObservationIgnored private let reader: TranscriptReader
    /// The parent chat's latest view of this subagent (phase, meta), read live.
    @ObservationIgnored private let state: @MainActor () -> SubagentState?

    /// While the subagent runs the file grows: read every `runningInterval`; otherwise every `idleInterval`.
    static let runningInterval: Duration = .milliseconds(1500)
    static let idleInterval: Duration = .seconds(10)

    init(agentID: String, session: SessionRef, source: any TranscriptSource, state: @escaping @MainActor () -> SubagentState?) {
        self.agentID = agentID; self.session = session; self.state = state
        reader = TranscriptReader(source: source, includeSidechain: true)
    }

    var agent: SubagentState? { state() }
    var title: String { agent?.meta?.description ?? "Subagent" }

    func refresh() async {
        do {
            transcript = try await reader.refresh(session: session)
            hasEarlier = await reader.hasEarlier
            error = nil
        } catch is CancellationError {
        } catch {
            self.error = (error as? ActionError)?.message ?? "Couldn't read this subagent."
        }
        isLoaded = true
    }

    func topReached() {
        guard isLoaded, hasEarlier, !isLoadingEarlier else { return }
        isLoadingEarlier = true
        Task {
            if let t = try? await reader.loadEarlier() { transcript = t }
            hasEarlier = await reader.hasEarlier
            isLoadingEarlier = false
        }
    }

    func run() async {
        await refresh()
        while !Task.isCancelled {
            let running = agent?.phase == .running
            do { try await Task.sleep(for: running ? Self.runningInterval : Self.idleInterval) } catch { break }
            await refresh()
        }
    }
}
