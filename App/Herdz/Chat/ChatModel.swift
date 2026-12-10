import Foundation
import Observation
import HerdzCore

/// What the composer needs beyond the chat: keys and uploads to the terminal, and the slash catalog.
/// The screen read is `ChatDeps.screen`.
struct ComposerDeps: Sendable {
    /// Presses hc key names; returns what hc saw (blocked: they went to a prompt).
    var keys: @Sendable (String, [String]) async throws -> KeysOutcome
    var put: @Sendable (String, String, Data) async throws -> String = { _, _, _ in throw ActionError.unavailable }
    var catalog: SlashCatalog?
    /// Waits between screen reads; tests pass `{ _ in }`.
    var pause: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    /// The live status (`terminal.get`): queue keys go only while it matches the read they follow.
    var status: @Sendable (String) async throws -> LiveStatus = { _ in throw ActionError.unavailable }
}

struct ChatDeps: Sendable {
    var locate: @Sendable (Int32) async throws -> SessionRef?
    var source: any TranscriptSource
    /// Types the text and presses Enter. Returns hc's `started`: whether Claude went working within a few
    /// seconds (nil when it can't tell). False after an idle send can mean a dialog took the text.
    var send: @Sendable (String, String) async throws -> Bool?
    var stop: @Sendable (String) async throws -> String
    /// Terminal, decision, what the sheet showed, and the re-check: given the live prompt from `terminal.get`,
    /// the call it is for now, or that none is open (see `AgentActions.approve`).
    var approve: @Sendable (String, ApprovalDecision, ApprovalExpectation, @Sendable (PromptStamp) async throws -> LiveCall) async throws -> Void
    /// Runs a prompt card's keys (notes, plans, questions, the fallback's Esc), bound like `approve`: terminal, the run,
    /// and the same re-check (see `AgentActions.answer`).
    var answer: @Sendable (String, PromptRun, @Sendable (PromptStamp) async throws -> LiveCall) async throws -> Void = { _, _, _ in
        throw ActionError.unavailable
    }
    /// Sets Herdr's shared `herdr.seen` to the terminal's turn (best effort).
    var markSeen: @Sendable (Terminal) async throws -> Void = { _ in }
    /// Saved transcripts, so a reopened chat shows at once. Nil: no cache.
    var cache: TranscriptCache? = nil
    /// File preview access; nil where previews aren't available.
    var files: FilePreviewDeps? = nil
    /// `machine.exec` for the status strip (branch, PR) and the subagent listing; nil: neither is shown.
    var runner: (any CommandRunner)? = nil
    /// The terminal's visible screen (`terminal.read`), for the Terminal footer sheet; nil: no footer.
    var screen: (@Sendable (String) async throws -> String)? = nil
    var composer: ComposerDeps? = nil
}

@MainActor @Observable
final class ChatModel {
    enum Phase: Equatable {
        /// Nothing to show yet: the first read is in flight.
        case loading
        /// The terminal has no Claude Code session file (or no foreground process).
        case noSession
        case loaded
    }

    let terminalID: String
    private(set) var transcript = Transcript()
    private(set) var hasEarlier = false
    private(set) var phase = Phase.loading
    /// True until the first read (or the cache) has something to show.
    var isLoadingInitial: Bool { phase == .loading }
    /// True while a page above the loaded messages is being read.
    private(set) var isLoadingEarlier = false
    /// Texts sent but not yet seen as a new user record in the transcript.
    var pendingSends: [String] { pending.map(\.text) }
    /// Same sends with a stable unique id each (the same text can be pending twice).
    /// `queued` only while the turn runs: the buttons go as soon as it ends (the queue went with it).
    var pendingItems: [PendingItem] { pending.map { PendingItem(id: $0.token, text: $0.text, images: $0.images, queued: $0.queued && isWorking, stale: $0.stale) } }
    struct PendingItem: Identifiable { let id: UUID; let text: String; let images: Int; let queued: Bool; var stale = false }
    private var pending: [Pending] = []
    private struct Pending {
        let token = UUID()
        /// What the user typed.
        let text: String
        /// What was sent (text plus image paths); what a transcript record is matched against.
        var sent: String
        var paths: [String] = []
        let images: Int
        /// The pictures themselves, so Edit and Send now can put them back.
        var files: [ComposerAttachment] = []
        /// Sent while Claude worked: it waits in Claude Code's queue (Edit and Send now apply).
        var queued = false
        /// When it went, for `PendingTimeout`.
        var sentAt = ContinuousClock.now
        /// No record matched in time: the bubble offers Retry and Remove.
        var stale = false
        /// User record ids that existed at send time (or were claimed since); a match must be outside this set.
        var baseline: Set<String>
        /// The session file read at send time; nil when none was known yet. Only that file's earlier pages
        /// hold records older than the send.
        var sessionPath: String?
    }
    /// True while a send call is in flight (the network write), not until the transcript echoes it.
    var isSending: Bool { sendsInFlight > 0 }
    private(set) var sendsInFlight = 0
    private(set) var error: String?
    /// The approve sheet's own error, so chat errors don't show there (and vice versa).
    private(set) var approveError: String?
    /// True while an approval is in flight; a second approve is ignored.
    private(set) var isAnswering = false
    /// True while a stop is in flight; a second stop is ignored.
    private(set) var isStopping = false
    /// Blocked, but the request isn't in the transcript yet: the chat re-reads every second for up to 10 s.
    private(set) var isReadingPrompt = false
    /// "Allowed · waiting for Claude" after an answer went through; the chat shows it for a few seconds.
    /// A fresh id per answer, so the same text twice still buzzes and gets its own few seconds.
    private(set) var answerNote: (id: UUID, text: String)?
    /// True while Edit or Send now runs: both (and sends) wait for it.
    private(set) var isQueueActionBusy = false
    /// "Sent" / "Already sent" after a queue action found the message gone; the chat shows it for a few seconds.
    private(set) var queueNote: String?
    /// Bumped to ask the view to focus the composer (Edit filled the draft).
    private(set) var focusTick = 0
    /// A queue action may have left text in the Mac's input: sends read it first and wait while it holds text.
    @ObservationIgnored private var macInputSuspect = false
    /// Claude's ghost suggestion, when one was picked after the Mac-input flag went up: it reads as text, but the
    /// pick needed an empty box first, so a read showing exactly it counts as empty for the flag.
    @ObservationIgnored private var ghostSinceFlag: String?
    static let checkMacInput = "Check the Mac's input."
    /// Set once the running queue action has sent Up: from then on a failure may leave text in the Mac's input.
    @ObservationIgnored private var upSent = false
    /// The terminal as this screen sees it. Stored and replaced only when it changes, so views reading
    /// `isBlocked`, `isWorking`, `title` or `previewCwd` don't re-render on every Herdr event (they never read the store).
    private(set) var agent: ChatAgentState
    /// The blocked terminal's `status_ms` and message, for `pendingApproval`. Kept like `agent` (replaced only
    /// when it changes), so views asking for the pending call don't re-render on every Herdr event.
    /// It can lag the Mac: an answer is bound to it, and `AgentActions` refuses if the live prompt differs.
    private(set) var blockedPrompt: PromptStamp?
    /// hc's `status.kind` for the blocked prompt (`permission`, `question`, …); nil while not blocked or when hc
    /// doesn't say. Kept like `blockedPrompt` (replaced only when it changes).
    private(set) var blockedKind: String?
    var draft = ""
    /// Claude Code's ghost-text suggestion for the next prompt. Shown as the placeholder; only an explicit
    /// send with an empty draft (or the insert button) uses it.
    private(set) var suggestion: String?
    var visibleSuggestion: String? {
        // `suggestion` first: a view only watches what this read, and the conditions after it can short-circuit
        // (no suggestion yet reads as stale), which left the placeholder on "Reply" when one arrived.
        guard let suggestion, draft.isEmpty, attachments.isEmpty, !isBlocked, !isWorking, dialog == nil,
              !suggestionIsStale else { return nil }
        return suggestion
    }
    /// A suggestion goes stale: the Mac's may have changed, and a send must not resurrect an old one.
    var suggestionLifetime: TimeInterval = 600
    @ObservationIgnored private var suggestionAt = Date.distantPast
    /// The look after a turn ends. Internal (read-only) for tests.
    @ObservationIgnored private(set) var suggestionTask: Task<Void, Never>?
    /// Clears the suggestion when it goes stale (`visibleSuggestion` reads `Date.now`, which views don't observe).
    @ObservationIgnored private var suggestionExpiry: Task<Void, Never>?
    private var suggestionIsStale: Bool { Date.now.timeIntervalSince(suggestionAt) >= suggestionLifetime }
    /// Pictures waiting to go with the next send (at most `ImageUploadPolicy.maxImages`).
    private(set) var attachments: [ComposerAttachment] = []
    /// Built-ins at once; the Mac's own commands once `loadCommands` has read them.
    private(set) var commands = BuiltinCommands.all
    /// The slash list: only while the draft is `/name` being typed.
    var slashMatches: [SlashCommand] {
        SlashFilter.query(draft: draft).map { SlashFilter.matches($0, in: commands) } ?? []
    }

    func pickCommand(_ c: SlashCommand) { draft = c.invocation }

    /// Cached list first, then a refresh (at most every `SlashCatalog.ttl`). Never blocks typing: it only publishes.
    func loadCommands() async {
        guard let catalog = deps.composer?.catalog, let ctx = Self.previewContext(session: session, foregroundCwd: agent.cwd) else { return }
        let configDir = session?.configDir ?? ctx.home + "/.claude"
        if let hit = await catalog.cached(configDir: configDir, cwd: ctx.cwd), hit != commands { commands = hit }
        let fresh = await catalog.load(configDir: configDir, cwd: ctx.cwd)
        if !Task.isCancelled, fresh != commands { commands = fresh }
    }
    /// The dialog open in the terminal (`/model`, `/config`, …), as its screen lines; nil when none is known.
    private(set) var dialog: [String]?
    /// The `/` command last sent from here ("/cost"): what an open dialog is called. Nil when none was sent.
    private(set) var dialogCommand: String?
    /// Bumped to ask the view to present the dialog sheet.
    private(set) var dialogShown = 0
    /// True while `pressDialogKey` runs; the sheet's keys wait for it.
    private(set) var isPressingDialogKey = false
    /// The look for a dialog after the last `/` send. Internal (read-only) for tests.
    @ObservationIgnored private(set) var slashFollowUp: Task<Void, Never>?
    /// True while `send` reads the screen before sending: a second tap is ignored.
    @ObservationIgnored private var isGating = false
    /// When this phone last sent a `/` command; cleared once a later read shows the input box.
    @ObservationIgnored private var lastSlashSendAt: ContinuousClock.Instant?
    /// A `/` went out within `SendGate.slashWindow` and no read has shown the input box since: a dialog may be up.
    private var recentSlash: Bool { lastSlashSendAt.map { .now - $0 < SendGate.slashWindow } ?? false }
    /// Model and context use from the newest assistant record.
    private(set) var usage: ModelUsage?
    /// Branch and PR of the session's folder; nil until known, or when it isn't a git repository.
    private(set) var repo: RepoStatus?
    /// The subagents as the cards show them: replaced only when an agent changes (`sameAgents`), so a listing
    /// that only moves the times doesn't redraw the chat.
    private(set) var subagents = SubagentSnapshot.empty
    /// The newest listing, times and all. The approval checks need its `now` and read times.
    @ObservationIgnored private(set) var latestSubagents = SubagentSnapshot.empty

    @ObservationIgnored private let store: HerdrStore
    @ObservationIgnored private let deps: ChatDeps
    @ObservationIgnored private var reader: TranscriptReader
    @ObservationIgnored private var session: SessionRef?
    @ObservationIgnored private var lastPid: Int32?
    /// When and at which turn the session was last located: a poll re-locates only when these are stale.
    @ObservationIgnored private var locatedAt: ContinuousClock.Instant?
    @ObservationIgnored private var locatedTurn: UInt64?
    @ObservationIgnored private var earlierLoad: Task<Bool, Never>?
    /// When this chat first saw the agent blocked (nil while not blocked).
    @ObservationIgnored private var blockedSince: ContinuousClock.Instant?
    /// When the last turn ended (working or blocked to anything else).
    @ObservationIgnored private var idleSince: ContinuousClock.Instant?
    /// The single background backfill, started by `refresh` while `run` is active.
    @ObservationIgnored private var backfillTask: Task<Void, Never>?
    /// Overlapping `run` calls (a quick pop and re-push) each count: one ending must not stop the other.
    /// Internal (read-only) for tests.
    @ObservationIgnored private(set) var activeRuns = 0
    @ObservationIgnored private lazy var tracker: SubagentTracker? = deps.runner.map { SubagentTracker(source: deps.source, runner: $0) }
    /// The status read in flight; `statusAgain` asks for one more when it ends.
    @ObservationIgnored private var statusTask: Task<Void, Never>?
    @ObservationIgnored private var statusAgain = false
    /// The turn the branch and PR were read at: they are read again once per turn.
    @ObservationIgnored private var repoTurn: UInt64?
    @ObservationIgnored private var repoCwd: String?
    @ObservationIgnored private var subagentsRefreshedAt: ContinuousClock.Instant?
    @ObservationIgnored private var subagentChats: [String: SubagentChatModel] = [:]

    /// A poll re-locates the session at least this often (the file moves on /clear).
    static let relocateInterval: Duration = .seconds(10)
    /// Subagents are listed at most this often while something runs (and at once on a turn or status change).
    static let subagentInterval: Duration = .seconds(5)

    init(terminalID: String, store: HerdrStore, deps: ChatDeps) {
        self.terminalID = terminalID; self.store = store; self.deps = deps
        reader = TranscriptReader(source: deps.source)
        agent = ChatAgentState(store.terminal(terminalID))
        blockedPrompt = PromptStamp(blocked: store.terminal(terminalID))
        blockedKind = Self.kind(blocked: store.terminal(terminalID))
        updateSpaceID()
        if let runner = deps.files?.runner {
            pastedImages = PastedImageLoader { [weak self] uuid in
                // The current session's file: messages of an earlier session (before /clear) aren't in it, and show as unreadable.
                guard let path = await self?.session?.transcriptPath else { throw PastedImages.LoadError.unreadable }
                return try await PastedImageFetcher(runner: runner).blocks(uuid: uuid, path: path)
            }
        }
    }

    /// Images pasted into user messages, read from the transcript when shown. Nil without file access.
    @ObservationIgnored private(set) var pastedImages: PastedImageLoader?

    /// The live terminal from the store. For the model's own reads only: a view reading this re-renders on every event.
    var terminal: Terminal? { store.terminal(terminalID) }
    var isBlocked: Bool { agent.isBlocked }
    var isWorking: Bool { agent.isWorking }
    /// The space this agent sits in, for the chat header's link.
    /// Stored, not computed: a view reading it must not depend on every terminal event. Kept up to date by `updateSpaceID`.
    private(set) var spaceID: String?
    private func updateSpaceID() {
        let id = terminal.flatMap { store.layout.location(of: $0)?.spaceID }
        if id != spaceID { spaceID = id }
        let place = AgentNaming.places(terminals: store.terminals, layout: store.layout)[terminalID]?.text
        if place != self.place { self.place = place }
    }
    /// "acme-web · 1" (`AgentNaming`), kept with `spaceID`.
    private(set) var place: String?
    /// The chat's name, as on every screen: the session title, else the place.
    var name: String { agent.sessionTitle.isEmpty ? (place ?? title) : agent.sessionTitle }
    /// Under the name: the place, when the name is the session title.
    var subtitle: String? { agent.sessionTitle.isEmpty ? nil : place }
    /// The tool call the blocked agent is asking about, if it is in the transcript.
    /// Only a call the approval target names as the main agent's. With no target, the main agent's single open
    /// call counts only when no unfinished subagent could be the one asking.
    var awaitingToolID: String? {
        guard isBlocked else { return nil }
        if let target = pendingApproval { return target.source == .main ? target.call.id : nil }
        return subagents.agents.contains { $0.phase != .done } ? nil : transcript.pendingToolUse?.id
    }
    var title: String { agent.title.isEmpty ? "Chat" : agent.title }

    #if DEBUG
    func previewDialogCommand(_ command: String) { dialogCommand = command }
    func previewRepo(_ status: RepoStatus) { repo = status }
    #endif

    var contextMeter: ContextMeter? { usage.map { ContextMeter($0, windows: contextWindows) } }
    /// Claude Code's per-model windows for the session's account (its statusline's `ctx %` uses them).
    private(set) var contextWindows: [String: Int] = [:]
    @ObservationIgnored private var windowsConfigDir: String?

    /// Reads the account's windows from the config's `.claude.json`, once per config dir. Quiet on failure:
    /// the table applies.
    func loadContextWindows() async {
        guard let configDir = session?.configDir, configDir != windowsConfigDir else { return }
        windowsConfigDir = configDir
        let path = ModelContext.configFile(configDir: configDir, home: FilePaths.home(configDir: configDir))
        guard let text = try? await deps.source.read(path: path, offset: 1, limit: nil).text,
              configDir == session?.configDir else { return }
        let windows = ModelContext.windows(configJSON: text)
        if windows != contextWindows { contextWindows = windows }
    }

    /// Background commands Claude started, running first (`BackgroundCommands`). Derived again only when the
    /// transcript changed.
    var backgroundTasks: [BackgroundCommand] {
        let key = (transcript.items.count, transcript.items.last?.id)
        if let cached = backgroundCache, cached.count == key.0, cached.last == key.1 { return cached.tasks }
        let tasks = BackgroundCommands.derive(transcript.items)
        backgroundCache = (key.0, key.1, tasks)
        return tasks
    }
    @ObservationIgnored private var backgroundCache: (count: Int, last: String?, tasks: [BackgroundCommand])?
    /// Tool rows whose command still runs in the background.
    var backgroundToolIDs: Set<String> { Set(backgroundTasks.filter(\.isRunning).map(\.toolUseID)) }

    /// The last `lines` lines of a background command's output file. Only Claude's own `.output` files.
    /// Given what is shown (`previous`), reads only from its last line on: a line count, then what's new.
    func backgroundOutput(_ task: BackgroundCommand, lines: Int = 200, after previous: OutputTail? = nil) async throws -> OutputTail {
        guard let path = task.outputPath, path.hasSuffix(".output"), path.contains("/tasks/") else { return OutputTail(lines: 0, text: "") }
        let count = try await deps.source.read(path: path, offset: 1, limit: 0).lines
        if let previous, let from = previous.resumeLine(count: count) {
            let chunk = try await deps.source.read(path: path, offset: from, limit: nil).text
            return previous.merged(chunk: chunk, count: count, keep: lines)
        }
        guard count > 0 else { return OutputTail(lines: 0, text: "") }
        let start = max(1, count - lines + 1)
        return OutputTail(lines: count, text: try await deps.source.read(path: path, offset: start, limit: lines).text)
    }

    /// Start, last write and last line of each background command's output file, by task id (`refreshBackgroundInfo`).
    private(set) var backgroundInfo: [String: BackgroundFileInfo] = [:]
    /// The Mac's clock minus the phone's, in seconds, from the latest listing or probe: running times tick on the phone.
    private(set) var macClockOffset: TimeInterval?

    /// The Mac's clock now, as far as the phone can tell (the phone's when no listing has come yet).
    func macNow(_ date: Date = .now) -> TimeInterval { date.timeIntervalSince1970 + (macClockOffset ?? 0) }

    /// Reads start, last write and last line of the background commands' output files, in one `machine.exec`. Quiet on failure.
    func refreshBackgroundInfo() async {
        guard let runner = deps.runner else { return }
        let tasks = backgroundTasks.filter { $0.outputPath.map(BackgroundProbe.isOutputFile) == true }
        let paths = tasks.compactMap(\.outputPath)
        guard !paths.isEmpty,
              let result = try? await runner.run(BackgroundProbe.line(paths: paths), timeout: 10), result.code == 0,
              let parsed = BackgroundProbe.parse(result.stdoutText, paths: paths) else { return }
        macClockOffset = TimeInterval(parsed.now) - Date.now.timeIntervalSince1970
        var info: [String: BackgroundFileInfo] = [:]
        for task in tasks { if let path = task.outputPath, let i = parsed.files[path] { info[task.id] = i } }
        if info != backgroundInfo { backgroundInfo = info }
    }

    /// A subagent's state, time, tool calls and report, from its listing and the main transcript.
    func subagentSummary(_ agent: SubagentState) -> SubagentSummary {
        SubagentSummary.make(agent, items: transcript.items, now: latestSubagents.now)
    }

    /// The call the approve sheet asks about: the main agent's, or one subagent's (see `ApprovalTarget`).
    var pendingApproval: ApprovalTarget? { approvalTarget(for: isBlocked ? blockedPrompt : nil) }

    /// The call `prompt` is for. Named only when it is the one open call across the main transcript and every
    /// unfinished subagent, all read at or after the block began (`.unfinished` refreshes while blocked, and
    /// the re-check, which passes the live prompt from `terminal.get`).
    private func approvalTarget(for prompt: PromptStamp?) -> ApprovalTarget? {
        ApprovalTarget.resolve(main: transcript, subagents: latestSubagents.agents,
                               blockedSinceMs: prompt?.statusMs,
                               listedAtSec: latestSubagents.now > 0 ? Int(latestSubagents.now) : nil,
                               statusMsg: prompt?.msg)
    }

#if DEBUG
    /// Compact key=value facts for the prompt fallback card: the phone's own inputs to `approvalTarget`.
    var debugPromptFacts: String {
        let stamp = blockedPrompt
        let ms = stamp?.statusMs
        let blockStart = ms.map { Int(($0 + 999) / 1000) }
        let live = latestSubagents.agents.filter { $0.phase != .done }
        let liveFacts = live.map { "\($0.id.prefix(6)):t\($0.transcript != nil ? 1 : 0)@\($0.transcriptReadAtSec.map(String.init) ?? "nil")" }
        let listedAt = latestSubagents.now > 0 ? Int(latestSubagents.now) : nil
        let trace = ApprovalTarget.resolveTrace(main: transcript, subagents: latestSubagents.agents, blockedSinceMs: ms,
                                                listedAtSec: listedAt, statusMsg: stamp?.msg)
        let resolved = ApprovalTarget.resolve(main: transcript, subagents: latestSubagents.agents, blockedSinceMs: ms,
                                              listedAtSec: listedAt, statusMsg: stamp?.msg)
        let age = blockedSince.map { (ContinuousClock.now - $0).components.seconds }
        let card = prompts.card
        let cardName: String = switch card {
        case .reading: "reading"
        case .permission: "permission"
        case .plan: "plan"
        case .question: "question"
        case .fallback: "fallback"
        }
        return [
            "kind=\(blockedKind ?? "nil"):\(String((stamp?.msg ?? "nil").prefix(30)))",
            "stamp=\(ms.map(String.init) ?? "nil") blockStart=\(blockStart.map(String.init) ?? "nil")",
            "session=\(session == nil ? "nil" : "set"):\(session?.transcriptPath.split(separator: "/").last.map(String.init) ?? "-")",
            "items=\(transcript.items.count) open=[\(transcript.openToolCalls.map(\.name).joined(separator: ","))]",
            "subs=\(latestSubagents.agents.count) live=\(live.count) now=\(latestSubagents.now) [\(liveFacts.joined(separator: " "))]",
            "pending=\(pendingApproval == nil ? "nil" : "set") reading=\(isReadingPrompt)",
            "blockedSince=\(age.map { "\($0)s" } ?? "nil")",
            "needsListing=\(needsListingSinceBlock)",
            "card=\(cardName) currentScreen=\(prompts.currentScreen == nil ? "nil" : "set") screenForMatches=\(prompts.debugScreenForMatches)",
            "resolve=\(resolved?.call.name ?? "nil")" + (resolved == nil ? " why=\(trace)" : ""),
        ].joined(separator: "\n")
    }
#endif

    /// No call is open in the transcripts as read (`UnwrittenCall.noOpenCall`): a call-less permission prompt may get
    /// a screen-bound card.
    var noOpenCall: Bool { UnwrittenCall.noOpenCall(main: transcript, subagents: latestSubagents.agents) }

    /// The subagent's own chat, read-only; one per subagent while this session lasts. Nil before the session is known.
    func subagentChatModel(for id: String) -> SubagentChatModel? {
        if let existing = subagentChats[id] { return existing }
        guard let session else { return nil }
        let path = SubagentPaths.transcript(directory: SubagentPaths.directory(transcriptPath: session.transcriptPath), id: id)
        let ref = SessionRef(configDir: session.configDir, sessionID: id, cwd: session.cwd, transcriptPath: path, updatedAt: nil)
        let chat = SubagentChatModel(agentID: id, session: ref, source: deps.source, state: { [weak self] in
            self?.subagents.agent(id: id)
        }, awaiting: { [weak self] in
            guard let target = self?.pendingApproval, case .subagent(let asker, _) = target.source, asker == id else { return nil }
            return target.call.id
        })
        subagentChats[id] = chat
        return chat
    }

    /// Lists the session's subagents and reads the unfinished ones (`tails`). Quiet on failure: the cards just stay as they were.
    func refreshSubagents(tails: SubagentTracker.Tails = .running) async {
        _ = try? await readSubagents(tails: tails)
    }

    /// `refreshSubagents`, but a failed read throws (the approval re-check must not trust an old snapshot).
    private func readSubagents(tails: SubagentTracker.Tails) async throws {
        guard let tracker, let session else { throw ActionError.promptChanged }
        let linked = Set(transcript.items.compactMap { item -> String? in
            guard case .tool(let call) = item, Transcript.subagentTools.contains(call.name), let text = call.result?.text else { return nil }
            return SubagentPaths.agentID(inResult: text)
        })
        subagentsRefreshedAt = .now
        let snapshot = try await tracker.refresh(session: session, linkedIDs: linked, tails: tails)
        guard session == self.session else { throw ActionError.promptChanged }
        latestSubagents = snapshot
        if !snapshot.sameAgents(as: subagents) { subagents = snapshot }
        if snapshot.now > 0 { macClockOffset = TimeInterval(snapshot.now) - Date.now.timeIntervalSince1970 }
        // A subagent's call may be the prompt the sheet is waiting for.
        updatePromptRead()
    }

    /// Branch and PR, read once per turn (and when the session's folder changes). Quiet on failure.
    func refreshRepo() async {
        guard let runner = deps.runner, let cwd = session?.cwd else { return }
        let turn = terminal?.turn
        guard turn != repoTurn || cwd != repoCwd else { return }
        repoTurn = turn
        repoCwd = cwd
        let status: RepoStatus?
        do {
            status = try await RepoStatusProbe.fetch(cwd: cwd, runner: runner)
        } catch {
            // A failed read says nothing about the branch: keep what is shown and retry on the next refresh.
            if cwd == repoCwd { repoTurn = nil }
            return
        }
        // The folder changed during the read: that read's answer is for the old one.
        guard cwd == repoCwd else { return }
        if status != repo { repo = status }
    }

    /// Subagents and repo after a transcript refresh, at the pace `run` allows.
    private func refreshStatus(force: Bool) async {
        // While the sheet waits for the request, as often as the transcript: the prompt may be a subagent's,
        // and only a listing taken after the block began can name any call.
        let fast = isReadingPrompt || needsListingSinceBlock
        let interval = fast ? PromptRead.retryInterval : PollPace.delay(base: Self.subagentInterval, saving: DataSaver.isOn)
        let due = subagentsRefreshedAt.map { ContinuousClock.now - $0 >= interval } ?? true
        if force || (due && (isWorking || fast || subagents.runningCount > 0)) {
            await refreshSubagents(tails: isBlocked ? .unfinished : .running)
        }
        await refreshRepo()
        await loadContextWindows()
    }

    /// Blocked with no call named, and no subagent listing from after the block began (none landed, or each failed):
    /// nothing can name the call until one does. Keeps the listing at the reading pace after the 10 s window too,
    /// which only decides the spinner, so a late listing still turns the fallback into the real card.
    private var needsListingSinceBlock: Bool {
        guard isBlocked, let ms = blockedPrompt?.statusMs, ms > 0, pendingApproval == nil else { return false }
        return latestSubagents.now < Int64((ms + 999) / 1000)
    }

    var canReadFooter: Bool { deps.screen != nil }

    /// The Terminal footer's lines; nil when the screen can't be read here.
    func readFooter() async -> [String]? {
        guard let screen = deps.screen else { return nil }
        guard let text = try? await screen(terminalID) else { return nil }
        return TerminalFooter.lines(text)
    }

    /// Takes the store's current view of the terminal, if it changed.
    func syncAgent(now: ContinuousClock.Instant = .now) {
        setAgent(ChatAgentState(store.terminal(terminalID)), now: now)
        syncBlockedPrompt()
    }

    private func setAgent(_ new: ChatAgentState, now: ContinuousClock.Instant = .now) {
        guard new != agent else { return }
        let old = agent
        agent = new
        // Any change into idle (also from unknown or a vanished terminal) gives the records a moment to land.
        if !new.isWorking, !new.isBlocked, new.state != old.state || !old.exists || old.pid != new.pid { idleSince = now }
        // A turn only starts once the Mac's input was submitted: whatever a queue action left there is gone.
        // Not blocked to working: that is the answered prompt's turn going on.
        if new.isWorking, !old.isWorking, !old.isBlocked, macInputSuspect { clearMacInputFlag() }
        // Unblocked: the next prompt opens the sheet again even if Herdr gives it the same stamp.
        if !new.isBlocked { autoPresented = nil }
        if new.isWorking || new.isBlocked {
            suggestionTask?.cancel()
            suggestion = nil
        } else if old.isWorking || old.isBlocked {
            // The turn ended: Claude Code may show a suggestion a moment later.
            suggestionTask?.cancel()
            suggestionTask = Task { [weak self] in await self?.lookForSuggestion() }
        }
        // Idle: Claude Code sent the queue at the turn's end, so nothing of ours is queued any more.
        if !new.isWorking, !new.isBlocked, pending.contains(where: \.queued) {
            for i in pending.indices { pending[i].queued = false }
        }
        // A prompt is up, or a turn started: no dialog is open. Not a turn right after a `/` from here:
        // the dialog may be up whatever the status says, so only a read clears it then.
        if new.isBlocked || (new.isWorking && !recentSlash), dialog != nil { dialog = nil }
    }

    // MARK: Prompt suggestion

    /// Reads the Mac's input box at `PromptSuggestion.reads` (until one is found, then nothing) and keeps what looks like
    /// Claude Code's suggestion. Skips when something else is going on or in the composer.
    func lookForSuggestion() async {
        guard let c = deps.composer, deps.screen != nil, draft.isEmpty, attachments.isEmpty, dialog == nil,
              !isWorking, !isBlocked, !isQueueActionBusy, !pending.contains(where: \.queued) else { return }
        var inputs: [String?] = []
        for delay in PromptSuggestion.reads {
            do { try await c.pause(delay) } catch { return }
            if Task.isCancelled || isWorking || isBlocked || !draft.isEmpty { return }
            guard let text = await readScreen() else { inputs.append(nil); continue }
            let input = ClaudeScreen.parse(text).input
            // The Mac's input shows empty: whatever a key or queue action may have left there is gone.
            if input == "", macInputSuspect { clearMacInputFlag() }
            inputs.append(input)
            if PromptSuggestion.pick(inputs) != nil { break }
        }
        guard !Task.isCancelled, !isWorking, !isBlocked, draft.isEmpty, attachments.isEmpty, dialog == nil,
              !pending.contains(where: \.queued) else { return }
        suggestion = PromptSuggestion.pick(inputs)
        suggestionAt = .now
        if macInputSuspect, let suggestion { ghostSinceFlag = suggestion }
        scheduleSuggestionExpiry()
    }

    private func scheduleSuggestionExpiry() {
        suggestionExpiry?.cancel()
        guard suggestion != nil else { return }
        let at = suggestionAt
        let lifetime = suggestionLifetime
        suggestionExpiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, lifetime)))
            guard !Task.isCancelled, let self, self.suggestionAt == at else { return }
            self.suggestion = nil
        }
    }

    /// Puts the suggestion in the draft to edit.
    func useSuggestion() {
        draft = suggestion ?? draft
        suggestion = nil
        focusTick += 1
    }

    // MARK: Dialogs

    /// One screen read, capped at `SendGate.readTimeout`. Nil when it failed or took too long. The prompt cards
    /// read through it too.
    func readScreen() async -> String? {
        guard let screen = deps.screen else { return nil }
        let id = terminalID
        return await withTaskGroup(of: String?.self) { group in
            group.addTask { try? await screen(id) }
            group.addTask { try? await Task.sleep(for: SendGate.readTimeout); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// A fresh read: true when a dialog is on screen, false when not (the input box is back), nil when the
    /// read failed (what is known stays). `endsSlashWindow`: an input box seen here ends `recentSlash`.
    private func readDialog(endsSlashWindow: Bool = true, yieldingToKeys: Bool = false) async -> Bool? {
        await readDialogScreen(endsSlashWindow: endsSlashWindow, yieldingToKeys: yieldingToKeys)?.open
    }

    /// What a dialog read saw: the screen, and the live status (`terminal.get`) read just before it. `live` is
    /// nil when that call failed or there is none; a key press then fails closed.
    private struct DialogRead { let open: Bool; let text: String; let live: LiveStatus? }

    /// `readDialog`, with the text and the live status read. The store can lag the Mac: a live blocked status
    /// means the screen is an approval picker, not a dialog, so `dialog` goes (the sheet closes and the approve
    /// handoff runs once the store catches up).
    /// `yieldingToKeys`: the poll's recheck drops its read when a dialog key or prompt card started during it,
    /// so it can't clear or replace `dialog` under them.
    private func readDialogScreen(endsSlashWindow: Bool = true, yieldingToKeys: Bool = false) async -> DialogRead? {
        let live = try? await deps.composer?.status(terminalID)
        guard let text = await readScreen() else { return nil }
        if yieldingToKeys, isPressingDialogKey || isPressingKey || isRunningPromptCard { return nil }
        let recent = recentSlash
        if endsSlashWindow, ClaudeScreen.parse(text).input != nil { lastSlashSendAt = nil }
        // A prompt or a turn means no dialog, whatever a late read says (a turn only when no `/` went out lately).
        let blocked = isBlocked || live?.isBlocked == true
        let verdict = blocked || (isWorking && !recent) ? .send : SendGate.verdict(screen: text)
        switch verdict {
        case .dialog(let lines):
            if lines != dialog { dialog = lines }
            return DialogRead(open: true, text: text, live: live)
        case .send:
            if dialog != nil { dialog = nil }
            return DialogRead(open: false, text: text, live: live)
        }
    }

    /// Reads the screen and sets or clears `dialog`. A failed read changes nothing.
    func checkForDialog() async { _ = await readDialog() }

    /// The poll's look at a dialog already known: closed on the Mac (or one that closed itself) while Claude stays
    /// idle, nothing else would clear it, and the composer would say a dialog is open with none there. Not while a
    /// dialog key or a prompt card is working the screen (they read it themselves).
    func recheckDialog() async {
        guard dialog != nil, deps.screen != nil, !isWorking, !isBlocked, !isPressingDialogKey, !isPressingKey,
              !isRunningPromptCard else { dialogRecheck = (0, 0); return }
        // A dialog left open the same: re-read on every 2nd, then 4th poll (`PollPace`), so its closing on the
        // Mac still shows within about 6 s.
        if dialogRecheck.wait > 0 { dialogRecheck.wait -= 1; return }
        let before = dialog
        _ = await readDialog(yieldingToKeys: true)
        let unchanged = dialog != nil && dialog == before ? dialogRecheck.unchanged + 1 : 0
        dialogRecheck = (PollPace.ticks(unchanged: unchanged, failures: 0, saving: DataSaver.isOn) - 1, unchanged)
    }
    /// Polls to skip before the next dialog re-read, and same-dialog reads in a row.
    @ObservationIgnored private var dialogRecheck: (wait: Int, unchanged: Int) = (0, 0)

    /// Presses `key` in the dialog, each press only after a fresh read still shows the dialog: once the input
    /// box is back, a key would go to Claude's input (Enter sends the Mac's draft, Esc clears it).
    /// After each press the screen is read until it differs from before (hc presses after ~3 s of quiet), for
    /// about 4 s. Esc is pressed again (up to `SendGate.maxEscapes`) while the dialog stays: Config's first Esc
    /// only goes back. A screen that never changed gets no second press: the sheet shows it instead.
    func pressDialogKey(_ key: TerminalKey) async {
        await pressDialogKey(hcName: key.hcName, spoken: key.spokenName, escape: key == .esc)
    }

    /// A letter or digit the dialog asks for (`DialogHints`), pressed like any dialog key.
    func pressDialogKey(named name: String) async {
        await pressDialogKey(hcName: name, spoken: name, escape: false)
    }

    private func pressDialogKey(hcName: String, spoken: String, escape: Bool) async {
        guard let composer = deps.composer, !isPressingDialogKey, !isPressingKey, !isRunningPromptCard else { return }
        isPressingDialogKey = true
        defer { isPressingDialogKey = false }
        let presses = escape ? SendGate.maxEscapes : 1
        guard var before = await readDialogScreen() else { error = "Couldn't read the screen."; return }
        for _ in 0..<presses {
            guard before.open else { return }
            // Bound like a queue key: not blocked by the store or a fresh `terminal.get`, and the status (state and
            // `status_ms`) unchanged since the read. An approval picker can replace the dialog between the two.
            guard before.live != nil else { error = "Couldn't check the Mac."; return }
            syncAgent()
            let now = try? await composer.status(terminalID)
            guard !isBlocked, let now, let read = before.live, now.canPress(since: read) else {
                if now?.isBlocked == true || isBlocked, dialog != nil { dialog = nil }
                error = now == nil ? "Couldn't check the Mac." : "Claude's status changed."
                return
            }
            do { _ = try await composer.keys(terminalID, [hcName]) } catch {
                if !(error is CancellationError) { self.error = (error as? ActionError)?.message ?? "Couldn't press \(spoken)." }
                return
            }
            var after: DialogRead?
            for _ in 0..<SendGate.changeChecks {
                do { try await composer.pause(SendGate.changePoll) } catch { return }
                if let read = await readDialogScreen(), read.text != before.text { after = read; break }
            }
            guard let after else {
                // Nothing changed: the key may still be waiting in hc. Don't add another; show what is open.
                if dialog != nil { dialogShown += 1 }
                return
            }
            before = after
        }
    }

    /// After a `/` send: a dialog opens a moment later and writes no transcript record, so its bubble goes.
    /// Only `token`'s bubble: another pending slash send may still be on its way.
    private func followUpSlash(token: UUID) async {
        guard let composer = deps.composer, deps.screen != nil else { return }
        for wait in SendGate.slashChecks {
            do { try await composer.pause(wait) } catch { return }
            if Task.isCancelled { return }
            // The window stays open: the dialog may only open after these reads.
            if await readDialog(endsSlashWindow: false) == true {
                pending.removeAll { $0.token == token }
                dialogShown += 1
                return
            }
        }
    }

    /// The Inbox's Review asked for the approve sheet; the chat opens it once, whatever Settings › Open Approve says.
    @ObservationIgnored private var reviewRequested = false
    func requestReview() { reviewRequested = true }
    /// True once after `requestReview()`, while blocked. Taken either way: a prompt answered on the Mac before the
    /// chat came up takes its Review with it, so a later prompt isn't opened as if Review had been tapped for it.
    func takeReviewRequest() -> Bool {
        defer { reviewRequested = false }
        return reviewRequested && isBlocked
    }

    /// The prompt (`blockedPrompt`) the approve sheet last showed, by itself or by hand.
    @ObservationIgnored private var autoPresented: PromptStamp?

    /// The sheet is up for the current prompt, however it opened (the bar, Review, Back from Terminal): the prompt has
    /// been shown, so a later chance to open by itself (back online, a reconnect) leaves it shut once put off.
    func approveSheetShown() {
        if isBlocked, let prompt = blockedPrompt { autoPresented = prompt }
    }

    /// Whether the approve sheet may open by itself now; true at most once per prompt (its `status_ms` and
    /// message), so coming back to the chat doesn't pop it again. Never offline: the answer couldn't go.
    /// The "Needs your approval" bar always opens it.
    func claimAutoPresent(online: Bool) -> Bool {
        guard online, isBlocked, let prompt = blockedPrompt, prompt != autoPresented else { return false }
        autoPresented = prompt
        return true
    }

    private func syncBlockedPrompt() {
        let t = terminal
        let prompt = PromptStamp(blocked: t)
        if prompt != blockedPrompt { blockedPrompt = prompt }
        let kind = Self.kind(blocked: t)
        if kind != blockedKind { blockedKind = kind }
    }

    /// hc's `status.kind` of a blocked terminal; nil while it isn't blocked.
    nonisolated static func kind(blocked t: Terminal?) -> String? {
        PromptStamp(blocked: t) != nil ? t?.status?.kind : nil
    }

    /// A preview for a file mentioned in this chat: relative paths start at the session's cwd (or, with no
    /// session, the terminal's foreground cwd), `~` at the Mac user's home. Nil when previews aren't available
    /// or no cwd is known.
    /// The GitHub origin of the chat's directory, once looked up. Nil: none, or not looked up yet.
    private(set) var githubRepo: GitHubRepo?
    @ObservationIgnored private var origin: GitOrigin?

    var previewCwd: String? { Self.previewContext(session: session, foregroundCwd: agent.cwd)?.cwd }

    /// Looks up the origin remote through the Mac (cached per directory, off the main thread).
    func loadGitHubRepo() async {
        guard let files = deps.files, let cwd = previewCwd else { return }
        let origin = origin ?? GitOrigin(runner: files.runner)
        self.origin = origin
        let repo = await origin.repo(cwd: cwd)
        if !Task.isCancelled, repo != githubRepo { githubRepo = repo }
    }

    func previewModel(for ref: FileRef) -> FilePreviewModel? {
        guard let files = deps.files,
              let ctx = Self.previewContext(session: session, foregroundCwd: agent.cwd) else { return nil }
        return FilePreviewModel(ref: ref, cwd: ctx.cwd, home: ctx.home, deps: files)
    }

    /// Where file targets resolve: the session's cwd and home, else the foreground process's cwd with a home
    /// guessed from it (`/Users/x/...`, `/home/x/...`), else `/`.
    nonisolated static func previewContext(session: SessionRef?, foregroundCwd: String?) -> (cwd: String, home: String)? {
        if let session { return (session.cwd, FilePaths.home(configDir: session.configDir)) }
        guard let cwd = foregroundCwd, !cwd.isEmpty else { return nil }
        let parts = cwd.split(separator: "/", omittingEmptySubsequences: true)
        let home = parts.count >= 2 && (parts[0] == "Users" || parts[0] == "home") ? "/\(parts[0])/\(parts[1])" : "/"
        return (cwd, home)
    }

    func refresh() async {
        syncAgent()
        await reload()
        updatePromptRead()
    }

    /// Whether the approve sheet is still waiting for the request. `now` is for tests.
    func updatePromptRead(now: ContinuousClock.Instant = .now) {
        if isBlocked { blockedSince = blockedSince ?? now } else { blockedSince = nil }
        let reading = PromptRead.isReading(blockedFor: blockedSince.map { now - $0 }, hasPending: pendingApproval != nil)
        if reading != isReadingPrompt { isReadingPrompt = reading }
    }

    func clearAnswerNote() { answerNote = nil }
    func clearQueueNote() { queueNote = nil }

    /// True when the session's transcript was read and published.
    @discardableResult
    private func reload() async -> Bool {
        // No terminal or foreground process yet (still connecting): stay in the current phase, loading on a first open.
        guard let pid = terminal?.foreground?.pid else { return false }
        do {
            // Re-locate when the process or turn changed, or every `relocateInterval`: the session file can move (/clear).
            let turn = terminal?.turn
            let relocate = PollPace.delay(base: Self.relocateInterval, saving: DataSaver.isOn)
            let stale = locatedAt.map { ContinuousClock.now - $0 >= relocate } ?? true
            if session == nil || pid != lastPid || turn != locatedTurn || stale {
                let located = try await deps.locate(pid)
                locatedAt = .now
                locatedTurn = turn
                if let located {
                    session = located
                } else if pid != lastPid {
                    // A new process with no session of its own: don't show the old process's conversation.
                    // A fresh reader too, so a later session can't bring the old conversation back.
                    session = nil
                    reader = TranscriptReader(source: deps.source)
                    transcript = Transcript()
                    hasEarlier = false
                    usage = nil
                    subagents = .empty
                    latestSubagents = .empty
                    subagentChats = [:]
                }
            }
            lastPid = pid
            guard let session else {
                if transcript.items.isEmpty { phase = .noSession }
                return false
            }
            let reader = reader
            // First open of this session: show the cached copy while the network catches up.
            if let cache = deps.cache, await reader.session == nil,
               let snapshot = await cache.load(sessionID: session.sessionID, transcriptPath: session.transcriptPath),
               let restored = await reader.restore(snapshot, session: session) {
                let earlier = await reader.hasEarlier
                let restoredUsage = await reader.usage
                if reader === self.reader {
                    // A saved copy holds only records from before this run: none of them is a send still pending.
                    let old = Set(restored.items.compactMap { item -> String? in
                        switch item { case .user(let id, _, _), .command(let id, _): id; default: nil }
                    })
                    for i in pending.indices { pending[i].baseline.formUnion(old) }
                    // Published together (no await between): a view update must not see the items with the old phase.
                    transcript = restored
                    hasEarlier = earlier
                    usage = restoredUsage
                    phase = .loaded
                }
            }
            let refreshed = try await reader.refresh(session: session)
            let earlier = await reader.hasEarlier
            let newUsage = await reader.usage
            // A pid change may have replaced the reader during the await: drop the stale result.
            guard reader === self.reader else { return false }
            // Published together, with no await in between: a frame must not show the new user record
            // next to its still-pending "Sending…" bubble, or the items with the loading phase.
            transcript = refreshed
            hasEarlier = earlier
            if newUsage != usage { usage = newUsage }
            phase = .loaded
            resolvePending()
            // While the Mac's input may hold text, the warning stays (another read's error doesn't).
            error = macInputSuspect ? Self.checkMacInput : nil
            await startBackfillIfNeeded()
            return true
        } catch is CancellationError {
            return false
        } catch {
            self.error = (error as? ActionError)?.message ?? "Couldn't read this conversation."
            if phase == .loading { phase = .loaded }
            return false
        }
    }

    /// While `run` is active: page back whenever the current reader still needs it (a late session, Retry,
    /// or a new reader after a pid change). One backfill at a time.
    /// Internal for tests.
    func startBackfillIfNeeded() async {
        guard activeRuns > 0, backfillTask == nil, await reader.needsBackfill else { return }
        // Checked again after the await: another caller may have started one meanwhile, and a second
        // task would orphan the first (the run's end cancels only the one in `backfillTask`).
        guard activeRuns > 0, backfillTask == nil else { return }
        backfillTask = Task { [weak self] in
            let finished = await self?.backfill() ?? false
            let cancelled = Task.isCancelled
            self?.backfillTask = nil
            // A `run` that started while the cancelled one was winding down skipped its own start: pick it up.
            // A leaving run has already dropped out of `activeRuns`, so this starts nothing for it. Not after a
            // failed page: the poll retries, so a dead link doesn't spin.
            if finished || cancelled { await self?.startBackfillIfNeeded() }
        }
    }

    /// Pairs each pending send with a distinct user record that appeared after it was sent.
    private func resolvePending() {
        var claimed = Set<String>()
        var remaining: [Pending] = []
        for p in pending {
            let match = userRecords().first { SendMatch.exact(sent: p.sent, paths: p.paths, record: $0.text) && !p.baseline.contains($0.id) && !claimed.contains($0.id) }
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

    /// Reads one page above the loaded messages. A call while a page is loading waits for that page instead.
    /// Returns false when the page couldn't be read.
    @discardableResult
    func loadEarlier() async -> Bool {
        if let earlierLoad { return await earlierLoad.value }
        isLoadingEarlier = true
        // The page clears its own slot as it finishes (on the main actor, before anyone sees it done), not the
        // caller that started it: a joiner can resume first, and a finished page left in the slot would answer
        // its next call at once, without suspending, so a `while hasEarlier` loop would spin the main actor.
        let task = Task {
            let ok = await loadEarlierPage()
            earlierLoad = nil
            isLoadingEarlier = false
            return ok
        }
        earlierLoad = task
        return await task.value
    }

    /// The first row scrolled into view: page in what is above it.
    func topReached() {
        guard phase == .loaded, hasEarlier, !isLoadingEarlier else { return }
        Task { await loadEarlier() }
    }

    /// After the first open: page back until about `TranscriptReader.window` lines are loaded, publishing each page.
    /// True when it stopped because enough is loaded, not on a failed page or a cancel.
    @discardableResult
    func backfill() async -> Bool {
        var ok = true
        while !Task.isCancelled, await reader.needsBackfill {
            guard await loadEarlier() else { ok = false; break }
        }
        await saveCache()
        return ok && !Task.isCancelled
    }

    /// Saves the current session for the next open. Best effort.
    func saveCache() async {
        guard let cache = deps.cache, let snapshot = await reader.snapshot() else { return }
        await cache.save(snapshot)
    }

    private func loadEarlierPage() async -> Bool {
        do {
            let reader = reader
            let page = try await reader.loadEarlierPage()
            let earlier = await reader.hasEarlier
            guard reader === self.reader else { return true }
            transcript = page.transcript
            hasEarlier = earlier
            // Older records revealed by paging are not new sends. Only the items this page inserted count:
            // a new tail record that arrived meanwhile must still match its pending send. And only for sends made
            // while this file was already read: a send into a session found later (a new session's first message)
            // can be on its first page, when the file outgrew the first read's window before it was found.
            let added = Set(userRecords().map(\.id)).intersection(page.inserted)
            let path = session?.transcriptPath
            for i in pending.indices where pending[i].sessionPath != nil && pending[i].sessionPath == path {
                pending[i].baseline.formUnion(added)
            }
            // A send this page holds goes now, in the same update as its record.
            resolvePending()
            return true
        } catch is CancellationError {
            return false
        } catch {
            self.error = (error as? ActionError)?.message ?? "Couldn't load earlier messages."
            return false
        }
    }

    func attach(_ a: ComposerAttachment) {
        guard attachments.count < ImageUploadPolicy.maxImages else { return }
        attachments.append(a)
    }

    func removeAttachment(_ id: UUID) { attachments.removeAll { $0.id == id } }

    /// Encodes off the main actor, then attaches. Never touches the draft.
    func addImage(_ original: Data) async {
        guard attachments.count < ImageUploadPolicy.maxImages else { return }
        switch await ImageAttachmentEncoder.make(from: original) {
        case .success(let a): attach(a)
        case .failure(.unreadable): error = "Couldn't read image."
        case .failure(.tooLarge): error = "Image too large."
        }
    }

    /// One order for every composer feature: resolve the text, guard, gate, snapshot, capture, upload, send, follow up.
    func send() async {
        // Not while Edit, Send now, a Retry or a prompt card works the Mac's input: hc would wait on (or merge into) what is there.
        guard !isGating, !isQueueActionBusy, !isPressingKey, !isRetrying, !isRunningPromptCard else { return }
        if suggestion != nil, suggestionIsStale { suggestion = nil }
        // 1. Text: the trimmed draft; an empty one sends the visible suggestion.
        func resolve() -> String {
            let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            return typed.isEmpty && attachments.isEmpty ? (visibleSuggestion ?? "") : typed
        }
        // 2. Something to send.
        guard !resolve().isEmpty || !attachments.isEmpty else { return }
        // 3. Gate. A suggestion is sent only while the Mac's input still shows it.
        let typed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let confirming = typed.isEmpty && attachments.isEmpty ? visibleSuggestion : nil
        guard await passesGate(confirming: confirming) else { return }
        // Again after the read: the draft may have changed meanwhile.
        let text = resolve()
        guard !text.isEmpty || !attachments.isEmpty else { return }
        // 4. Snapshot and clear.
        let files = attachments
        draft = ""
        attachments = []
        suggestion = nil
        suggestionTask?.cancel()
        await deliver(text: text, files: files, mayQueue: true)
    }

    /// A message for a subagent, relayed by the main agent (`SubagentRelay`): sent like a typed message, with the same
    /// guards and gate, and queued while Claude works. On failure nothing goes into the main draft; false tells the
    /// subagent screen to keep its text.
    func relay(to agentID: String, text: String) async -> Bool {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !isBlocked, !isGating, !isQueueActionBusy, !isPressingKey, !isRetrying, !isRunningPromptCard else { return false }
        let message = SubagentRelay.message(description: subagents.agent(id: agentID)?.meta?.description, agentID: agentID, text: typed)
        guard await passesGate() else { return false }
        return await deliver(text: message, files: [], mayQueue: true, relayed: true)
    }

    /// A send into an open dialog presses Enter there (it picks an option or changes a setting): the draft stays
    /// and the sheet shows what is open. A failed read sends, unless a dialog is known or likely (a recent `/`
    /// from here): then it is refused. After a queue action left text in the Mac's input, a send waits until
    /// a read shows it empty (hc would wait on that draft, or merge into it).
    private func passesGate(confirming suggestion: String? = nil) async -> Bool {
        if suggestion != nil, deps.screen == nil { self.suggestion = nil; return false }
        guard deps.screen != nil else { return true }
        isGating = true
        sendsInFlight += 1
        defer { sendsInFlight -= 1; isGating = false }
        if let suggestion {
            // No keys unless the box still holds exactly it (a dialog, a typed line or a changed hint all drop it).
            guard let text = await readScreen() else { error = "Couldn't check the Mac."; return false }
            guard ClaudeScreen.parse(text).input == suggestion else { self.suggestion = nil; return false }
        }
        if macInputSuspect {
            guard let text = await readScreen() else { error = "Couldn't check the Mac."; return false }
            let input = ClaudeScreen.parse(text).input
            // Claude's ghost (picked since the flag went up) is shown in an empty box.
            let empty = input == "" || (input != nil && input == ghostSinceFlag)
            if !empty, input?.isEmpty == false { error = "Mac input in use."; return false }
            if empty { clearMacInputFlag() }
        }
        // A `/` just sent may be opening its dialog: wait for its look ("/model", then "hello" at once).
        await slashFollowUp?.value
        // false: send. true: a dialog is open. nil: unknown, and too likely to send blind.
        var open: Bool? = false
        if SendGate.shouldCheck(working: isWorking, blocked: isBlocked, dialogKnown: dialog != nil, recentSlash: recentSlash) {
            let failClosed = SendGate.failsClosed(dialogKnown: dialog != nil, recentSlash: recentSlash)
            open = await readDialog() ?? (failClosed ? nil : false)
        }
        if open == true { dialogShown += 1; return false }
        if open == nil { error = "Couldn't check the Mac."; return false }
        return true
    }

    /// Steps 5-9 of `send`, for text and pictures already taken from the composer. On failure they go back to the
    /// draft: ahead of anything typed since when `merging` (Send now's withdrawn message), else only into an empty one.
    /// A Retry's failure (`restoring`) puts its stale bubble back where it was instead.
    /// `relayed`: a subagent screen's message, which keeps its own text on failure (the main draft is left alone).
    @discardableResult
    private func deliver(text: String, files: [ComposerAttachment], mayQueue: Bool, merging: Bool = false,
                         restoring stale: (entry: Pending, index: Int)? = nil, relayed: Bool = false) async -> Bool {
        let entry = Pending(text: text, sent: text, images: files.count, files: files, baseline: Set(userRecords().map(\.id)),
                            sessionPath: session?.transcriptPath)
        pending.append(entry)
        func putBack() {
            pending.removeAll { $0.token == entry.token }
            if let stale {
                pending.insert(stale.entry, at: min(stale.index, pending.count))
                return
            }
            if relayed { return }
            if draft.isEmpty { draft = text } else if merging { draft = QueueEdit.merge(queued: text, draft: draft) }
            attachments = Array((files + attachments).prefix(ImageUploadPolicy.maxImages))
        }
        // 5. Queued or not, by the status before the send: an idle send turns the terminal working during the await.
        let wasWorking = isWorking
        sendsInFlight += 1
        defer { sendsInFlight -= 1 }
        do {
            // 6. Upload.
            var paths: [String] = []
            if !files.isEmpty {
                guard let composer = deps.composer else { throw ActionError.unavailable }
                for f in files { paths.append(try await composer.put(terminalID, f.name, f.data)) }
            }
            // 7-8. Send, matching the record by the full message.
            let sent = AttachmentMessage.compose(text: text, paths: paths)
            if let i = pending.firstIndex(where: { $0.token == entry.token }) {
                pending[i].paths = paths
                pending[i].sent = sent
            }
            if text.hasPrefix("/") {
                lastSlashSendAt = .now
                if let c = DialogTitle.command(sent: text), c != dialogCommand { dialogCommand = c }
            }
            let started = try await deps.send(terminalID, sent)
            error = nil
            // Still in a turn (working, or blocked mid-turn) when it returned: Claude Code queued it.
            if mayQueue, wasWorking, isWorking || isBlocked, let i = pending.firstIndex(where: { $0.token == entry.token }) {
                pending[i].queued = true
            }
            if text.hasPrefix("/") {
                // 9. A slash command may open a dialog a moment later: look for it, once per send.
                slashFollowUp?.cancel()
                let token = entry.token
                slashFollowUp = Task { [weak self] in await self?.followUpSlash(token: token) }
            } else if started == false, deps.screen != nil, await readDialog() == true {
                // After-the-fact damage limiting, not a guard: by now hc has pressed Enter in the dialog, which may
                // have picked an option or changed a setting. The gate above is what prevents that.
                // Claude didn't start, and a dialog is open: it took the text, so nothing reached Claude. Put it back.
                putBack()
                dialogShown += 1
                return false
            }
            return true
        } catch {
            // Keep anything typed or attached while the send was in flight.
            putBack()
            if !(error is CancellationError) {
                self.error = (error as? ActionError)?.message ?? "Couldn't send."
            }
            return false
        }
    }

    // MARK: Key row

    /// ctrl and alt from the key row: they apply to the next key, or the next character typed into the draft.
    var modifiers = ModifierLatch()
    /// True while a key-row press runs; the row waits for it.
    private(set) var isPressingKey = false
    /// A key may go now: nothing else is working the Mac's input (a key press, a send, a queue action, a dialog key).
    var canPressKey: Bool {
        deps.composer != nil && !isPressingKey && !isQueueActionBusy && !isGating && !isSending && !isPressingDialogKey && !isRetrying
            && !isRunningPromptCard
    }

    /// A key-row tap: a modifier arms; a key goes out with whatever is armed.
    func tapKeyBarItem(_ item: KeyBarItem) async {
        if case .key = item, !canPressKey { return }           // keep what is armed for the next key
        guard let combo = modifiers.tap(item) else { return }
        await pressKey(combo)
    }

    /// The draft changed from `old` to `new`. With ctrl or alt armed, one character typed at the end is a key:
    /// it comes back out of the draft and is returned for `pressKey`. Not while a key can't go (`canPressKey`):
    /// it would be dropped, so the character stays typed and the modifier stays armed. The same while blocked.
    func interceptTyped(from old: String, to new: String) -> KeyCombo? {
        guard canPressKey, !isBlocked, let hit = modifiers.intercept(old: old, new: new) else { return nil }
        draft = hit.draft
        isPressingKey = true                                   // claimed: the caller presses with `claimed: true`
        return hit.combo
    }

    /// One key from the key row, bound to the status the phone shows, like the queue keys:
    /// never while blocked (by the store or a fresh `terminal.get`), and only while `terminal.get` still says
    /// what the store says (state and `status_ms`; unknown refuses). Enter, digits and arrows only while idle or
    /// done (`LiveStatus.allows`): hc presses after ~3 s of quiet, and a prompt that opens meanwhile would take
    /// them (Enter approves). esc, ^C, tab and ⇧tab go while working. A plain Enter or digit picks an option in a
    /// picker, so with a dialog open (known, or seen by a fresh read) the dialog sheet opens instead; a failed or
    /// impossible read refuses. After a press the Mac's input may hold text (Up recalls history, Tab takes the
    /// suggestion): the next send reads it first.
    /// `claimed`: `interceptTyped` already took the pressing slot for this combo, so it can't be dropped.
    func pressKey(_ combo: KeyCombo, claimed: Bool = false) async {
        guard claimed || canPressKey else { return }
        isPressingKey = true
        defer { isPressingKey = false }
        guard let c = deps.composer else { return }
        syncAgent()
        guard !isBlocked else { return }
        let shown = LiveStatus(stored: terminal)
        guard shown.isKnown else { error = "Couldn't check the Mac."; return }
        if combo.answersPrompt, !shown.isSettled { error = "Claude is working."; return }
        if combo.selects {
            if dialog != nil { dialogShown += 1; return }
            guard let read = await readDialogScreen() else { error = "Couldn't check the Mac."; return }
            if read.open { dialogShown += 1; return }
        }
        do {
            guard try await mayPress(since: shown, c, combo: combo) else { error = "Claude's status changed."; return }
            // Before the call: it may land and still throw, and a later send must read the Mac's input first.
            // Only a key that can put text there (not esc, ^C, a cursor move): the warning would never clear.
            if combo.mayLeaveInputText {
                macInputSuspect = true
                ghostSinceFlag = nil
            }
            // hc pressed into a prompt that opened after the check: say so, the approval bar follows.
            if try await c.keys(terminalID, [combo.hcName]).isBlocked { error = "Claude needs your approval." }
        } catch is CancellationError {
        } catch {
            self.error = (error as? ActionError)?.message ?? "Couldn't press that key."
        }
    }

    // MARK: Stale sends

    /// Marks sends no record matched in time (`PendingTimeout`). The poll calls this; tests pass `now`.
    func markStalePending(now: ContinuousClock.Instant = .now) {
        guard isOnline, agent.exists, agent.pid != nil else { return }
        for i in pending.indices where !pending[i].stale {
            if PendingTimeout.isStale(sentAt: pending[i].sentAt, idleSince: idleSince, now: now,
                                      queued: pending[i].queued, working: isWorking, blocked: isBlocked) {
                pending[i].stale = true
            }
        }
    }

    /// The link to the Mac. Nothing goes stale while it is down, and a reconnect gives the records a moment to land.
    func setOnline(_ online: Bool, now: ContinuousClock.Instant = .now) {
        guard online != isOnline else { return }
        isOnline = online
        if online { idleSince = now }
    }
    private(set) var isOnline = true

    func removePending(_ id: UUID) { pending.removeAll { $0.token == id } }

    /// Whether the stale buttons may act: not while a send, key, queue action or any retry is under way
    /// (one retry at a time).
    func canActOnStale(_ id: UUID) -> Bool { !isSending && !isPressingKey && !isQueueActionBusy && !isRetrying && !isRunningPromptCard }
    private(set) var retrying: Set<UUID> = []
    /// A Retry runs from its first read to its send: keys, sends, queue actions and other retries wait for it.
    var isRetrying: Bool { !retrying.isEmpty }

    /// Re-reads first: if a record since the send holds the text (whitespace aside), it arrived changed, so the
    /// bubble goes with "Sent". Otherwise it is sent again through the same gate as any send. One retry at a
    /// time; a failed read sends nothing, and a failed send keeps the stale bubble.
    func retryPending(_ id: UUID) async {
        guard let entry = pending.first(where: { $0.token == id && $0.stale }),
              !isGating, !isQueueActionBusy, !isPressingKey, !isRetrying, !isRunningPromptCard else { return }
        retrying.insert(id)
        defer { retrying.remove(id) }
        /// true: no longer to send (it arrived or the bubble is gone). nil: the transcript couldn't be read.
        func arrived() async -> Bool? {
            syncAgent()
            guard await reload() else { error = "Couldn't check the Mac."; return nil }
            guard pending.contains(where: { $0.token == id }) else { return true }      // the read matched it
            let since = userRecords().filter { !entry.baseline.contains($0.id) }.map(\.text)
            guard PendingTimeout.looselyDelivered(entry.sent, paths: entry.paths, in: since) else { return false }
            removePending(id)
            queueNote = "Sent"
            return true
        }
        guard await arrived() == false else { return }
        guard await passesGate() else { return }
        // The record may have landed while the gate ran.
        guard await arrived() == false, let index = pending.firstIndex(where: { $0.token == id }) else { return }
        let stale = pending[index]
        removePending(id)
        await deliver(text: entry.text, files: entry.files, mayQueue: true, restoring: (stale, index))
    }

    // MARK: Queue

    /// A read a key press is bound to: the live status (`terminal.get`), then the screen.
    private struct QueueRead { let screen: ClaudeScreen; let live: LiveStatus }

    private func queueRead(_ c: ComposerDeps) async throws -> QueueRead? {
        let live = try await c.status(terminalID)
        guard let text = await readScreen() else { return nil }
        return QueueRead(screen: ClaudeScreen.parse(text), live: live)
    }

    /// Right before a key (or the interrupt): not blocked by the store or a fresh `terminal.get`, and the status
    /// (state and `status_ms`) unchanged since `read`, like an approval is bound to its prompt.
    private func mayPress(after read: QueueRead, _ c: ComposerDeps) async throws -> Bool {
        try await mayPress(since: read.live, c)
    }

    /// The one status check before any key: not blocked by the store (before and after the call) or a fresh
    /// `terminal.get`, and that call still says `shown` (state and `status_ms`, both known).
    /// With `combo`, also `LiveStatus.allows`: a key that could answer a prompt only while idle or done.
    private func mayPress(since shown: LiveStatus, _ c: ComposerDeps, combo: KeyCombo? = nil) async throws -> Bool {
        syncAgent()
        guard !isBlocked else { return false }
        let now = try await c.status(terminalID)
        syncAgent()
        guard !isBlocked else { return false }
        return combo.map { now.allows($0, since: shown) } ?? now.canPress(since: shown)
    }

    /// A queue action failed after Up: what it pulled may be in the Mac's input, or still queued. The bubbles stay
    /// (a delivered one resolves from its record) without buttons, and sends wait for an empty input.
    private func failedAfterUp() {
        for i in pending.indices { pending[i].queued = false }
        flagMacInput()
    }

    /// What may be in the Mac's input now: say so, and hold sends until a read shows it empty.
    private func flagMacInput() {
        error = Self.checkMacInput
        macInputSuspect = true
        ghostSinceFlag = nil
    }

    /// The Mac's input is known empty again: sends go, and the warning goes with the flag.
    private func clearMacInputFlag() {
        macInputSuspect = false
        ghostSinceFlag = nil
        if error == Self.checkMacInput || error == "Mac input in use." { error = nil }
    }

    private enum Withdrawal {
        /// The phone's queued messages are out of Claude Code's queue (and, when `cleared`, out of its input).
        case withdrawn(entries: [Pending], cleared: Bool)
        /// Nothing to go on with: refused, already sent, or an error was shown.
        case handled
    }

    /// Pulls the phone's queued messages back out of Claude Code with Up, for Edit and Send now.
    /// 1. A fresh read shows a queue (none of it the Mac's own), an empty input, and not blocked; Up, bound to it.
    /// 2. Read until the input fills. Its text must be the queued messages; Up recalls history when the queue
    ///    was already taken, so the transcript is re-read for them (`QueueEdit.deliveryChecks`) before believing it.
    /// 3. Clear the input, only when its text is ours (the queue, or the history Up recalled).
    private func withdraw(_ c: ComposerDeps, action: String) async throws -> Withdrawal {
        guard let before = try await queueRead(c) else { error = "Couldn't read the screen."; return .handled }
        syncAgent()
        let entries = pending.filter(\.queued)
        guard !isBlocked, !before.live.isBlocked, QueueEdit.canStart(working: isWorking, screen: before.screen) else {
            await refuse(before.screen, action: action)
            return .handled
        }
        if QueueEdit.queuedOnMacToo(screen: before.screen, phoneQueued: entries.count) { error = "Queued on the Mac too."; return .handled }
        guard try await mayPress(after: before, c) else { error = "Claude's status changed."; return .handled }
        upSent = true                                           // before the call: it may land and still throw
        _ = try await c.keys(terminalID, ["up"])
        // hc presses after ~3 s of quiet: read until the input fills.
        var after: QueueRead?
        for _ in 0..<QueueEdit.maxReads {
            try await c.pause(QueueEdit.readInterval)
            syncAgent()
            if isBlocked { break }
            guard let r = try await queueRead(c) else { continue }
            guard let input = r.screen.input else { break }     // a prompt or dialog: no more keys
            if !input.isEmpty { after = r; break }
        }
        // Up may still be waiting in hc, or its text is behind a prompt: no keys now.
        guard let after, let input = after.screen.input, !isBlocked else { flagMacInput(); return .handled }
        switch QueueEdit.classify(input: input, queued: entries.map(\.sent), history: userRecords().last?.text) {
        case .nothing, .unknown:
            flagMacInput()                                          // not ours to clear
            return .handled
        case .history:
            if !(try await clearMacInput(c, shown: input)) { flagMacInput() }
            for i in pending.indices { pending[i].queued = false }
            queueNote = "Already sent"
            return .handled
        case .queue:
            // The same text is also what Up recalls once the queue was taken: look for it in the transcript.
            var delivered = false
            for check in 0..<QueueEdit.deliveryChecks {
                await refresh()
                if entries.contains(where: { e in !pending.contains { $0.token == e.token } }) { delivered = true; break }
                if check < QueueEdit.deliveryChecks - 1 { try await c.pause(QueueEdit.deliveryInterval) }
            }
            let cleared = try await clearMacInput(c, shown: input)
            if delivered {
                if !cleared { flagMacInput() }
                for i in pending.indices { pending[i].queued = false }
                queueNote = "Sent"
                return .handled
            }
            return .withdrawn(entries: entries, cleared: cleared)
        }
    }

    /// The withdrawn messages back in the composer: their typed text ahead of the draft, their pictures ahead of
    /// the attached ones (at most `ImageUploadPolicy.maxImages`).
    private func restoreToDraft(_ entries: [Pending]) {
        let tokens = Set(entries.map(\.token))
        pending.removeAll { tokens.contains($0.token) }
        let text = entries.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n")
        if !text.isEmpty { draft = QueueEdit.merge(queued: text, draft: draft) }
        attachments = Array((entries.flatMap(\.files) + attachments).prefix(ImageUploadPolicy.maxImages))
        focusTick += 1
    }

    /// Pulls the queued messages back into the draft (ahead of what is typed), leaving the Mac's input empty.
    func editQueued() async {
        guard let c = deps.composer, deps.screen != nil, !isQueueActionBusy, !isGating, !isPressingKey, !isRetrying, !isRunningPromptCard else { return }
        syncAgent()
        guard isWorking, !isBlocked, pending.contains(where: \.queued) else { return }
        isQueueActionBusy = true
        upSent = false
        defer { isQueueActionBusy = false }
        do {
            guard case .withdrawn(let entries, let cleared) = try await withdraw(c, action: "Couldn't edit.") else { return }
            restoreToDraft(entries)
            if !cleared { flagMacInput() }
        } catch {
            if upSent { failedAfterUp() }
            else if !(error is CancellationError) { self.error = (error as? ActionError)?.message ?? "Couldn't edit." }
        }
    }

    /// Withdraws the queued messages (as Edit), interrupts the turn the way Stop does, then sends them as a new
    /// message through the usual gate. No ctrl+enter: on an approval picker it would approve. The view confirms first.
    func sendQueuedNow() async {
        guard let c = deps.composer, deps.screen != nil, !isQueueActionBusy, !isGating, !isPressingKey, !isRetrying, !isRunningPromptCard else { return }
        syncAgent()
        guard isWorking, !isBlocked, pending.contains(where: \.queued) else { return }
        isQueueActionBusy = true
        upSent = false
        defer { isQueueActionBusy = false }
        var withdrawn: [Pending] = []
        do {
            guard case .withdrawn(let entries, let cleared) = try await withdraw(c, action: "Couldn't send now.") else { return }
            withdrawn = entries
            guard cleared else { restoreToDraft(entries); flagMacInput(); return }
            // The interrupt is bound like a key: to a read showing the input empty and the status unchanged.
            guard let r = try await queueRead(c), r.screen.input == "", try await mayPress(after: r, c) else {
                restoreToDraft(entries)
                error = "Claude's status changed."
                return
            }
            let outcome = try await deps.stop(terminalID)
            let live = try await c.status(terminalID)
            guard outcome == "stopped" || AgentStatus(state: live.state ?? "").phase != .working else {
                restoreToDraft(entries)
                error = "Couldn't interrupt."
                return
            }
            withdrawn = []
            let tokens = Set(entries.map(\.token))
            pending.removeAll { tokens.contains($0.token) }
            await refresh()
            let text = entries.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n")
            let files = Array(entries.flatMap(\.files).prefix(ImageUploadPolicy.maxImages))
            guard await passesGate() else {
                draft = QueueEdit.merge(queued: text, draft: draft)
                attachments = Array((files + attachments).prefix(ImageUploadPolicy.maxImages))
                return
            }
            await deliver(text: text, files: files, mayQueue: false, merging: true)
        } catch {
            // Withdrawn but not sent: keep the words. Before that, Up's text may be in the Mac's input.
            if !withdrawn.isEmpty { restoreToDraft(withdrawn) }
            if upSent, withdrawn.isEmpty { failedAfterUp() }
            else if upSent { flagMacInput() }
            else if !(error is CancellationError) { self.error = (error as? ActionError)?.message ?? "Couldn't send now." }
        }
    }

    /// Why a queue action didn't start: Mac text, no queue (already taken: ruling 21), or no input box.
    private func refuse(_ screen: ClaudeScreen, action: String) async {
        if screen.input?.isEmpty == false {
            error = "Mac input in use."
        } else if screen.input != nil, !screen.hasQueue {
            await refresh()                                     // the bubble resolves once its record is read
            queueNote = "Already sent"
        } else if !isBlocked {
            error = action
        }
    }

    /// Clears the Mac's input, which last read as `shown`. Each round: a fresh read must show the input box (on
    /// the first, still `shown`), then `ctrl+u` twice per line in one call, bound to that read, then reads until
    /// the screen changes. At most `QueueEdit.maxClears` rounds. False when it couldn't confirm an empty input.
    private func clearMacInput(_ c: ComposerDeps, shown: String) async throws -> Bool {
        var read = try await queueRead(c)
        for round in 0..<QueueEdit.maxClears {
            guard let r = read, let input = r.screen.input else { return false }
            if input.isEmpty { return true }
            if round == 0, input != shown { return false }        // changed under us: not ours to clear
            guard try await mayPress(after: r, c) else { return false }
            _ = try await c.keys(terminalID, QueueEdit.clearKeys(for: input))
            var next: QueueRead?
            for _ in 0..<QueueEdit.maxReads {
                try await c.pause(QueueEdit.readInterval)
                guard let n = try await queueRead(c) else { continue }
                guard n.screen.input != nil else { return false }  // a prompt or dialog: stop
                if n.screen.input != input { next = n; break }
            }
            guard let next else { return false }                  // the press may still be waiting in hc: no second
            read = next
        }
        return read?.screen.input == ""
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
    /// `shown`: the screen-bound card's call as the sheet drew it, block included (`UnwrittenCall`). Only that call, on
    /// that block, is answered: a card that has since changed (another block, or a call now named) is refused here, and
    /// `AgentActions` checks the live screen against the same block.
    @discardableResult
    func approve(_ decision: ApprovalDecision, unwritten shown: UnwrittenCall? = nil) async -> Bool {
        // One in-flight gate: never alongside a prompt card's keys on the same prompt.
        guard !isAnswering, !isRunningPromptCard else { return false }
        isAnswering = true
        approveError = nil
        defer { isAnswering = false }
        // Bound to the prompt the sheet showed: the keys go only if the Mac still shows exactly it. With no call named,
        // a screen-bound card binds to the prompt and the block it showed instead.
        let callID = pendingApproval?.call.id
        if let shown, callID != nil || prompts.card.unwritten != shown {
            approveError = ActionError.promptChanged.message
            return false
        }
        let expected = ApprovalExpectation(toolUseID: callID, prompt: isBlocked ? blockedPrompt : nil, unwritten: shown)
        do {
            try await deps.approve(terminalID, decision, expected) { [weak self] live in
                guard let self else { throw CancellationError() }
                return try await self.recheckPending(live: live)
            }
            blockedSince = nil
            answerNote = (UUID(), decision == .yes ? "Allowed · waiting for Claude" : "Denied")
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

    /// The approval's re-check, just before keys are typed: both transcripts again (the main one, and every
    /// unfinished subagent's), then the call that `live` (the prompt `terminal.get` just returned, not the
    /// store's possibly lagging copy) is for. A read that fails throws instead of answering from what was
    /// read before, so no keys are typed on a stale view. With no call named, whether any call is open at all.
    private func recheckPending(live: PromptStamp) async throws -> LiveCall {
        syncAgent()
        let read = await reload()
        updatePromptRead()
        guard read else { throw ActionError.promptChanged }
        try await readSubagents(tails: .unfinished)
        return LiveCall(target: approvalTarget(for: live), main: transcript, subagents: subagents.agents)
    }

    /// The approve sheet calls this when it appears, so an old failure isn't shown for a new prompt.
    func clearApproveError() { approveError = nil }

    // MARK: Prompt cards (plan 5)

    @ObservationIgnored private var promptCards: PromptCardModel?
    /// The plan, question, note and fallback cards' state; one per chat.
    var prompts: PromptCardModel {
        if let promptCards { return promptCards }
        let m = PromptCardModel(chat: self)
        promptCards = m
        return m
    }

    /// The prompt on show, as the store has it; nil while not blocked.
    var shownPrompt: PromptStamp? { isBlocked ? blockedPrompt : nil }

    /// True from a card run's claim to its end: plain Allow/Deny, sends, keys, queue actions and retries wait for it.
    private(set) var isRunningPromptCard = false

    /// Claims the one in-flight gate for a card run. False while an approve, another card run, or anything else
    /// working the Mac's input (a send, a key, a queue action, a retry, a dialog key) is under way.
    func claimPromptRun() -> Bool {
        guard !isAnswering, !isRunningPromptCard, !isSending, !isGating, !isPressingKey, !isQueueActionBusy,
              !isRetrying, !isPressingDialogKey else { return false }
        isRunningPromptCard = true
        return true
    }

    func releasePromptRun() { isRunningPromptCard = false }

    /// A prompt card answered: the "reading" clock stops and the chat shows `note`.
    func didAnswer(note: String) {
        blockedSince = nil
        answerNote = (UUID(), note)
    }

    /// Runs a card's keys with `approve`'s re-check: both transcripts again, then the call the live prompt is for.
    func sendPromptRun(_ run: PromptRun) async throws {
        try await deps.answer(terminalID, run) { [weak self] live in
            guard let self else { throw CancellationError() }
            return try await self.recheckPending(live: live)
        }
    }

    /// An open chat means the user has seen this turn: tell Herdr, so the Mac and the Inbox agree.
    /// No call when `herdr.seen` already says this turn; a failed write is retried at the next turn.
    func markSeen() async {
        guard !isWorking, let t = terminal, TerminalCalls.markSeen(t) != nil else { return }
        try? await deps.markSeen(t)
    }

    /// A view's `run` is active.
    var isOnScreen: Bool { activeRuns > 0 }

    /// Dropping this model would lose something: it is on screen, or holds a draft, attachments, sends not yet
    /// seen in the transcript, or work in flight. The transcript cache restores only the conversation.
    var mustKeep: Bool {
        isOnScreen || !draft.isEmpty || !attachments.isEmpty || !pending.isEmpty || isSending || isPressingKey
            || isPressingDialogKey || isQueueActionBusy || isRetrying || isRunningPromptCard
    }

    /// While on screen: refresh when the terminal's turn, status or process changes; poll every 1.5 s while working.
    func run(onFirstRefresh: () -> Void = {}) async {
        activeRuns += 1
        // Earlier pages load alongside the polling below (`refresh` starts the backfill), so new messages still arrive.
        await refresh()
        onFirstRefresh()
        // A dialog left open on the Mac (`/model`, `/config`) writes nothing to the transcript: look once.
        if deps.screen != nil, !isBlocked, !isWorking { await checkForDialog() }
        await markSeen()
        await refreshStatus(force: true)
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.followChanges() }
            group.addTask { await self.poll() }
        }
        // Leave before waiting, so the cancelled backfill can't see this run as active and start another.
        activeRuns -= 1
        slashFollowUp?.cancel()
        slashFollowUp = nil
        suggestionTask?.cancel()
        suggestionTask = nil
        statusTask?.cancel()
        statusTask = nil
        statusAgain = false
        let filling = backfillTask
        filling?.cancel()
        await filling?.value
        await saveCache()
        await trimOffscreen()
    }

    /// Items a chat keeps once it leaves the screen; scrolling up pages the rest back in.
    static let offscreenItems = 2_000

    /// Off screen, drop all but the newest `offscreenItems` (after saving the cache, which has its own cap).
    /// Not while a run is active: a quick pop and re-push overlaps runs, and the chat is back on screen.
    func trimOffscreen() async {
        guard activeRuns == 0 else { return }
        let reader = reader
        // Asked again once the reader is free: a re-push while an earlier read held it skips the cut, so the
        // chat on screen never loses its pages.
        await reader.trim(toItems: Self.offscreenItems, if: { @MainActor [weak self] in self?.activeRuns == 0 })
        let trimmed = await reader.transcript
        let earlier = await reader.hasEarlier
        // Published even if re-pushed since: the reader is what that run's refreshes show anyway.
        guard reader === self.reader else { return }
        transcript = trimmed
        hasEarlier = earlier
    }

    /// While working (or reading a prompt) the transcript grows without Herdr events: poll for it.
    static let pollInterval: Duration = .milliseconds(1500)

    private struct Watched: Equatable, Sendable {
        var agent: ChatAgentState
        var prompt: PromptStamp?
        var kind: String?
    }

    /// Herdr's events drive refreshes: a new turn, status or process reads the transcript at once.
    private func followChanges() async {
        // The blocked prompt too: a new prompt can replace the last without a state change.
        for await watched in store.watch(terminalID, { Watched(agent: ChatAgentState($0), prompt: PromptStamp(blocked: $0), kind: ChatModel.kind(blocked: $0)) }) {
            updateSpaceID()
            let state = watched.agent
            let old = agent
            setAgent(state)
            let newPrompt = watched.prompt != blockedPrompt
            if newPrompt { blockedPrompt = watched.prompt }
            if watched.kind != blockedKind { blockedKind = watched.kind }
            if state.needsRefresh(since: old) || (newPrompt && watched.prompt != nil) {
                await refresh()
                requestStatusRefresh()
            }
            if state != old { await markSeen() }
        }
    }

    /// The forced status read (repo with `gh`, subagent tails) runs on its own task so event handling isn't
    /// held up by it. One in flight; requests that arrive meanwhile coalesce into one more read after it.
    private func requestStatusRefresh() {
        guard statusTask == nil else { statusAgain = true; return }
        statusTask = Task { [weak self] in
            repeat {
                guard let self else { return }
                statusAgain = false
                await refreshStatus(force: true)
            } while self?.statusAgain == true && !Task.isCancelled
            if !Task.isCancelled { self?.statusTask = nil }
        }
    }

    /// The fallback timer: idle chats only wake to check, and read nothing. One read more on the tick after
    /// work ends: Claude can write its last line after Herdr's done event.
    private func poll() async {
        var wasWorking = isWorking
        while !Task.isCancelled {
            let fast = isReadingPrompt || needsListingSinceBlock
            // A prompt being read keeps its pace; otherwise saving (Low Power, cellular) halves it.
            let pace = fast ? PromptRead.retryInterval : PollPace.delay(base: Self.pollInterval, saving: DataSaver.isOn)
            do { try await Task.sleep(for: pace) } catch { return }
            // Until a call is named, the transcript too: it may land after the reading window.
            let due = isWorking || fast || wasWorking
            wasWorking = isWorking
            updateSpaceID()
            if due { await refresh() }
            await recheckDialog()
            // Subagents can run on while the main agent is idle; the repo is re-read once per turn.
            await refreshStatus(force: false)
            // Ten seconds on, a prompt still unread is given up even without a refresh.
            updatePromptRead()
            markStalePending()
        }
    }
}
