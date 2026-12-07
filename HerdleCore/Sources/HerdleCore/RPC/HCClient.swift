import Foundation

public actor HCClient {
    private let channel: any HCChannel
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var closedError: HCError?
    private var reader: Task<Void, Never>?
    public nonisolated let notifications: AsyncStream<RPCNotification>
    private let notify: AsyncStream<RPCNotification>.Continuation

    public init(channel: any HCChannel) {
        self.channel = channel
        (notifications, notify) = AsyncStream.makeStream(bufferingPolicy: .unbounded)
    }

    public func start() {
        guard reader == nil else { return }
        reader = Task { [channel] in
            do {
                for try await line in channel.lines { await self.handle(line) }
                await self.finish(.closed(detail: "channel ended"))
            } catch let error as HCError {
                await self.finish(error)
            } catch {
                await self.finish(.closed(detail: String(describing: error)))
            }
        }
    }

    public func call(_ method: String, _ params: [String: JSONValue] = [:]) async throws -> JSONValue {
        if let closedError { throw closedError }
        let id = nextID
        nextID += 1
        let line = try RPCRequest.line(id: id, method: method, params: params)
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            Task { await self.transmit(line, id: id) }
        }
    }

    public func call<T: Decodable>(_ method: String, _ params: [String: JSONValue] = [:], as type: T.Type) async throws -> T {
        try await call(method, params).decode(T.self)
    }

    public func close() async {
        reader?.cancel()
        await channel.close()
        finish(.closed(detail: "closed"))
    }

    private func transmit(_ line: String, id: Int) async {
        do {
            try await channel.send(line)
        } catch {
            pending.removeValue(forKey: id)?.resume(throwing: HCError.closed(detail: String(describing: error)))
        }
    }

    private func handle(_ line: String) {
        guard let message = try? RPCMessage(line: line) else { return }
        switch message {
        case .response(let id, let result):
            pending.removeValue(forKey: id)?.resume(returning: result)
        case .error(let id?, let error):
            pending.removeValue(forKey: id)?.resume(throwing: error)
        case .error(nil, _):
            break
        case .notification(let method, let params):
            notify.yield(RPCNotification(method: method, params: params))
        }
    }

    private func finish(_ error: HCError) {
        if closedError == nil { closedError = error }
        for (_, continuation) in pending { continuation.resume(throwing: error) }
        pending.removeAll()
        notify.finish()
    }
}
