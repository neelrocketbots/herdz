#if os(macOS)
import Foundation

/// Runs `hc connect` locally through a login shell. For integration tests and Mac tooling.
public final class ProcessHCChannel: HCChannel, @unchecked Sendable {
    public let lines: AsyncThrowingStream<String, Error>
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()

    public init(command: String = "exec hc connect") throws {
        let (stream, continuation) = AsyncThrowingStream<String, Error>.makeStream()
        lines = stream
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", command]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let buffer = LockedLineBuffer()
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                continuation.finish()
                return
            }
            for line in buffer.append(data) { continuation.yield(line) }
        }
        try process.run()
    }

    public func send(_ line: String) async throws {
        try input.fileHandleForWriting.write(contentsOf: Data((line + "\n").utf8))
    }

    public func close() async {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }
}

public struct ProcessHCOpener: HCChannelOpener {
    public init() {}
    public func openChannel() async throws -> any HCChannel { try ProcessHCChannel() }
    public func shutdown() async {}
}

final class LockedLineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = LineBuffer()
    func append(_ data: Data) -> [String] { lock.withLock { buffer.append(data) } }
}
#endif
