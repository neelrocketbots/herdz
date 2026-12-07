import Foundation

public actor HCClient {
    private let channel: any HCChannel
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var closedError: HCError?
    private var reader: Task<Void, Never>?
    private var isClosed = false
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
                for try await line in channel.lines { self.handle(line) }
                self.finish(.closed(detail: "channel ended"))
            } catch let error as HCError {
                self.finish(error)
            } catch {
                self.finish(.closed(detail: String(describing: error)))
            }
        }
    }

    /// Cancelling the calling task fails the call with `CancellationError`; the client stays usable.
    public func call(_ method: String, _ params: [String: JSONValue] = [:]) async throws -> JSONValue {
        if let closedError { throw closedError }
        try Task.checkCancellation()
        let id = nextID
        nextID += 1
        let line = try RPCRequest.line(id: id, method: method, params: params)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending[id] = continuation
                Task { await self.transmit(line, id: id) }
            }
        } onCancel: {
            // Runs on the actor after `pending[id]` is set (the registration above is synchronous
            // on the actor). Whoever removes the entry first resumes it, so there is no double resume.
            Task { await self.cancelCall(id) }
        }
    }

    public func call<T: Decodable>(_ method: String, _ params: [String: JSONValue] = [:], as type: T.Type) async throws -> T {
        try await call(method, params).decode(T.self)
    }

    /// Fails pending calls and ends `notifications` first, then waits for the channel to close
    /// (which can take a while, or hang, on a dead link).
    public func close() async {
        guard !isClosed else { return }
        isClosed = true
        reader?.cancel()
        finish(.closed(detail: "closed"))
        await channel.close()
    }

    private func cancelCall(_ id: Int) {
        pending.removeValue(forKey: id)?.resume(throwing: CancellationError())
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
