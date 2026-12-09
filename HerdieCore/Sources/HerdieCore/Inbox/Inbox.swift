import Foundation

public struct InboxRow: Equatable, Sendable, Identifiable {
    public var id: String
    /// Colour key: the space id, else the shown name (an agent outside every space).
    public var spaceKey: String
    public var spaceName: String
    /// "/ N": the agent's position among its space's agents, only when the space has more than one.
    public var ordinal: Int?
    /// Claude's session title, else Herdr's status message.
    /// A shell (search only): the command that runs, or the shell's name.
    public var title: String
    public var isWorking: Bool
    public var statusMs: UInt64?
    /// `title` names the row (Claude's session title, a shell's command), not a status message.
    public var isSessionTitle: Bool
    /// A Claude agent (opens its chat); false for a shell found by search (opens its terminal).
    public var isAgent: Bool
    /// What a blocked agent asks for ("approve Bash: …"); nil otherwise.
    public var ask: String?

    public init(id: String, spaceKey: String, spaceName: String, ordinal: Int?, title: String, isWorking: Bool, statusMs: UInt64?,
                isSessionTitle: Bool = false, isAgent: Bool = true, ask: String? = nil) {
        self.id = id; self.spaceKey = spaceKey; self.spaceName = spaceName; self.ordinal = ordinal
        self.title = title; self.isWorking = isWorking; self.statusMs = statusMs; self.isSessionTitle = isSessionTitle
        self.isAgent = isAgent; self.ask = ask
    }

    /// "acme-web / 2": the number only when the space has more than one agent.
    public var heading: String { ordinal.map { "\(spaceName) / \($0)" } ?? spaceName }

    /// "acme-web · 2" (`AgentNaming`).
    public var place: String { AgentNaming.place(space: spaceName, ordinal: ordinal) }
    /// The agent's name on every screen: its session title, else its place.
    public var name: String { isSessionTitle && !title.isEmpty ? title : place }
    /// The line under the name: the place under a session title, else the status message.
    public var detail: String { isSessionTitle && !title.isEmpty ? place : title }
}

public struct InboxSections: Equatable, Sendable {
    public var needsYou: [InboxRow] = []
    public var working: [InboxRow] = []
    public var done: [InboxRow] = []
    public var idle: [InboxRow] = []
    /// Live shells that match the search; empty without one.
    public var terminals: [InboxRow] = []
    public init() {}
    public init(needsYou: [InboxRow], working: [InboxRow], done: [InboxRow], idle: [InboxRow], terminals: [InboxRow] = []) {
        self.needsYou = needsYou; self.working = working; self.done = done; self.idle = idle; self.terminals = terminals
    }
    public var isEmpty: Bool { needsYou.isEmpty && working.isEmpty && done.isEmpty && idle.isEmpty && terminals.isEmpty }
    public func row(id: String) -> InboxRow? { (needsYou + working + done + idle).first { $0.id == id } }
}

public enum Inbox {
    /// Idle rows shown before "Show N more".
    public static let idlePreviewCount = 3

    public static func sections(terminals: [Terminal], layout: HerdrLayout, query: String = "") -> InboxSections {
        let groups = AgentGroups.make(from: terminals)
        let places = AgentNaming.places(terminals: terminals, layout: layout)

        func place(_ t: Terminal) -> AgentPlace {
            places[t.address] ?? AgentPlace(spaceKey: "", spaceName: Self.cwdName(t.cwd), ordinal: nil)
        }

        func row(_ t: Terminal) -> InboxRow {
            let place = place(t)
            let ask = t.status?.phase == .blocked ? t.status?.msg.flatMap { $0.isEmpty ? nil : $0 } : nil
            return InboxRow(
                id: t.address,
                spaceKey: place.spaceKey,
                spaceName: place.spaceName,
                ordinal: place.ordinal,
                title: t.title.isEmpty ? (t.status?.msg ?? "") : t.title,
                isWorking: t.status?.phase == .working,
                statusMs: t.statusMs,
                isSessionTitle: !t.title.isEmpty,
                ask: ask
            )
        }

        func shellRow(_ t: Terminal) -> InboxRow {
            let place = place(t)
            return InboxRow(id: t.address, spaceKey: place.spaceKey, spaceName: place.spaceName, ordinal: nil,
                            title: t.paneTitle, isWorking: false, statusMs: nil, isSessionTitle: true, isAgent: false)
        }

        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        /// The space name, the row's title, the folder (Herdr's and the program's own) and the terminal's name.
        func matches(_ r: InboxRow, _ t: Terminal) -> Bool {
            guard !q.isEmpty else { return true }
            let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
            let fields = [r.spaceName, r.title, t.title, Self.cwdName(t.cwd), Self.cwdName(t.foreground?.cwd ?? ""), t.name ?? ""]
            return fields.contains { $0.range(of: q, options: options) != nil }
        }
        func rows(_ ts: [Terminal]) -> [InboxRow] { ts.compactMap { t in let r = row(t); return matches(r, t) ? r : nil } }

        // Shells only while searching: the inbox is for agents, but "Jump to a terminal" means any of them.
        let shells: [InboxRow] = q.isEmpty ? [] : terminals.filter { $0.isLive && !$0.isClaudeAgent }
            .compactMap { t in let r = shellRow(t); return matches(r, t) ? r : nil }

        return InboxSections(needsYou: rows(groups.needsYou), working: rows(groups.working), done: rows(groups.done), idle: rows(groups.idle), terminals: shells)
    }

    /// Agents blocked on you: the Inbox tab's badge.
    public static func needsYouCount(_ terminals: [Terminal]) -> Int { terminals.count { $0.isClaudeAgent && $0.status?.phase == .blocked } }

    /// The last path component of a cwd; "" for "/" or an empty path.
    static func cwdName(_ cwd: String) -> String {
        let last = (cwd as NSString).lastPathComponent
        return last == "/" ? "" : last
    }

    /// Idle collapses to three rows plus "Show N more", except when expanded or while searching.
    public static func idleRows(_ idle: [InboxRow], expanded: Bool, searching: Bool) -> (shown: [InboxRow], hidden: Int) {
        guard !expanded, !searching, idle.count > idlePreviewCount else { return (idle, 0) }
        return (Array(idle.prefix(idlePreviewCount)), idle.count - idlePreviewCount)
    }
}

/// What the inbox shows depends on: the terminals, with a titled agent's progress message blanked (it changes on
/// nearly every event and isn't shown; a blocked agent's request is kept), and the layout. Equal inputs mean equal sections.
public struct InboxInputs: Equatable, Sendable {
    public var terminals: [Terminal]
    public var layout: HerdrLayout
    public init(terminals: [Terminal], layout: HerdrLayout) { self.terminals = terminals; self.layout = layout }
}

extension Inbox {
    public static func inputs(terminals: [Terminal], layout: HerdrLayout) -> InboxInputs {
        InboxInputs(terminals: terminals.map { t in
            var t = t
            // A blocked agent's message is its request, which the row shows.
            if !t.title.isEmpty, t.status?.phase != .blocked { t.status?.msg = nil }
            return t
        }, layout: layout)
    }

    public static func sections(_ inputs: InboxInputs, query: String = "") -> InboxSections {
        sections(terminals: inputs.terminals, layout: inputs.layout, query: query)
    }
}
