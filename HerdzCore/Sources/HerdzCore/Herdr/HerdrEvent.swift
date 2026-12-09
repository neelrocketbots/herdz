public struct HerdrEvent: Sendable, Equatable {
    public let type: String
    public let terminal: String?
    public let seq: UInt64
    public let data: [String: JSONValue]

    public init(type: String, terminal: String?, seq: UInt64, data: [String: JSONValue]) {
        self.type = type; self.terminal = terminal; self.seq = seq; self.data = data
    }

    /// `params` of an `event` notification.
    public init?(params: JSONValue) {
        guard let type = params["type"]?.stringValue, let rawSeq = params["seq"]?.int64Value, let seq = UInt64(exactly: rawSeq) else { return nil }
        self.init(type: type, terminal: params["terminal"]?.stringValue, seq: seq, data: params["data"]?.objectValue ?? [:])
    }
}
