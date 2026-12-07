import Foundation
import Network
import HerdieCore

/// `NWPathMonitor` as a stream of `NetworkPath`s, for as long as it is iterated.
enum NetworkWatcher {
    static func paths() -> AsyncStream<NetworkPath> {
        AsyncStream { continuation in
            let monitor = NWPathMonitor()
            monitor.pathUpdateHandler = { continuation.yield(NetworkPath($0)) }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "dev.herdie.network-path"))
        }
    }
}

extension NetworkPath {
    init(_ path: NWPath) {
        self.init(satisfied: path.status == .satisfied, interfaces: Set(path.availableInterfaces.map { i in
            switch i.type {
            case .wifi: "wifi"
            case .cellular: "cellular"
            case .wiredEthernet: "wired"
            default: "other"
            }
        }))
    }
}
