import Foundation

/// Runs a shell line on the Mac. `machine.exec` runs `line` with `sh -c`.
public protocol CommandRunner: Sendable {
    func run(_ line: String, timeout: Int) async throws -> ExecResult
}

public struct HCCommandRunner: CommandRunner {
    let client: HCClient
    public init(client: HCClient) { self.client = client }

    public func run(_ line: String, timeout: Int) async throws -> ExecResult {
        try await client.call("machine.exec", ["line": .string(line), "timeout": .int(Int64(timeout))], as: ExecResult.self)
    }
}

/// Why a file can't be shown, in words for the preview.
public enum FileFetchError: Error, Equatable, Sendable {
    case notFound, notAFile, notText, tooLarge(bytes: Int), changed, failed(String)

    public var message: String {
        switch self {
        case .notFound: "File not found."
        case .notAFile: "This isn't a file."
        case .notText: "Can't preview this file."
        case .tooLarge: "Too large to preview."
        case .changed: "The file changed while loading. Try again."
        case .failed(let detail): detail
        }
    }

    /// hc's `file.read` errors in these terms.
    public static func from(_ error: Error) -> Error {
        if error is CancellationError || error is FileFetchError { return error }
        if let action = error as? ActionError { return FileFetchError.failed(action.message) }
        guard let hc = error as? HCError else { return FileFetchError.failed(String(describing: error)) }
        switch hc.kind {
        case "not_found": return FileFetchError.notFound
        case "not_text": return FileFetchError.notText
        case "invalid_params": return FileFetchError.notAFile    // also hc's answer for a folder
        default:
            if case .rpc(_, let message, _, _) = hc { return FileFetchError.failed(message) }
            return FileFetchError.failed("Herdr can't reach this file right now.")
        }
    }
}

/// Fetches a binary file (an image) through `machine.exec`, since `file.read` is text only.
/// hc returns stdout as base64 and cuts it at 8 MiB, so the file is read raw in 4 MiB chunks with `dd`.
public struct ImageFetcher: Sendable {
    public static let maxBytes = 10 * 1024 * 1024
    public static let chunkBytes = 4 * 1024 * 1024

    let runner: any CommandRunner
    public init(runner: any CommandRunner) { self.runner = runner }

    /// The size check: exit 3 = missing, 4 = not a regular file, else `stat` prints the size (macOS `stat`).
    static func sizeLine(_ path: String) -> String {
        let q = ShellQuote.single(path)
        return "[ -e \(q) ] || exit 3; [ -f \(q) ] || exit 4; stat -L -f%z \(q)"
    }

    static func chunkLine(_ path: String, index: Int) -> String {
        "dd if=\(ShellQuote.single(path)) bs=\(chunkBytes) skip=\(index) count=1 2>/dev/null"
    }

    public func size(of path: String) async throws -> Int {
        let r = try await runner.run(Self.sizeLine(path), timeout: 15)
        switch r.code {
        case 0:
            guard let n = Int(r.stdoutText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                throw FileFetchError.failed("Couldn't read the file size.")
            }
            return n
        case 3: throw FileFetchError.notFound
        case 4: throw FileFetchError.notAFile
        default: throw FileFetchError.failed(Self.detail(r, fallback: "Couldn't read the file size."))
        }
    }

    public func fetch(_ path: String) async throws -> Data {
        let size = try await size(of: path)
        guard size <= Self.maxBytes else { throw FileFetchError.tooLarge(bytes: size) }
        var data = Data(capacity: size)
        var index = 0
        while data.count < size {
            let r = try await runner.run(Self.chunkLine(path, index: index), timeout: 60)
            guard r.code == 0, r.timedOut == false, r.truncated != true, let bytes = r.stdoutData else {
                throw FileFetchError.failed(Self.detail(r, fallback: "Couldn't read the file."))
            }
            if bytes.isEmpty { break }
            data.append(bytes)
            index += 1
        }
        guard data.count == size else { throw FileFetchError.changed }
        return data
    }

    private static func detail(_ r: ExecResult, fallback: String) -> String {
        let err = r.stderrText.trimmingCharacters(in: .whitespacesAndNewlines)
        return err.isEmpty ? fallback : err
    }
}
