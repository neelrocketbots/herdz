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
