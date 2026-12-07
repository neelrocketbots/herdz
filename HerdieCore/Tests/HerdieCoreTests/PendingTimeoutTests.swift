import Testing
@testable import HerdieCore

@Test func staleOnlyOutsideATurnAndAfterBothWaits() {
    let t0 = ContinuousClock.now
    let later = t0 + .seconds(31)
    #expect(PendingTimeout.isStale(sentAt: t0, idleSince: nil, now: later, queued: false, working: false, blocked: false))
    #expect(!PendingTimeout.isStale(sentAt: t0, idleSince: nil, now: t0 + .seconds(29), queued: false, working: false, blocked: false))
    #expect(!PendingTimeout.isStale(sentAt: t0, idleSince: nil, now: later, queued: false, working: true, blocked: false))
    #expect(!PendingTimeout.isStale(sentAt: t0, idleSince: nil, now: later, queued: false, working: false, blocked: true))
    #expect(!PendingTimeout.isStale(sentAt: t0, idleSince: nil, now: later, queued: true, working: false, blocked: false))
    // The turn just ended: give the record a moment to land.
    #expect(!PendingTimeout.isStale(sentAt: t0, idleSince: later - .seconds(3), now: later, queued: false, working: false, blocked: false))
    #expect(PendingTimeout.isStale(sentAt: t0, idleSince: later - .seconds(11), now: later, queued: false, working: false, blocked: false))
}

@Test func looseMatchIgnoresWhitespaceOnly() {
    #expect(PendingTimeout.looselyDelivered("hello world", in: ["hello\n  world"]))
    #expect(PendingTimeout.looselyDelivered("fix it", in: ["<hc from=\"t4\">fix   it</hc>"]))
    #expect(!PendingTimeout.looselyDelivered("fix it", in: ["fix that"]))
    #expect(!PendingTimeout.looselyDelivered("   ", in: ["anything"]))
}

@Test func looseMatchIsEqualityNotSubstring() {
    #expect(!PendingTimeout.looselyDelivered("go", in: ["go on"]))
    #expect(!PendingTimeout.looselyDelivered("fix it", in: ["fix items"]))
    #expect(!PendingTimeout.looselyDelivered("fix it", in: ["please fix it now"]))
    #expect(PendingTimeout.looselyDelivered("fix it", in: ["<hc from=\"t4\">\n fix it\n</hc>"]))
}

@Test func looseMatchIgnoresImagePaths() {
    let sent = "look at this\n\n/Users/n/.hc/put/a b.png"
    #expect(PendingTimeout.looselyDelivered(sent, paths: ["/Users/n/.hc/put/a b.png"], in: ["look  at this [Image #1]"]))
    #expect(!PendingTimeout.looselyDelivered(sent, paths: ["/Users/n/.hc/put/a b.png"], in: ["look at that [Image #1]"]))
}
