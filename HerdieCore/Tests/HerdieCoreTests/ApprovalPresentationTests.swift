import Testing
@testable import HerdieCore

@Test func tapGuardHoldsForSixHundredMilliseconds() {
    let start = ContinuousClock.now
    let guard_ = TapGuard(armedAt: start)
    #expect(!guard_.allows(at: start))
    #expect(!guard_.allows(at: start + .milliseconds(599)))
    #expect(guard_.allows(at: start + .milliseconds(600)))
    #expect(guard_.allows(at: start + .seconds(5)))
}

@Test func noAutoPresentWhileTyping() {
    let now = ContinuousClock.now
    #expect(!ApprovalPresentation.autoPresents(composerFocused: true, focusLostAt: nil, now: now))
    #expect(!ApprovalPresentation.autoPresents(composerFocused: false, focusLostAt: now - .milliseconds(300), now: now))
    #expect(ApprovalPresentation.autoPresents(composerFocused: false, focusLostAt: now - .seconds(2), now: now))
    #expect(ApprovalPresentation.autoPresents(composerFocused: false, focusLostAt: nil, now: now))
}

@Test func promptIsReadForTenSecondsThenGivenUp() {
    #expect(PromptRead.isReading(blockedFor: .zero, hasPending: false))
    #expect(PromptRead.isReading(blockedFor: .seconds(9), hasPending: false))
    #expect(!PromptRead.isReading(blockedFor: .seconds(10), hasPending: false))
    #expect(!PromptRead.isReading(blockedFor: .seconds(1), hasPending: true))
    #expect(!PromptRead.isReading(blockedFor: nil, hasPending: false))      // not blocked
}
