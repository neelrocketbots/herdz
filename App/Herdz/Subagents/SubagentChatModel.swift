import Foundation
import Observation
import HerdzCore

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

    /// The call id the parent's approval is waiting on when it is this subagent's, else nil.
    @ObservationIgnored private let awaiting: @MainActor () -> String?

    init(agentID: String, session: SessionRef, source: any TranscriptSource, state: @escaping @MainActor () -> SubagentState?,
         awaiting: @escaping @MainActor () -> String? = { nil }) {
        self.agentID = agentID; self.session = session; self.state = state; self.awaiting = awaiting
        reader = TranscriptReader(source: source, includeSidechain: true)
    }

    var agent: SubagentState? { state() }
    var awaitingToolID: String? { awaiting() }
    var title: String { agent?.meta?.description ?? "Subagent" }

    func refresh() async {
        do {
            let fresh = try await reader.refresh(session: session)
            if fresh != transcript { transcript = fresh }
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
            // Done: the read above (or the last pass) was the final one; the file no longer grows.
            if agent?.phase == .done { break }
            let running = agent?.phase == .running
            let pace = PollPace.delay(base: running ? Self.runningInterval : Self.idleInterval, saving: DataSaver.isOn)
            do { try await Task.sleep(for: pace) } catch { break }
            await refresh()
            // One read after the phase turned done catches its last lines, then the loop ends above.
        }
    }
}
