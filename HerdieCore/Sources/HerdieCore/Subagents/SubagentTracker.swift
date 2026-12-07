import Foundation

/// Follows one session's subagents: lists `subagents/` with one `machine.exec`, reads each meta with
/// `file.read` (finished metas once), and reads the transcripts of the unfinished ones incrementally.
/// Calls run one at a time, in order.
public actor SubagentTracker {
    /// Which subagent transcripts a refresh reads.
    public enum Tails: Sendable {
        case none
        /// Phase `.running` only: the cheap default for cards and the header.
        case running
        /// Running and quiet, all of them up to `metaBudget` (not `maxTails`): before an approval, every
        /// subagent that could be asking must be read fresh (`ApprovalTarget`).
        case unfinished
    }

    /// Metas read per refresh at most: the newest files, plus any the chat links to.
    public static let metaBudget = 24
    /// Subagent transcripts read per refresh at most, except in `.unfinished` mode (`metaBudget`).
    public static let maxTails = 6
    public static let listTimeout = 10

    let source: any TranscriptSource
    let runner: any CommandRunner
    private var directory: String?
    private var metas: [String: SubagentMeta] = [:]
    private var readers: [String: TranscriptReader] = [:]
    private var transcripts: [String: Transcript] = [:]
    private var readAt: [String: Int] = [:]
    private var last: Task<SubagentSnapshot, Error>?

    public init(source: any TranscriptSource, runner: any CommandRunner) {
        self.source = source; self.runner = runner
    }

    /// `linkedIDs`: agent ids the chat already knows (from `agentId:` result lines); their metas are read too.
    public func refresh(session: SessionRef, linkedIDs: Set<String> = [], tails: Tails = .running) async throws -> SubagentSnapshot {
        let previous = last
        let task = Task {
            _ = try? await previous?.value
            return try await self.perform(session: session, linkedIDs: linkedIDs, tails: tails)
        }
        last = task
        return try await task.value
    }

    private func perform(session: SessionRef, linkedIDs: Set<String>, tails: Tails) async throws -> SubagentSnapshot {
        let dir = SubagentPaths.directory(transcriptPath: session.transcriptPath)
        if dir != directory {
            directory = dir; metas = [:]; readers = [:]; transcripts = [:]; readAt = [:]
        }
        let result = try await runner.run(SubagentPaths.listLine(directory: dir), timeout: Self.listTimeout)
        guard result.code == 0, let listing = SubagentPaths.parseListing(result.stdoutText) else { return .empty }

        let listed = Set(listing.files.map(\.id))
        var wanted = Set(listing.files.prefix(Self.metaBudget).map(\.id))
        wanted.formUnion(linkedIDs.intersection(listed))
        for file in listing.files where wanted.contains(file.id) && metas[file.id]?.finished != true {
            if let meta = try await readMeta(directory: dir, id: file.id) { metas[file.id] = meta }
        }

        var states = listing.files.map { f in
            SubagentState(id: f.id, meta: metas[f.id], modified: f.modified,
                          phase: SubagentPhase.of(meta: metas[f.id], modified: f.modified, now: listing.now), transcript: nil)
        }
        let reading: [String] = switch tails {
        case .none: []
        case .running: states.filter { $0.phase == .running }.map(\.id)
        case .unfinished: states.filter { $0.phase != .done }.map(\.id)
        }
        // A subagent that just finished gets one last read, so its card shows how it ended.
        // Those come first for the cards; together with the rest they stay within `maxTails`. For an
        // approval, the unfinished ones come first and the cap is `metaBudget`: a finishing read left out
        // keeps its reader and happens next refresh.
        let finishing = states.filter { $0.phase == .done && readers[$0.id] != nil }.map(\.id)
        var seen = Set<String>()
        let ordered = tails == .unfinished ? reading + finishing : finishing + reading
        let cap = tails == .unfinished ? Self.metaBudget : Self.maxTails
        let toRead = ordered.filter { seen.insert($0).inserted }.prefix(cap)
        for id in toRead {
            let reader = readers[id] ?? TranscriptReader(source: source, includeSidechain: true)
            readers[id] = reader
            let ref = SessionRef(configDir: session.configDir, sessionID: id, cwd: session.cwd,
                                 transcriptPath: SubagentPaths.transcript(directory: dir, id: id), updatedAt: nil)
            transcripts[id] = try await reader.refresh(session: ref)
            readAt[id] = Int(listing.now)
        }
        for id in finishing where toRead.contains(id) { readers[id] = nil }
        // Forget subagents that left the listing.
        readers = readers.filter { listed.contains($0.key) }
        transcripts = transcripts.filter { listed.contains($0.key) }
        metas = metas.filter { listed.contains($0.key) }
        readAt = readAt.filter { listed.contains($0.key) }
        for i in states.indices {
            states[i].transcript = transcripts[states[i].id]
            states[i].transcriptReadAtSec = readAt[states[i].id]
        }
        return SubagentSnapshot(now: listing.now, agents: states)
    }

    private func readMeta(directory: String, id: String) async throws -> SubagentMeta? {
        do {
            let r = try await source.read(path: SubagentPaths.meta(directory: directory, id: id), offset: 1, limit: nil)
            return SubagentMeta.parse(r.text)
        } catch let error as HCError where error.kind == "not_found" {
            return nil       // the meta lands just after the transcript; next refresh
        }
    }
}
