import Foundation
@testable import HerdieCore

/// In-memory channel. `responder` sees each request and may return a line to deliver back.
final class FakeChannel: HCChannel, @unchecked Sendable {
    let lines: AsyncThrowingStream<String, Error>
    private let continuation: AsyncThrowingStream<String, Error>.Continuation
    private let lock = NSLock()
    private var _sent: [String] = []
    private var _closed = false
    private var _hangOnClose = false
    private let responder: (@Sendable (JSONValue) -> String?)?

    init(responder: (@Sendable (JSONValue) -> String?)? = nil) {
        (lines, continuation) = AsyncThrowingStream.makeStream()
        self.responder = responder
    }

    func send(_ line: String) async throws {
        lock.withLock { _sent.append(line) }
        if let responder, let request = try? JSONValue(parsing: line), let answer = responder(request) {
            continuation.yield(answer)
        }
    }

    /// While true, close() blocks (after marking itself closed), like a close on a dead SSH link.
    var hangOnClose: Bool {
        get { lock.withLock { _hangOnClose } }
        set { lock.withLock { _hangOnClose = newValue } }
    }

    func close() async {
        lock.withLock { _closed = true }
        while hangOnClose { try? await Task.sleep(for: .milliseconds(1)) }
        continuation.finish()
    }
    var isClosed: Bool { lock.withLock { _closed } }
    func receive(_ line: String) { continuation.yield(line) }
    func end(throwing error: Error? = nil) { continuation.finish(throwing: error) }
    var sent: [String] { lock.withLock { _sent } }

    func waitForSent(count: Int) async throws {
        for _ in 0..<1000 where sent.count < count { try await Task.sleep(for: .milliseconds(1)) }
        if sent.count < count { throw HCError.malformed("timed out waiting for \(count) sent lines") }
    }
}

func reply(_ request: JSONValue, _ result: JSONValue) -> String {
    try! JSONValue.object(["jsonrpc": .string("2.0"), "id": request["id"]!, "result": result]).serialized()
}

func replyError(_ request: JSONValue, kind: String) -> String {
    try! JSONValue.object([
        "jsonrpc": .string("2.0"), "id": request["id"]!,
        "error": .object(["code": .int(-32000), "message": .string(kind), "data": .object(["kind": .string(kind)])]),
    ]).serialized()
}

/// An error with no `data.kind`, like a timeout: the caller can't tell whether the call took effect.
func replyErrorWithoutKind(_ request: JSONValue) -> String {
    try! JSONValue.object([
        "jsonrpc": .string("2.0"), "id": request["id"]!,
        "error": .object(["code": .int(-32000), "message": .string("timed out")]),
    ]).serialized()
}
