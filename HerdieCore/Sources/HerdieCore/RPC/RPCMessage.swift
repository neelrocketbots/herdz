import Foundation

public enum HCError: Error, Equatable, Sendable {
    /// The channel ended or was closed. `detail` carries stderr or the cause.
    case closed(detail: String)
    /// The remote command exited (e.g. 127 when `hc` is missing).
    case exited(code: Int, stderr: String)
    /// hc answered with a JSON-RPC error. `kind` is hc's stable `data.kind`.
    case rpc(code: Int, message: String, kind: String?, hint: String?)
    case malformed(String)

    public var kind: String? {
        if case .rpc(_, _, let kind, _) = self { return kind }
        return nil
    }
}

public enum RPCRequest {
    public static func line(id: Int, method: String, params: [String: JSONValue]) throws -> String {
        try JSONValue.object([
            "jsonrpc": .string("2.0"),
            "id": .int(Int64(id)),
            "method": .string(method),
            "params": .object(params),
        ]).serialized()
    }
}

public enum RPCMessage: Sendable, Equatable {
    case response(id: Int, result: JSONValue)
    case error(id: Int?, HCError)
    case notification(method: String, params: JSONValue)

    public init(line: String) throws {
        let v = try JSONValue(parsing: line)
        if let method = v["method"]?.stringValue {
            self = .notification(method: method, params: v["params"] ?? .null)
            return
        }
        let id = v["id"]?.int64Value.map { Int($0) }
        if let e = v["error"] {
            self = .error(id: id, .rpc(
                code: Int(e["code"]?.int64Value ?? 0),
                message: e["message"]?.stringValue ?? "",
                kind: e["data"]?["kind"]?.stringValue,
                hint: e["data"]?["hint"]?.stringValue
            ))
            return
        }
        guard let id else { throw HCError.malformed(line) }
        self = .response(id: id, result: v["result"] ?? .null)
    }
}
