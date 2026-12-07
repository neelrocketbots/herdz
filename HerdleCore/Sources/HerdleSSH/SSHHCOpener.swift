import Citadel
import Foundation
import HerdleCore
import NIOCore

public struct SSHTarget: Codable, Sendable, Equatable {
    public var host: String
    public var port: Int
    public var username: String
    public init(host: String, port: Int = 22, username: String) {
        self.host = host; self.port = port; self.username = username
    }
}

/// One SSH session; each openChannel() is a new exec channel running `hc connect`.
public final class SSHHCOpener: HCChannelOpener, @unchecked Sendable {
    /// POSIX, run under /bin/sh (the login shell may be fish). Asks the login shell where hc is, so a
    /// PATH set in the user's profile counts; falls back to the default install path. Exits 127 when
    /// neither exists (macOS sh's `exec` of a missing file exits 126), which maps to "Herdr not found on Mac.".
    /// `tail` drops anything a profile prints before the path.
    static let hcScript = """
        hc=$("$SHELL" -lc 'command -v hc' 2>/dev/null | tail -n 1); \
        case "$hc" in /*) ;; *) hc="$HOME/.local/bin/hc" ;; esac; \
        [ -x "$hc" ] || { echo "hc: not found" >&2; exit 127; }; \
        exec "$hc" connect
        """
    public static let hcCommand = ShellQuote.sh(hcScript)

    private let client: SSHClient

    init(client: SSHClient) { self.client = client }

    /// Bounded by `connectTimeout` (TCP connect and, in Citadel, the whole handshake + auth).
    public static func connect(
        target: SSHTarget,
        auth: SSHAuthenticationMethod,
        pinnedHostKey: String?,
        onHostKey: @escaping @Sendable (String) -> Void
    ) async throws -> SSHHCOpener {
        let client = try await SSHClient.connect(
            host: target.host,
            port: target.port,
            authenticationMethod: auth,
            hostKeyValidator: .custom(PinningValidator(pinned: pinnedHostKey, onSeen: onHostKey)),
            reconnect: .never,
            connectTimeout: .seconds(10)
        )
        return SSHHCOpener(client: client)
    }

    public func openChannel() async throws -> any HCChannel {
        try await SSHExecChannel.open(client: client, command: Self.hcCommand)
    }

    public func shutdown() async { try? await client.close() }
}

/// Holds a non-Sendable Citadel value across a task boundary.
/// Safe here: SSHClient and TTYStdinWriter only hop onto their NIO event loop internally.
struct UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

final class SSHExecChannel: HCChannel, Sendable {
    /// How long `open` waits for the server to start the exec channel.
    static let openTimeout: Duration = .seconds(10)
    /// stderr kept for error messages; older bytes are dropped.
    static let stderrLimit = 4096

    let lines: AsyncThrowingStream<String, Error>
    private let writer: SerializedWriter
    private let task: Task<Void, Never>

    private init(lines: AsyncThrowingStream<String, Error>, writer: SerializedWriter, task: Task<Void, Never>) {
        self.lines = lines; self.writer = writer; self.task = task
    }

    static func open(client: SSHClient, command: String, timeout: Duration = openTimeout) async throws -> SSHExecChannel {
        let client = UncheckedBox(client)
        let (lines, linesOut) = AsyncThrowingStream<String, Error>.makeStream()
        let (ready, readyOut) = AsyncStream<UncheckedBox<TTYStdinWriter>>.makeStream()
        let task = Task {
            var stderr = ""
            var started = false
            var outcome: Error?
            do {
                try await client.value.withExec(command) { inbound, outbound in
                    started = true
                    readyOut.yield(UncheckedBox(outbound))
                    readyOut.finish()
                    var buffer = LineBuffer()
                    // Catch here, not outside: withExec's own close() of an already-closed channel
                    // would otherwise replace CommandFailed (exit 127 → hcNotFound) with alreadyClosed.
                    do {
                        // Ends on remote EOF/exit, or returns nil when close() cancels this task;
                        // withExec then closes the SSH channel.
                        for try await chunk in inbound {
                            switch chunk {
                            case .stdout(let bytes):
                                for line in buffer.append(bytes.readableBytesView) { linesOut.yield(line) }
                            case .stderr(let bytes):
                                stderr += String(buffer: bytes)
                                if stderr.utf8.count > stderrLimit { stderr = String(stderr.suffix(stderrLimit)) }
                            }
                        }
                    } catch {
                        outcome = error
                    }
                }
            } catch {
                // Before start: the exec request failed. After start: only withExec's close() can throw.
                if !started { outcome = error }
            }
            readyOut.finish()
            switch outcome {
            case let failed as SSHClient.CommandFailed:
                linesOut.finish(throwing: HCError.exited(code: failed.exitCode, stderr: stderr))
            case let error?:
                linesOut.finish(throwing: error)
            case nil:
                linesOut.finish(throwing: HCError.closed(detail: stderr.isEmpty ? "channel closed" : stderr))
            }
        }
        let box = try await awaitStart(ready: ready, lines: lines, exec: task, timeout: timeout)
        let writer = SerializedWriter { try await box.value.write($0) }
        return SSHExecChannel(lines: lines, writer: writer, task: task)
    }

    /// Waits (bounded) for the exec channel to start. Every exit except success cancels `exec`:
    /// a cancelled caller, a failed exec, or a timeout. Otherwise a late-starting `hc connect`
    /// would run with nothing holding a handle to close it.
    static func awaitStart<Writer: Sendable>(
        ready: AsyncStream<Writer>,
        lines: AsyncThrowingStream<String, Error>,
        exec: Task<Void, Never>,
        timeout: Duration
    ) async throws -> Writer {
        var started = false
        defer { if !started { exec.cancel() } }
        let first = await firstElement(of: ready, timeout: timeout)
        // A cancelled caller makes both racers end early; whatever they returned, give up.
        if case .value = first {} else if Task.isCancelled {
            throw HCError.closed(detail: "opening the exec channel was cancelled")
        }
        switch first {
        case .value(let writer):
            started = true
            return writer
        case .ended:
            // The exec never started; surface the stream's error.
            for try await _ in lines {}
            throw HCError.closed(detail: "exec channel failed to open")
        case .timedOut:
            throw HCError.closed(detail: "exec channel did not start within \(timeout)")
        }
    }

    func send(_ line: String) async throws {
        try await writer.write(ByteBuffer(string: line + "\n"))
    }

    /// How long close() waits for the SSH channel to close.
    static let closeTimeout: Duration = .seconds(2)

    /// Cancelling the task ends the inbound loop; Citadel's withExec then closes the SSH channel.
    /// Waits for that, but at most `closeTimeout`: the close needs the peer's CHANNEL_CLOSE, which
    /// never comes on a half-open link. Shutting down the SSH client then finishes it.
    func close() async {
        writer.finish()
        task.cancel()
        _ = await waitBounded(for: task, timeout: Self.closeTimeout)
    }
}

/// Funnels writes through one task so concurrent `send`s never interleave on the channel.
/// Each write completes (or fails) before the next one starts, in arrival order.
final class SerializedWriter: Sendable {
    private typealias Job = (bytes: ByteBuffer, done: CheckedContinuation<Void, Error>)
    private let jobs: AsyncStream<Job>.Continuation

    init(write: @escaping @Sendable (ByteBuffer) async throws -> Void) {
        let (stream, jobs) = AsyncStream<Job>.makeStream()
        self.jobs = jobs
        Task {
            for await job in stream {
                do {
                    try await write(job.bytes)
                    job.done.resume()
                } catch {
                    job.done.resume(throwing: error)
                }
            }
        }
    }

    func write(_ bytes: ByteBuffer) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            if case .terminated = jobs.yield((bytes, done)) {
                done.resume(throwing: HCError.closed(detail: "channel closed"))
            }
        }
    }

    /// Rejects new writes; already-queued writes still run (and fail fast once the channel is closed).
    func finish() { jobs.finish() }
}

enum FirstElement<Element: Sendable>: Sendable {
    case value(Element)
    case ended
    case timedOut
}

extension FirstElement: Equatable where Element: Equatable {}

/// The stream's first element, `.ended` if it finishes empty, or `.timedOut` after `timeout`.
func firstElement<Element: Sendable>(of stream: AsyncStream<Element>, timeout: Duration) async -> FirstElement<Element> {
    await withTaskGroup(of: FirstElement<Element>.self) { group in
        group.addTask {
            for await element in stream { return .value(element) }
            return .ended
        }
        group.addTask {
            try? await Task.sleep(for: timeout)
            return .timedOut
        }
        let first = await group.next() ?? .timedOut
        group.cancelAll()
        return first
    }
}

/// Waits for `task` to end, at most `timeout`. True if it ended in time.
func waitBounded(for task: Task<Void, Never>, timeout: Duration) async -> Bool {
    let (done, finished) = AsyncStream<Void>.makeStream()
    Task {
        await task.value
        finished.finish()
    }
    if case .ended = await firstElement(of: done, timeout: timeout) { return true }
    return false
}
