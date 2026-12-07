import Testing
@testable import HerdleCore

@Test func encodesRequestLine() throws {
    let line = try RPCRequest.line(id: 3, method: "file.read", params: ["path": .string("/a")])
    #expect(line == #"{"id":3,"jsonrpc":"2.0","method":"file.read","params":{"path":"/a"}}"#)
}

@Test func parsesResponse() throws {
    let m = try RPCMessage(line: #"{"id":2,"jsonrpc":"2.0","result":{"seq":1431,"terminals":[]}}"#)
    #expect(m == .response(id: 2, result: .object(["seq": .int(1431), "terminals": .array([])])))
}

@Test func parsesRecordedErrorWithKind() throws {
    let line = #"{"error":{"code":-32000,"data":{"hint":"check the path, or hc exec ls","kind":"not_found"},"message":"no file /x"},"id":4,"jsonrpc":"2.0"}"#
    let m = try RPCMessage(line: line)
    #expect(m == .error(id: 4, .rpc(code: -32000, message: "no file /x", kind: "not_found", hint: "check the path, or hc exec ls")))
    if case .error(_, let e) = m { #expect(e.kind == "not_found") }
}

@Test func parsesNotification() throws {
    let m = try RPCMessage(line: #"{"jsonrpc":"2.0","method":"heartbeat","params":{"seq":1435}}"#)
    #expect(m == .notification(method: "heartbeat", params: .object(["seq": .int(1435)])))
}

@Test func rejectsGarbage() {
    #expect(throws: (any Error).self) { try RPCMessage(line: "not json") }
    #expect(throws: HCError.self) { try RPCMessage(line: #"{"jsonrpc":"2.0"}"#) }
}
