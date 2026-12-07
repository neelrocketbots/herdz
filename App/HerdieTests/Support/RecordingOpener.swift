import Foundation
import Synchronization
@testable import HerdieCore

/// A Mac's hc that connects at once (hello, subscribe, an empty layout) and records every method called on it.
/// Anything else is answered with an empty result.
final class RecordingOpener: HCChannelOpener {
    let log = MethodLog()

    func openChannel() async throws -> any HCChannel { RecordingChannel(log: log) }
    func shutdown() async {}

    /// Methods past session setup (what a chat or terminal screen sent).
    var actions: [String] {
        let setup: Set<String> = ["hello", "events.subscribe", "doc.get", "machine.exec"]
        return log.all.filter { !setup.contains($0) }
    }
}

/// Strings in order, from any thread (methods called, hosts connected to).
final class MethodLog: Sendable {
    private let methods = Mutex<[String]>([])
    func append(_ m: String) { methods.withLock { $0.append(m) } }
    var all: [String] { methods.withLock { $0 } }
}

private final class RecordingChannel: HCChannel {
    let lines: AsyncThrowingStream<String, Error>
    private let continuation: AsyncThrowingStream<String, Error>.Continuation
    private let log: MethodLog

    init(log: MethodLog) {
        (lines, continuation) = AsyncThrowingStream.makeStream()
        self.log = log
    }

    func send(_ line: String) async throws {
        guard let req = try? JSONValue(parsing: line), let id = req["id"], let method = req["method"]?.stringValue else { return }
        log.append(method)
        let result: JSONValue = switch method {
        case "hello": .object(["version": .string("0.1.23"), "generation": .int(1), "methods": .array([])])
        case "events.subscribe": .object(["seq": .int(1), "terminals": .array([])])
        case "doc.get": .object(["value": .null, "version": .int(0)])
        case "machine.exec": .object(["code": .int(0), "stdout": .string(""), "stderr": .string(""), "timed_out": .bool(false)])
        default: .object([:])
        }
        let answer = try JSONValue.object(["jsonrpc": .string("2.0"), "id": id, "result": result]).serialized()
        continuation.yield(answer)
    }

    func close() async { continuation.finish() }
}
