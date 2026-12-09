import Foundation

/// A Bash command Claude started with `run_in_background`.
public struct BackgroundCommand: Equatable, Sendable, Identifiable {
    public enum State: Equatable, Sendable {
        case running, done, stopped
        case failed(exitCode: Int?)
    }

    /// Claude's task ID, as in "Command running in background with ID: …".
    public var id: String
    public var toolUseID: String
    /// The call's description, else its command.
    public var label: String
    public var command: String
    public var outputPath: String?
    public var state: State

    public init(id: String, toolUseID: String, label: String, command: String, outputPath: String?, state: State) {
        self.id = id; self.toolUseID = toolUseID; self.label = label; self.command = command
        self.outputPath = outputPath; self.state = state
    }

    public var isRunning: Bool { state == .running }
}

/// Background commands read from the transcript: started by a Bash result, ended by a task notice or a `TaskStop`.
public enum BackgroundCommands {
    /// Running first, then finished; newest first within each.
    public static func derive(_ items: [ChatItem]) -> [BackgroundCommand] {
        var tasks: [BackgroundCommand] = []
        var index: [String: Int] = [:]
        for item in items {
            switch item {
            case .tool(let call) where call.name == "Bash":
                guard let result = call.result, !result.isError, let taskID = started(result.text) else { continue }
                let command = call.input["command"]?.stringValue ?? ""
                let description = call.input["description"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
                index[taskID] = tasks.count
                tasks.append(BackgroundCommand(id: taskID, toolUseID: call.id, label: description ?? command, command: command,
                                            outputPath: outputPath(result.text), state: .running))
            case .tool(let call) where call.name == "TaskStop":
                if let taskID = call.input["task_id"]?.stringValue, let i = index[taskID], tasks[i].isRunning {
                    tasks[i].state = .stopped
                }
            case .notice(_, let title, _, let taskID?):
                if let i = index[taskID] { tasks[i].state = state(fromNotice: title) }
            default: continue
            }
        }
        let newest = Array(tasks.reversed())
        return newest.filter(\.isRunning) + newest.filter { !$0.isRunning }
    }

    /// Tool calls whose background command is still going: their rows show as running.
    public static func runningToolIDs(_ items: [ChatItem]) -> Set<String> {
        Set(derive(items).filter(\.isRunning).map(\.toolUseID))
    }

    /// `run_in_background`, and a foreground command Claude Code moved there (timeout, or a message arriving).
    private static let startPrefixes = ["Command running in background with ID: ", "moved to the background (ID: "]

    static func started(_ text: String) -> String? {
        guard let start = startPrefixes.lazy.compactMap({ text.range(of: $0) }).first,
              text.hasPrefix("Command") else { return nil }
        let id = text[start.upperBound...].prefix { !$0.isWhitespace && $0 != "." && $0 != "," && $0 != ")" }
        return id.isEmpty ? nil : String(id)
    }

    static func outputPath(_ text: String) -> String? {
        guard let start = text.range(of: "Output is being written to: ") else { return nil }
        var path = text[start.upperBound...].prefix { $0 != "\n" && $0 != " " }
        if path.hasSuffix(".") { path = path.dropLast() }
        return path.isEmpty ? nil : String(path)
    }

    /// Reads the titles `HarnessTags` gives task notices: "X · failed (exit N)", "X · stopped", else done.
    static func state(fromNotice title: String) -> BackgroundCommand.State {
        if let r = title.range(of: " · failed", options: .backwards) {
            let code = title[r.upperBound...].split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) }
            return .failed(exitCode: code)
        }
        return title.hasSuffix(" · stopped") ? .stopped : .done
    }
}
