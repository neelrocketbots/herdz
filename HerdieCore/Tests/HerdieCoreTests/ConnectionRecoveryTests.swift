import Testing
@testable import HerdieCore

@Test func everyFatalErrorHasAWayOut() {
    let fatal: [ConnectionError] = [.authRefused, .hcNotFound, .hcTooOld("0.1.2"), .hostKeyChanged(expected: "a", received: "b"), .keyUnavailable]
    for error in fatal {
        #expect(error.isFatal)
        #expect(error.recoveries.contains(.tryAgain))
    }
}

@Test func changedHostKeyOffersTryAgainBeforeTrust() {
    #expect(ConnectionError.hostKeyChanged(expected: "a", received: "b").recoveries == [.tryAgain, .trustNewKey, .forgetMac])
}

@Test func refusedKeyOffersSetUpAgainFirst() {
    #expect(ConnectionError.authRefused.recoveries == [.setUpKeyAgain, .tryAgain, .forgetMac])
}

@Test func retryableErrorsOnlyRetry() {
    #expect(ConnectionError.unreachable.recoveries == [.tryAgain])
    #expect(ConnectionError.other("x").recoveries == [.tryAgain])
}

/// A refused connection is as often a wrong port as Remote Login being off: say which port was refused.
@Test func aRefusedConnectionNamesThePort() {
    #expect(ConnectionError.remoteLoginOff.message == "Mac refused the connection.")
    #expect(ConnectionError.remoteLoginOff.message(port: 2299) == "Mac refused port 2299. Is Remote Login on?")
    #expect(ConnectionError.authRefused.message(port: 2299) == ConnectionError.authRefused.message)
}
