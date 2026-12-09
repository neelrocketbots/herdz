import Foundation

/// One hc call. Built by `TerminalCalls` so tests can check the exact arguments.
public struct RPCCall: Equatable, Sendable {
    public var method: String
    public var params: [String: JSONValue]
    public init(_ method: String, _ params: [String: JSONValue]) { self.method = method; self.params = params }
}

/// Keys the key bars can press. `classic` is the Terminal screen's original nine.
public enum TerminalKey: String, CaseIterable, Sendable {
    case esc, ctrlC, tab, shiftTab, left, up, down, right, enter
    case home, end, pageUp, pageDown, backspace
    case ctrlR, ctrlO, ctrlT, ctrlU, ctrlD, ctrlL, ctrlZ
    case one, two, three

    public static let classic: [TerminalKey] = [.esc, .ctrlC, .tab, .shiftTab, .left, .up, .down, .right, .enter]

    /// hc's key names. Verified live: shift+tab sends ESC[Z, left ESC[D, right ESC[C. The rest: Task 0 of plan 4.
    public var hcName: String {
        switch self {
        case .ctrlC: "ctrl+c"
        case .shiftTab: "shift+tab"
        case .pageUp: "pageup"
        case .pageDown: "pagedown"
        case .ctrlR: "ctrl+r"
        case .ctrlO: "ctrl+o"
        case .ctrlT: "ctrl+t"
        case .ctrlU: "ctrl+u"
        case .ctrlD: "ctrl+d"
        case .ctrlL: "ctrl+l"
        case .ctrlZ: "ctrl+z"
        case .one: "1"
        case .two: "2"
        case .three: "3"
        default: rawValue
        }
    }
}

/// A new shell (the Mac's own shell) in `cwd`, labelled into a space and tab.
public struct NewTerminal: Equatable, Sendable {
    public var cwd: String
    public var spaceID: String
    public var tabID: String
    public init(cwd: String, spaceID: String, tabID: String) { self.cwd = cwd; self.spaceID = spaceID; self.tabID = tabID }
}

/// What `terminal.keys` reports: the status state when it pressed (nil: no agent status) and the turn.
/// Blocked means the keys went to a prompt.
public struct KeysOutcome: Equatable, Sendable {
    public var state: String?
    public var turn: UInt64?
    public init(state: String? = nil, turn: UInt64? = nil) { self.state = state; self.turn = turn }
    public init(result r: JSONValue) {
        state = r["status"]?.stringValue
        turn = r["turn"]?.int64Value.flatMap { $0 >= 0 ? UInt64($0) : nil }
    }
    public var isBlocked: Bool { state.map { AgentStatus(state: $0).phase == .blocked } ?? false }
}

public enum TerminalCalls {
    /// History lines above the screen for the Terminal screen. Cards read the screen only.
    public static let screenHistory = 200

    /// Labels Herdr derives by itself; a restarted terminal starts without them.
    static let derivedLabels: Set<String> = ["herdr.seen", "where"]

    public static func read(_ terminal: String, history: Int = 0) -> RPCCall {
        RPCCall("terminal.read", ["terminal": .string(terminal), "lines": .int(Int64(max(0, history)))])
    }

    public static func send(_ terminal: String, text: String) -> RPCCall {
        RPCCall("terminal.send", ["terminal": .string(terminal), "text": .string(text)])
    }

    /// Any hc key names (`ctrl+u`, `ctrl+enter`, …), not just the key bar's.
    public static func keys(_ terminal: String, names: [String]) -> RPCCall {
        RPCCall("terminal.keys", ["terminal": .string(terminal), "keys": .array(names.map(JSONValue.string))])
    }

    /// Writes bytes beside the terminal on its machine; types nothing.
    public static func put(_ terminal: String, name: String, data: Data) -> RPCCall {
        RPCCall("terminal.put", ["terminal": .string(terminal), "name": .string(name), "data": .string(data.base64EncodedString())])
    }

    public static func interrupt(_ terminal: String) -> RPCCall { RPCCall("terminal.interrupt", ["terminal": .string(terminal)]) }

    public static func get(_ terminal: String) -> RPCCall { RPCCall("terminal.get", ["terminal": .string(terminal)]) }
    public static func kill(_ terminal: String) -> RPCCall { RPCCall("terminal.kill", ["terminal": .string(terminal)]) }
    public static func remove(_ terminal: String) -> RPCCall { RPCCall("terminal.rm", ["terminal": .string(terminal)]) }

    /// Sets the shared `herdr.seen` to the current turn. Nil when it already says this turn or a later one:
    /// the phone never lowers what the Mac wrote.
    public static func markSeen(_ terminal: Terminal) -> RPCCall? {
        if terminal.turn <= (terminal.seenTurn ?? 0) { return nil }
        return RPCCall("terminal.label", [
            "terminal": .string(terminal.address),
            "labels": .object(["herdr.seen": .string(String(terminal.turn))]),
        ])
    }

    /// No argv: the Mac's own shell, as a new desktop pane gets.
    public static func run(_ request: NewTerminal) -> RPCCall {
        RPCCall("terminal.run", [
            "cwd": .string(request.cwd),
            "labels": .object(["herdr.space": .string(request.spaceID), "herdr.tab": .string(request.tabID)]),
            "no_parent": .bool(true),
        ])
    }

    /// The same argv, cwd, labels and name, so it comes back in its tab (spec: Shell pane card → Restart).
    public static func restart(_ terminal: Terminal) -> RPCCall {
        var params: [String: JSONValue] = [
            "cwd": .string(terminal.cwd),
            "labels": .object(terminal.labels.filter { !derivedLabels.contains($0.key) }.mapValues(JSONValue.string)),
            "no_parent": .bool(true),
        ]
        // No argv: hc starts the Mac's own shell.
        if !terminal.argv.isEmpty { params["argv"] = .array(terminal.argv.map(JSONValue.string)) }
        if let name = terminal.name, !name.isEmpty { params["name"] = .string(name) }
        return RPCCall("terminal.run", params)
    }
}

/// A restart that got as far as starting the new terminal, then failed. The new terminal is running
/// at `newAddress`; the old one may still be there too.
public enum RestartError: Error, Equatable, Sendable {
    case partial(newAddress: String, underlying: ActionError)
}

extension ActionError {
    /// The same failures in words for shells (cards and the Terminal screen), not agents.
    public var terminalMessage: String {
        switch self {
        case .finished: "This terminal has exited."
        case .notFound: "This terminal is gone."
        case .unavailable: "Herdr can't reach this terminal right now."
        default: message
        }
    }
}

/// What the Space and Terminal screens can do to a terminal. Views reach these through `TerminalDeps`, never hc.
public struct TerminalActions: Sendable {
    let client: HCClient
    public init(client: HCClient) { self.client = client }

    private func perform(_ call: RPCCall) async throws -> JSONValue {
        do { return try await client.call(call.method, call.params) } catch { throw ActionError.from(error) }
    }

    public func screen(_ terminal: String, history: Int = 0) async throws -> String {
        try await perform(TerminalCalls.read(terminal, history: history))["text"]?.stringValue ?? ""
    }

    public func send(_ terminal: String, text: String) async throws {
        _ = try await perform(TerminalCalls.send(terminal, text: text))
    }

    @discardableResult
    public func keys(_ terminal: String, names: [String]) async throws -> KeysOutcome {
        KeysOutcome(result: try await perform(TerminalCalls.keys(terminal, names: names)))
    }

    /// Writes bytes beside the terminal on the Mac (hc removes them with the terminal). Returns the file's path there.
    public func put(_ terminal: String, name: String, data: Data) async throws -> String {
        let r = try await perform(TerminalCalls.put(terminal, name: name, data: data))
        guard let path = r["path"]?.stringValue, !path.isEmpty else { throw ActionError.other(ActionError.genericMessage) }
        return path
    }

    /// The live status (`terminal.get`), not the store's possibly lagging copy.
    public func status(_ terminal: String) async throws -> LiveStatus {
        LiveStatus(terminal: try await perform(TerminalCalls.get(terminal)))
    }

    /// `stopped`, `exited`, `still_working` or `unknown`.
    public func interrupt(_ terminal: String) async throws -> String {
        try await perform(TerminalCalls.interrupt(terminal))["outcome"]?.stringValue ?? "unknown"
    }

    public func markSeen(_ terminal: Terminal) async throws {
        if let call = TerminalCalls.markSeen(terminal) { _ = try await perform(call) }
    }

    /// Ends the program, then removes the terminal so its pane closes on the Mac.
    /// Already gone counts as closed; already finished still gets removed.
    public func close(_ terminal: String) async throws {
        do { _ = try await perform(TerminalCalls.kill(terminal)) }
        catch ActionError.notFound { return }
        catch ActionError.finished {}
        do { _ = try await perform(TerminalCalls.remove(terminal)) }
        catch ActionError.notFound {}
    }

    @discardableResult
    public func newTerminal(_ request: NewTerminal) async throws -> String {
        let started = try await perform(TerminalCalls.run(request))
        guard let address = started["address"]?.stringValue else { throw ActionError.other(ActionError.genericMessage) }
        return address
    }

    /// Kill, start the same command with the same cwd and labels, run `beforeRemovingOld` with the new
    /// address (the doc recipe swaps the pane's terminal there), then remove the old terminal.
    /// If the new one fails to start, the old (finished) terminal is left for the user to see.
    @discardableResult
    public func restart(_ terminal: Terminal, beforeRemovingOld: @Sendable (String) async throws -> Void = { _ in }) async throws -> String {
        do { _ = try await perform(TerminalCalls.kill(terminal.address)) } catch ActionError.finished {}
        let started = try await perform(TerminalCalls.restart(terminal))
        guard let address = started["address"]?.stringValue else { throw ActionError.other(ActionError.genericMessage) }
        do {
            try await beforeRemovingOld(address)
            do { _ = try await perform(TerminalCalls.remove(terminal.address)) } catch ActionError.notFound {}
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let underlying = (ActionError.from(error) as? ActionError) ?? .other(ActionError.genericMessage)
            throw RestartError.partial(newAddress: address, underlying: underlying)
        }
        return address
    }
}
