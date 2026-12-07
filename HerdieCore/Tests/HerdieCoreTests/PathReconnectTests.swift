import Testing
@testable import HerdieCore

private let wifi = NetworkPath(satisfied: true, interfaces: ["wifi"])
private let cell = NetworkPath(satisfied: true, interfaces: ["cellular"])
private let both = NetworkPath(satisfied: true, interfaces: ["wifi", "cellular"])
private let down = NetworkPath(satisfied: false, interfaces: [])
private let connected = ConnectionState.connected
private let reconnecting = ConnectionState.reconnecting(attempt: 3, lastError: nil)

@Test func firstPathOnlyRecords() {
    #expect(!PathReconnect.shouldReconnect(from: nil, to: wifi, state: connected, sinceLast: nil))
    #expect(!PathReconnect.shouldReconnect(from: wifi, to: wifi, state: reconnecting, sinceLast: nil))
}

@Test func losingTheInterfaceInUseReconnects() {
    #expect(PathReconnect.shouldReconnect(from: wifi, to: cell, state: connected, sinceLast: nil))
    #expect(PathReconnect.shouldReconnect(from: both, to: cell, state: connected, sinceLast: nil))
}

@Test func gainingAnInterfaceKeepsAHealthyLink() {
    #expect(!PathReconnect.shouldReconnect(from: cell, to: both, state: connected, sinceLast: nil))
}

@Test func backFromNoNetworkReconnects() {
    #expect(PathReconnect.shouldReconnect(from: down, to: wifi, state: connected, sinceLast: nil))
    #expect(PathReconnect.shouldReconnect(from: down, to: wifi, state: reconnecting, sinceLast: nil))
}

@Test func reconnectingSkipsTheBackoffOnAnyChange() {
    #expect(PathReconnect.shouldReconnect(from: cell, to: both, state: reconnecting, sinceLast: nil))
}

@Test func noReconnectWhenDownFailedIdleOrConnecting() {
    #expect(!PathReconnect.shouldReconnect(from: wifi, to: down, state: connected, sinceLast: nil))
    #expect(!PathReconnect.shouldReconnect(from: wifi, to: cell, state: .failed(.authRefused), sinceLast: nil))
    #expect(!PathReconnect.shouldReconnect(from: wifi, to: cell, state: .idle, sinceLast: nil))
    #expect(!PathReconnect.shouldReconnect(from: wifi, to: cell, state: .connecting, sinceLast: nil))
    #expect(!PathReconnect.shouldReconnect(from: wifi, to: cell, state: nil, sinceLast: nil))
}

@Test func atMostOnceInAWhile() {
    #expect(!PathReconnect.shouldReconnect(from: wifi, to: cell, state: connected, sinceLast: .seconds(2)))
    #expect(PathReconnect.shouldReconnect(from: wifi, to: cell, state: connected, sinceLast: .seconds(6)))
}
