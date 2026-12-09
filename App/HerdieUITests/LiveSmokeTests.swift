import XCTest

/// Connects to this Mac over SSH on 127.0.0.1 (the simulator's key must be in ~/.ssh/authorized_keys, restricted to `hc connect`).
final class LiveSmokeTests: UIDriver {
    func testLiveInboxConnects() {
        launch(["-herdieDebugConnect", "127.0.0.1", "22", "neel"])
        sleep(8)
        snap("live_inbox")
        dumpTree("live_inbox")
    }
}
