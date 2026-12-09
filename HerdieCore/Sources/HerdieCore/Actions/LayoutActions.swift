import Foundation

public enum HerdrIDs {
    /// Herdr's id shape: a prefix and 32 lowercase hex digits ("sp…", "tb…", "p…").
    public static func make(_ prefix: String) -> String {
        prefix + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }
}

public enum DocEditError: Error, Equatable, Sendable { case notAnObject, spaceNotFound, tabNotFound, unsupportedLayout }

/// Pure edits to the `herdr-app` doc. They work on raw JSON, so fields Herdie doesn't model survive the write.
/// The shapes copy what the desktop writes (research/spikes-plan3.md).
public enum HerdrDocEdit {
    public static func addingSpace(_ doc: JSONValue, spaceID: String, folder: String, tabID: String, paneID: String, terminal: String) throws -> JSONValue {
        var root = try object(doc)
        var spaces = root["spaces"]?.arrayValue ?? []
        spaces.append(.object([
            "id": .string(spaceID), "name": .string(""), "folder": .string(folder),
            "tabs": .array([tab(id: tabID, paneID: paneID, terminal: terminal)]),
        ]))
        root["spaces"] = .array(spaces)
        return .object(root)
    }

    public static func addingTab(_ doc: JSONValue, spaceID: String, tabID: String, paneID: String, terminal: String) throws -> JSONValue {
        try editingSpace(doc, spaceID) { space in
            var tabs = space["tabs"]?.arrayValue ?? []
            tabs.append(tab(id: tabID, paneID: paneID, terminal: terminal))
            space["tabs"] = .array(tabs)
        }
    }

    /// Appends a pane at the end of the tab's top split (the desktop's root is always a split).
    public static func addingPane(_ doc: JSONValue, spaceID: String, tabID: String, paneID: String, terminal: String) throws -> JSONValue {
        try editingSpace(doc, spaceID) { space in
            var tabs = space["tabs"]?.arrayValue ?? []
            guard let i = tabs.firstIndex(where: { $0["id"]?.stringValue == tabID }), var tab = tabs[i].objectValue else {
                throw DocEditError.tabNotFound
            }
            guard var root = tab["root"]?.objectValue, let type = root["type"]?.stringValue, type == "row" || type == "column" else {
                throw DocEditError.unsupportedLayout
            }
            var children = root["children"]?.arrayValue ?? []
            children.append(block(paneID: paneID, terminal: terminal))
            root["children"] = .array(children)
            tab["root"] = .object(root)
            tabs[i] = .object(tab)
            space["tabs"] = .array(tabs)
        }
    }

    /// Points every pane showing `old` at `new`, keeping the pane where it is.
    public static func replacingTerminal(_ doc: JSONValue, old: String, new: String) -> JSONValue {
        switch doc {
        case .object(var o):
            if case .object(var content)? = o["content"], content["terminal"]?.stringValue == old {
                content["terminal"] = .string(new)
                o["content"] = .object(content)
            }
            for (key, value) in o where key != "content" {
                o[key] = replacingTerminal(value, old: old, new: new)
            }
            return .object(o)
        case .array(let items):
            return .array(items.map { replacingTerminal($0, old: old, new: new) })
        default:
            return doc
        }
    }

    /// Where a pane sits: its split, its place among the split's children, and its size.
    public struct PaneSpot: Equatable, Sendable {
        public var parentID: String
        public var index: Int
        public var size: JSONValue?
        public init(parentID: String, index: Int, size: JSONValue?) { self.parentID = parentID; self.index = index; self.size = size }
    }

    /// The spot of the pane showing `terminal`, or nil when no pane shows it.
    public static func spot(of terminal: String, in doc: JSONValue) -> PaneSpot? {
        switch doc {
        case .object(let o):
            if let id = o["id"]?.stringValue, let children = o["children"]?.arrayValue,
               let i = children.firstIndex(where: { $0["content"]?["terminal"]?.stringValue == terminal }) {
                return PaneSpot(parentID: id, index: i, size: children[i]["size"])
            }
            for value in o.values { if let found = spot(of: terminal, in: value) { return found } }
            return nil
        case .array(let items):
            for item in items { if let found = spot(of: terminal, in: item) { return found } }
            return nil
        default:
            return nil
        }
    }

    /// Moves the pane showing `terminal` to `spot` (with the spot's size). Unchanged when either is missing.
    public static func placing(_ doc: JSONValue, terminal: String, at spot: PaneSpot) -> JSONValue {
        var block: JSONValue?
        let without = removingBlock(doc, terminal: terminal, into: &block)
        guard var block, containsSplit(without, id: spot.parentID) else { return doc }
        if let size = spot.size, case .object(var b) = block { b["size"] = size; block = .object(b) }
        return inserting(block, into: without, parentID: spot.parentID, at: spot.index)
    }

    private static func removingBlock(_ doc: JSONValue, terminal: String, into found: inout JSONValue?) -> JSONValue {
        switch doc {
        case .object(var o):
            if var children = o["children"]?.arrayValue,
               let i = children.firstIndex(where: { $0["content"]?["terminal"]?.stringValue == terminal }), found == nil {
                found = children.remove(at: i)
                o["children"] = .array(children)
            }
            for (key, value) in o where key != "content" { o[key] = removingBlock(value, terminal: terminal, into: &found) }
            return .object(o)
        case .array(let items):
            return .array(items.map { removingBlock($0, terminal: terminal, into: &found) })
        default:
            return doc
        }
    }

    private static func containsSplit(_ doc: JSONValue, id: String) -> Bool {
        switch doc {
        case .object(let o):
            if o["id"]?.stringValue == id, o["children"] != nil { return true }
            return o.values.contains { containsSplit($0, id: id) }
        case .array(let items): return items.contains { containsSplit($0, id: id) }
        default: return false
        }
    }

    private static func inserting(_ block: JSONValue, into doc: JSONValue, parentID: String, at index: Int) -> JSONValue {
        switch doc {
        case .object(var o):
            if o["id"]?.stringValue == parentID, var children = o["children"]?.arrayValue {
                children.insert(block, at: min(max(index, 0), children.count))
                o["children"] = .array(children)
                return .object(o)
            }
            for (key, value) in o { o[key] = inserting(block, into: value, parentID: parentID, at: index) }
            return .object(o)
        case .array(let items):
            return .array(items.map { inserting(block, into: $0, parentID: parentID, at: index) })
        default:
            return doc
        }
    }

    public static func removingSpace(_ doc: JSONValue, spaceID: String) throws -> JSONValue {
        var root = try object(doc)
        root["spaces"] = .array((root["spaces"]?.arrayValue ?? []).filter { $0["id"]?.stringValue != spaceID })
        return .object(root)
    }

    static func block(paneID: String, terminal: String) -> JSONValue {
        .object([
            "id": .string(paneID), "type": .string("block"),
            "size": .object(["weight": .double(1)]),
            "content": .object(["terminal": .string(terminal)]),
        ])
    }

    static func tab(id: String, paneID: String, terminal: String) -> JSONValue {
        .object([
            "id": .string(id), "name": .string(""),
            "root": .object(["id": .string(id), "type": .string("row"), "children": .array([block(paneID: paneID, terminal: terminal)])]),
        ])
    }

    private static func object(_ doc: JSONValue) throws -> [String: JSONValue] {
        if doc == .null { return [:] }   // never written
        guard let o = doc.objectValue else { throw DocEditError.notAnObject }
        return o
    }

    private static func editingSpace(_ doc: JSONValue, _ spaceID: String, _ edit: (inout [String: JSONValue]) throws -> Void) throws -> JSONValue {
        var root = try object(doc)
        var spaces = root["spaces"]?.arrayValue ?? []
        guard let i = spaces.firstIndex(where: { $0["id"]?.stringValue == spaceID }), var space = spaces[i].objectValue else {
            throw DocEditError.spaceNotFound
        }
        try edit(&space)
        spaces[i] = .object(space)
        root["spaces"] = .array(spaces)
        return .object(root)
    }
}

/// New spaces, tabs and placed terminals, following the recipe the plan 3 spike found (`LayoutCapabilities`).
public struct LayoutActions: Sendable {
    public static let docName = "herdr-app"
    public static let unsupportedMessage = "Herdr can't do this from the phone."
    let client: HCClient
    public init(client: HCClient) { self.client = client }

    private var terminals: TerminalActions { TerminalActions(client: client) }

    public static let conflictMessage = "Your Mac changed the layout. Try again."
    static let goneMessage = "That space or tab is no longer on your Mac."

    /// A failure and whether it is certain the write did not happen. A transport error or timeout is not:
    /// the Mac may have applied the write before the answer was lost.
    struct WriteFailure: Error {
        var error: Error
        var definite: Bool
    }

    /// Reads the doc, applies `edit`, and writes it back only if nobody wrote in between (`doc.set` with the
    /// version read). When the Mac wins that race, reads again and re-applies: at most 3 attempts.
    /// An edit that changes nothing writes nothing.
    public func update(_ edit: (JSONValue) throws -> JSONValue) async throws {
        do { try await write(edit) } catch let failure as WriteFailure { throw failure.error }
    }

    private func write(_ edit: (JSONValue) throws -> JSONValue) async throws {
        for _ in 0..<3 {
            let current: JSONValue
            do { current = try await client.call("doc.get", ["name": .string(Self.docName)]) } catch {
                throw WriteFailure(error: ActionError.from(error), definite: true)   // nothing was written
            }
            let edited: JSONValue
            do { edited = try edit(current["value"] ?? .null) } catch is DocEditError {
                throw WriteFailure(error: ActionError.other(Self.goneMessage), definite: true)
            }
            if edited == (current["value"] ?? .null) { return }
            do {
                _ = try await client.call("doc.set", ["name": .string(Self.docName), "value": edited, "version": current["version"] ?? .int(0)])
                return
            } catch let error as HCError {
                guard case .rpc(_, _, let kind?, _) = error else {
                    throw WriteFailure(error: ActionError.from(error), definite: false)
                }
                // A stale version is `conflict`; any other kind is a final answer.
                guard kind == "conflict" else { throw WriteFailure(error: ActionError.from(error), definite: true) }
            } catch {
                throw WriteFailure(error: ActionError.from(error), definite: false)
            }
        }
        throw WriteFailure(error: ActionError.other(Self.conflictMessage), definite: true)
    }

    @discardableResult
    public func createSpace(folder: String, recipe: LayoutRecipe) async throws -> String {
        guard recipe != .unsupported else { throw ActionError.other(Self.unsupportedMessage) }
        // Checked here so every caller gets it: no shell starts for a folder the Mac lacks.
        guard try await folderExists(folder) else { throw NewSpaceError.noFolder(folder) }
        let spaceID = HerdrIDs.make("sp"), tabID = HerdrIDs.make("tb"), paneID = HerdrIDs.make("p")
        let terminal = try await terminals.newTerminal(NewTerminal(cwd: folder, spaceID: spaceID, tabID: tabID))
        if recipe == .doc {
            try await writeOrCleanUp(terminal) {
                try HerdrDocEdit.addingSpace($0, spaceID: spaceID, folder: folder, tabID: tabID, paneID: paneID, terminal: terminal)
            }
        }
        return spaceID
    }

    @discardableResult
    public func createTab(spaceID: String, folder: String, recipe: LayoutRecipe) async throws -> String {
        guard recipe != .unsupported else { throw ActionError.other(Self.unsupportedMessage) }
        let tabID = HerdrIDs.make("tb"), paneID = HerdrIDs.make("p")
        let terminal = try await terminals.newTerminal(NewTerminal(cwd: folder, spaceID: spaceID, tabID: tabID))
        if recipe == .doc {
            try await writeOrCleanUp(terminal) {
                try HerdrDocEdit.addingTab($0, spaceID: spaceID, tabID: tabID, paneID: paneID, terminal: terminal)
            }
        }
        return tabID
    }

    @discardableResult
    public func newTerminal(_ request: NewTerminal, recipe: LayoutRecipe) async throws -> String {
        guard recipe != .unsupported else { throw ActionError.other(Self.unsupportedMessage) }
        let terminal = try await terminals.newTerminal(request)
        if recipe == .doc {
            let paneID = HerdrIDs.make("p")
            try await writeOrCleanUp(terminal) {
                try HerdrDocEdit.addingPane($0, spaceID: request.spaceID, tabID: request.tabID, paneID: paneID, terminal: terminal)
            }
        }
        return terminal
    }

    /// The pane keeps its place. With the doc recipe its terminal id is swapped before the old terminal is
    /// removed. With labels, Herdr drops the finished pane and appends the new one to the tab, so the old
    /// pane's spot is read first and the new pane is moved back into it once Herdr has placed it. Moving it is
    /// best effort: the restart has worked either way.
    @discardableResult
    public func restart(_ terminal: Terminal, recipe: LayoutRecipe) async throws -> String {
        guard recipe != .unsupported else { throw ActionError.other(Self.unsupportedMessage) }
        let spot: HerdrDocEdit.PaneSpot? = recipe == .labels ? await currentSpot(of: terminal.address) : nil
        let actions = self
        return try await terminals.restart(terminal) { new in
            switch recipe {
            case .doc:
                try await actions.update { HerdrDocEdit.replacingTerminal($0, old: terminal.address, new: new) }
            case .labels:
                guard let spot, await actions.waitForPane(new) else { return }
                try? await actions.update { HerdrDocEdit.placing($0, terminal: new, at: spot) }
            case .unsupported:
                break
            }
        }
    }

    private func currentSpot(of terminal: String) async -> HerdrDocEdit.PaneSpot? {
        guard let doc = try? await client.call("doc.get", ["name": .string(Self.docName)]) else { return nil }
        return HerdrDocEdit.spot(of: terminal, in: doc["value"] ?? .null)
    }

    /// Polls the doc until a pane shows `terminal`: true when one does within `timeout`.
    func waitForPane(_ terminal: String, timeout: Duration = .seconds(3), every interval: Duration = .milliseconds(150)) async -> Bool {
        let end = ContinuousClock.now + timeout
        while ContinuousClock.now < end, !Task.isCancelled {
            if let doc = try? await client.call("doc.get", ["name": .string(Self.docName)]),
               HerdrDocEdit.spot(of: terminal, in: doc["value"] ?? .null) != nil { return true }
            try? await Task.sleep(for: interval)
        }
        return false
    }

    /// Integration-test cleanup only; the app never removes spaces.
    public func removeSpace(_ spaceID: String) async throws {
        try await update { try HerdrDocEdit.removingSpace($0, spaceID: spaceID) }
    }

    public func folderExists(_ path: String) async throws -> Bool {
        do {
            let result = try await client.call("machine.exec", ["argv": .array([.string("test"), .string("-d"), .string(path)])], as: ExecResult.self)
            return result.code == 0
        } catch { throw ActionError.from(error) }
    }

    /// A doc write that fails must not leave a new shell outside every tab. Only a definite failure closes it;
    /// when the outcome is unclear, the doc is read again and the pane is kept if it made it in.
    private func writeOrCleanUp(_ terminal: String, _ edit: (JSONValue) throws -> JSONValue) async throws {
        do { try await write(edit) } catch let failure as WriteFailure {
            if !failure.definite {
                guard let doc = try? await client.call("doc.get", ["name": .string(Self.docName)]) else { throw failure.error }
                if let layout = try? HerdrLayout(doc: doc["value"] ?? .null),
                   layout.spaces.contains(where: { $0.terminalIDs.contains(terminal) }) { return }
            }
            try? await terminals.close(terminal)
            throw failure.error
        }
    }
}
