import Foundation
@testable import HerdieCore

/// What a fake hc answers for one call: a result, or an error with this `kind`.
enum Answer: Sendable { case ok(JSONValue), fail(String), failNoKind }

/// Every call a client made, in order.
final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [(method: String, params: JSONValue)] = []
    func add(_ method: String, _ params: JSONValue) { lock.withLock { calls.append((method, params)) } }
    var methods: [String] { lock.withLock { calls.map(\.method) } }
    func params(_ method: String) -> [JSONValue] { lock.withLock { calls.filter { $0.method == method }.map(\.params) } }
}

/// A started client over a `FakeChannel` that logs each call and replies with `answer(method, params)`.
func recordingClient(_ log: CallLog, _ answer: @escaping @Sendable (String, JSONValue) -> Answer) async -> HCClient {
    let channel = FakeChannel { request in
        let method = request["method"]?.stringValue ?? ""
        let params = request["params"] ?? .object([:])
        log.add(method, params)
        switch answer(method, params) {
        case .ok(let result): return reply(request, result)
        case .fail(let kind): return replyError(request, kind: kind)
        case .failNoKind: return replyErrorWithoutKind(request)
        }
    }
    let client = HCClient(channel: channel)
    await client.start()
    return client
}
