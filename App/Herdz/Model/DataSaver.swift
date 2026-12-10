import Foundation
import Network
import Synchronization

/// Whether polls should go slower to save battery and data: Low Power Mode is on, or the network is cellular
/// (expensive) or in Low Data Mode (constrained). Readable from anywhere; the network half is watched for the
/// app's whole life once `start` runs.
enum DataSaver {
    private static let costly = Mutex(false)
    private static let monitor = NWPathMonitor()

    static var isOn: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled || costly.withLock { $0 } }

    static func start() {
        monitor.pathUpdateHandler = { path in
            let value = path.isExpensive || path.isConstrained
            costly.withLock { $0 = value }
        }
        monitor.start(queue: DispatchQueue(label: "io.herdz.data-saver"))
    }
}
