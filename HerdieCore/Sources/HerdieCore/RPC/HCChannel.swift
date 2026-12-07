/// One `hc connect` stream: JSON lines in, JSON lines out.
public protocol HCChannel: Sendable {
    var lines: AsyncThrowingStream<String, Error> { get }
    func send(_ line: String) async throws
    func close() async
}

/// Opens `hc connect` channels on one underlying session (one SSH connection, or local processes).
public protocol HCChannelOpener: Sendable {
    func openChannel() async throws -> any HCChannel
    func shutdown() async
}

public struct RPCNotification: Sendable, Equatable {
    public let method: String
    public let params: JSONValue

    public init(method: String, params: JSONValue) {
        self.method = method
        self.params = params
    }
}
